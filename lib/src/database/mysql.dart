import 'dart:async';
import 'dart:io';

import 'package:mysql_dart/mysql_dart.dart' as mysql;
import 'package:mysql_dart/exception.dart' as errors;

import '../config.dart';
import 'connection.dart';

final class MysqlConfig {
  MysqlConfig({
    required this.host,
    required this.database,
    required this.username,
    required this.password,
    this.port = 3306,
    this.poolSize = 10,
    this.tls = true,
    this.caFile,
  }) {
    if (host.isEmpty ||
        database.isEmpty ||
        username.isEmpty ||
        port < 1 ||
        port > 65535 ||
        poolSize < 1 ||
        poolSize > 100) {
      throw const FormatException('Invalid MySQL configuration.');
    }
    if (!tls && !['127.0.0.1', '::1', 'localhost'].contains(host)) {
      throw const FormatException(
        'MySQL TLS may be disabled only for loopback.',
      );
    }
  }

  factory MysqlConfig.fromEnvironment(Environment env) {
    final ssl = env.string('DB_SSL_MODE', fallback: 'verify-full');
    if (ssl != 'verify-full' && ssl != 'disable') {
      throw const FormatException(
        'Use verify-full or disable for DB_SSL_MODE.',
      );
    }
    return MysqlConfig(
      host: env.string('DB_HOST', fallback: '127.0.0.1'),
      database: env.string('DB_DATABASE', fallback: ''),
      username: env.string('DB_USERNAME', fallback: ''),
      password: env.string('DB_PASSWORD', fallback: ''),
      port: env.integer('DB_PORT', fallback: 3306),
      poolSize: env.integer('DB_POOL_SIZE', fallback: 10),
      tls: ssl == 'verify-full',
      caFile: env.get('DB_SSL_CA'),
    );
  }

  final String host, database, username, password;
  final int port, poolSize;
  final bool tls;
  final String? caFile;
}

/// Do not expose driver diagnostics (which can contain raw SQL and values).
final class MysqlFailure implements Exception {
  const MysqlFailure(this.code);
  final int? code;
  @override
  String toString() =>
      'MySQL operation failed (code: ' + (code?.toString() ?? 'unknown') + ').';
}

final class MysqlConnection
    implements NonTransactionalMigrationConnection, DialectAwareSession {
  MysqlConnection(MysqlConfig config)
    : _pool = mysql.MySQLConnectionPool(
        host: config.host,
        port: config.port,
        databaseName: config.database,
        userName: config.username,
        password: config.password,
        maxConnections: config.poolSize,
        secure: config.tls,
        collation: 'utf8mb4_bin',
        timeoutMs: 10000,
        timeZone: '+00:00',
        allowPublicKeyRetrieval: false,
        securityContext: _context(config.caFile),
        onBadCertificate: (_) => false,
      );

  static SecurityContext? _context(String? caFile) {
    if (caFile == null || caFile.isEmpty) return null;
    return SecurityContext(withTrustedRoots: true)
      ..setTrustedCertificates(caFile);
  }

  final mysql.MySQLConnectionPool _pool;
  final Object _sessionKey = Object();
  bool _closing = false;
  Future<void>? _closeFuture;

  @override
  SqlDialect get dialect => SqlDialect.mysql;

  void _guard() {
    if (_closing) throw StateError('MySQL connection is closed.');
    if (Zone.current[_sessionKey] == true) {
      throw StateError(
        'Use the pinned database session, not the root connection.',
      );
    }
  }

  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) async {
    _guard();
    return await _pool.withConnection(
      (conn) => _execute(conn, sql, parameters),
    );
  }

  @override
  Future<T> transaction<T>(Future<T> Function(DatabaseSession) action) async {
    _guard();
    return _pool.transactional((conn) async {
      final tx = _MysqlSession(conn, migration: false);
      try {
        return await runZoned(
          () => action(tx),
          zoneValues: {_sessionKey: true},
        );
      } finally {
        tx.active = false;
      }
    });
  }

  @override
  Future<T> migrationSession<T>(
    Future<T> Function(DatabaseSession) action,
  ) async {
    _guard();
    return await _pool.withConnection((conn) async {
      const key = "SHA2(CONCAT('lavertia-migrations:', DATABASE()), 256)";
      final locked = await _execute(
        conn,
        'SELECT GET_LOCK(' + key + ', 15) AS acquired',
        [],
      );
      if (locked.rows.single['acquired'] != 1) {
        throw StateError('Could not acquire MySQL migration lock.');
      }
      final session = _MysqlSession(conn, migration: true);
      try {
        return await runZoned(
          () => action(session),
          zoneValues: {_sessionKey: true},
        );
      } finally {
        session.active = false;
        try {
          final released = await _execute(
            conn,
            'SELECT RELEASE_LOCK(' + key + ') AS released',
            [],
          );
          if (released.rows.single['released'] != 1) {
            throw StateError('MySQL migration lock was not released.');
          }
        } catch (_) {
          // A potentially lock-owning session must never return to the pool.
          await conn.close();
          rethrow;
        }
      }
    });
  }

  @override
  Future<void> close() {
    if (Zone.current[_sessionKey] == true) {
      throw StateError('Cannot close inside a pinned MySQL session.');
    }
    _closing = true;
    return _closeFuture ??= _pool.close();
  }
}

final class _MysqlSession implements DialectAwareSession {
  _MysqlSession(this._connection, {required this.migration});
  final mysql.MySQLConnection _connection;
  final bool migration;
  bool active = true;

  @override
  SqlDialect get dialect => SqlDialect.mysql;

  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) async {
    if (!active) throw StateError('Pinned MySQL session has expired.');
    // Conservative guard for trusted application SQL; DDL is allowed only in
    // migrations/root. The transaction API does not accept multi-statements.
    if (!migration &&
        !RegExp(
          r'^(SELECT|INSERT|UPDATE|DELETE)\b',
          caseSensitive: false,
        ).hasMatch(sql.trimLeft())) {
      throw ArgumentError(
        'MySQL transactions accept SELECT/INSERT/UPDATE/DELETE only.',
      );
    }
    return _execute(_connection, sql, parameters, prepared: !migration);
  }
}

Object? _binding(Object? value) {
  if (value is DateTime) {
    final iso = value.toUtc().toIso8601String();
    return iso.replaceFirst('T', ' ').replaceFirst(RegExp(r'Z$'), '');
  }
  if (value is bool) return value ? 1 : 0;
  return value;
}

Object? _normalize(Object? value) {
  if (value is BigInt) {
    final converted = value.toInt();
    if (BigInt.from(converted) == value) return converted;
    return value.toString();
  }
  return value;
}

Future<QueryResult> _execute(
  mysql.MySQLConnection conn,
  String sql,
  List<Object?> values, {
  bool prepared = false,
}) async {
  try {
    mysql.IResultSet result;
    if (values.isNotEmpty || prepared) {
      final stmt = await conn.prepare(sql);
      try {
        result = await stmt.execute(
          values.map(_binding).toList(growable: false),
        );
        return _result(result);
      } finally {
        await stmt.deallocate();
      }
    }
    result = await conn.execute(sql);
    return _result(result);
  } on errors.MySQLServerException catch (error) {
    throw MysqlFailure(error.errorCode);
  } on errors.MySQLException {
    throw const MysqlFailure(null);
  }
}

QueryResult _result(mysql.IResultSet result) {
  final id = _normalize(result.lastInsertID);
  return QueryResult(
    result.rows.map(
      (row) => row.typedAssoc().map(
        (key, value) => MapEntry(key, _normalize(value)),
      ),
    ),
    result.affectedRows.toInt(),
    lastInsertId: id is int && id > 0 ? id : null,
  );
}
