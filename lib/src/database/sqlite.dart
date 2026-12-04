import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../config.dart';
import 'connection.dart';

final class SqliteConfig {
  SqliteConfig({required this.path, this.busyTimeoutMs = 5000}) {
    if (path.trim().isEmpty ||
        path.contains('\u0000') ||
        busyTimeoutMs < 0 ||
        busyTimeoutMs > 60000) {
      throw const FormatException('Invalid SQLite configuration.');
    }
  }

  factory SqliteConfig.fromEnvironment(Environment env) => SqliteConfig(
    path: env.string('DB_SQLITE_PATH', fallback: 'database.sqlite'),
    busyTimeoutMs: env.integer('DB_SQLITE_BUSY_TIMEOUT_MS', fallback: 5000),
  );

  final String path;
  final int busyTimeoutMs;
}

/// Sanitized driver failure. SQLite extended error code is available for
/// application-specific constraint handling without exposing SQL or bindings.
final class SqliteFailure implements Exception {
  const SqliteFailure(this.code);
  final int? code;

  @override
  String toString() =>
      'SQLite operation failed (code: ' +
      (code?.toString() ?? 'unknown') +
      ').';
}

/// Single serialized SQLite connection, owned by a dedicated worker isolate.
/// All root operations wait behind an active transaction. BEGIN IMMEDIATE
/// reserves the write lock before migration history or application data is read.
final class SqliteConnection
    implements DatabaseConnection, DialectAwareSession {
  SqliteConnection(this.config);
  final SqliteConfig config;
  final Object _transactionKey = Object();
  Future<void> _tail = Future.value();
  Future<_Worker>? _opening;
  Future<void>? _closeFuture;
  bool _closing = false;

  @override
  SqlDialect get dialect => SqlDialect.sqlite;

  void _guard() {
    if (_closing) throw StateError('SQLite connection is closed.');
    if (Zone.current[_transactionKey] == true) {
      throw StateError('Use the transaction session, not the root connection.');
    }
  }

  Future<_Worker> _worker() => _opening ??= _Worker.start(config);

  Future<T> _exclusive<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) async {
    _guard();
    final bound = _bindings(parameters);
    return _exclusive(() async => (await _worker()).query(sql, bound));
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(DatabaseSession tx) action,
  ) async {
    _guard();
    return _exclusive(() async {
      final worker = await _worker();
      await worker.control('begin');
      final tx = _SqliteTransaction(worker);
      try {
        final value = await runZoned(
          () => action(tx),
          zoneValues: {_transactionKey: true},
        );
        tx.active = false;
        await worker.control('commit');
        return value;
      } catch (_) {
        tx.active = false;
        try {
          await worker.control('rollback');
        } catch (_) {
          // A failed rollback makes connection state uncertain. Retire it.
          await worker.close();
          _closing = true;
        }
        rethrow;
      } finally {
        tx.active = false;
      }
    });
  }

  @override
  Future<void> close() {
    if (Zone.current[_transactionKey] == true) {
      throw StateError('Cannot close a connection inside its transaction.');
    }
    _closing = true;
    return _closeFuture ??= _exclusive(() async {
      final opening = _opening;
      if (opening != null) {
        await (await opening).close();
      }
    });
  }
}

final class _SqliteTransaction implements DialectAwareSession {
  _SqliteTransaction(this.worker);
  final _Worker worker;
  bool active = true;

  @override
  SqlDialect get dialect => SqlDialect.sqlite;

  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) async {
    if (!active) throw StateError('Transaction session has expired.');
    return worker.query(sql, _bindings(parameters));
  }
}

List<Object?> _bindings(List<Object?> values) => [
  for (final value in values)
    switch (value) {
      null => null,
      bool v => v ? 1 : 0,
      DateTime v => v.toUtc().toIso8601String(),
      int v => v,
      double v => v,
      String v => v,
      Uint8List v => Uint8List.fromList(v),
      _ => throw ArgumentError('Unsupported SQLite parameter type.'),
    },
];

final class _Worker {
  _Worker();

  final ReceivePort _messages = ReceivePort();
  final Completer<SendPort> _ready = Completer();
  final Map<int, Completer<Object?>> _pending = {};
  Isolate? _isolate;
  SendPort? _commands;
  int _next = 0;
  bool _dead = false;
  Future<void>? _closeFuture;

  static Future<_Worker> start(SqliteConfig config) async {
    final worker = _Worker();
    worker._messages.listen(worker._receive);
    try {
      worker._isolate = await Isolate.spawn(
        _sqliteMain,
        (worker._messages.sendPort, config.path, config.busyTimeoutMs),
        onError: worker._messages.sendPort,
        onExit: worker._messages.sendPort,
        errorsAreFatal: true,
      );
      worker._commands = await worker._ready.future;
      return worker;
    } catch (_) {
      worker._retire();
      rethrow;
    }
  }

  void _receive(dynamic message) {
    if (message is SendPort) {
      if (!_ready.isCompleted) _ready.complete(message);
      return;
    }
    if (message is List && message.length == 3 && message[0] is int) {
      final pending = _pending.remove(message[0] as int);
      if (pending == null) return;
      if (message[1] == true) {
        pending.complete(message[2]);
      } else {
        pending.completeError(SqliteFailure(message[2] as int?));
      }
      return;
    }
    _retire();
  }

  void _retire() {
    if (_dead) return;
    _dead = true;
    final error = StateError('SQLite worker stopped.');
    if (!_ready.isCompleted) _ready.completeError(error);
    for (final pending in _pending.values) {
      pending.completeError(error);
    }
    _pending.clear();
    _messages.close();
    _isolate?.kill(priority: Isolate.immediate);
  }

  Future<Object?> _send(String operation, [String? sql, List<Object?>? args]) {
    if (_dead || _commands == null) {
      return Future.error(StateError('SQLite worker is unavailable.'));
    }
    final id = ++_next;
    final result = Completer<Object?>();
    _pending[id] = result;
    _commands!.send([id, operation, sql, args]);
    return result.future;
  }

  Future<QueryResult> query(String sql, List<Object?> args) async {
    final result = await _send('query', sql, args) as List;
    return QueryResult(
      (result[0] as List).map((row) => Map<String, Object?>.from(row as Map)),
      result[1] as int,
    );
  }

  Future<void> control(String operation) async {
    await _send(operation);
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    try {
      if (!_dead) await _send('close');
    } finally {
      _retire();
    }
  }
}

/// Runs only in the database isolate. No native handles cross isolate boundaries.
Future<void> _sqliteMain((SendPort, String, int) setup) async {
  final (out, path, timeout) = setup;
  final db = path == ':memory:'
      ? sqlite.sqlite3.openInMemory()
      : sqlite.sqlite3.open(path);
  final commands = ReceivePort();
  try {
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('PRAGMA busy_timeout = ' + timeout.toString());
    if (path != ':memory:') db.select('PRAGMA journal_mode = WAL');
    out.send(commands.sendPort);
    await for (final dynamic message in commands) {
      final id = message[0] as int;
      final operation = message[1] as String;
      try {
        Object? value;
        switch (operation) {
          case 'begin':
            db.execute('BEGIN IMMEDIATE');
          case 'commit':
            db.execute('COMMIT');
          case 'rollback':
            if (!db.autocommit) db.execute('ROLLBACK');
          case 'query':
            final sql = message[2] as String;
            final args = List<Object?>.from(message[3] as List);
            // The public raw SQL interface is trusted application code. Do not
            // permit direct transaction control through ordinary queries.
            final leading = sql.trimLeft().toUpperCase();
            if (RegExp(r'^(BEGIN|COMMIT|END|ROLLBACK|SAVEPOINT|RELEASE)\b')
                .hasMatch(leading)) {
              throw ArgumentError('Use the transaction API.');
            }
            final before =
                db.select('SELECT total_changes() AS n').single['n'] as int;
            final stmt = db.prepare(sql, checkNoTail: true);
            try {
              final rows = stmt
                  .select(args)
                  .map((row) => Map<String, Object?>.from(row))
                  .toList();
              final after =
                  db.select('SELECT total_changes() AS n').single['n'] as int;
              value = [rows, after == before ? 0 : db.updatedRows];
            } finally {
              stmt.close();
            }
          case 'close':
            db.close();
            out.send([id, true, null]);
            // The owner retires the isolate only after native resources close.
            // Keep the mailbox open until then so exit cannot race the response.
            await Completer<void>().future;
          default:
            throw ArgumentError('Unknown SQLite worker command.');
        }
        out.send([id, true, value]);
      } on sqlite.SqliteException catch (error) {
        out.send([id, false, error.extendedResultCode]);
      } catch (_) {
        out.send([id, false, null]);
      }
    }
  } finally {
    commands.close();
    db.close();
  }
}
