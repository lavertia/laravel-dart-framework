import 'dart:async';

import 'package:postgres/postgres.dart' as pg;

import '../config.dart';
import 'connection.dart';

final class PostgresConfig {
  PostgresConfig({
    required this.host,
    required this.database,
    required this.username,
    required this.password,
    this.port = 5432,
    this.poolSize = 10,
    this.tls = true,
  }) {
    if (host.isEmpty ||
        database.isEmpty ||
        username.isEmpty ||
        port < 1 ||
        port > 65535 ||
        poolSize < 1 ||
        poolSize > 100) {
      throw const FormatException('Invalid PostgreSQL configuration.');
    }
    if (!tls && !['localhost', '127.0.0.1', '::1'].contains(host)) {
      throw const FormatException('TLS may be disabled only for loopback.');
    }
  }

  factory PostgresConfig.fromEnvironment(Environment env) {
    final ssl = env.string('DB_SSL_MODE', fallback: 'verify-full');
    if (ssl != 'verify-full' && ssl != 'disable') {
      throw const FormatException(
        'Invalid DB_SSL_MODE; use verify-full or disable.',
      );
    }
    return PostgresConfig(
      host: env.string('DB_HOST', fallback: '127.0.0.1'),
      database: env.string('DB_DATABASE', fallback: ''),
      username: env.string('DB_USERNAME', fallback: ''),
      password: env.string('DB_PASSWORD', fallback: ''),
      port: env.integer('DB_PORT', fallback: 5432),
      poolSize: env.integer('DB_POOL_SIZE', fallback: 10),
      tls: ssl == 'verify-full',
    );
  }

  final String host;
  final String database;
  final String username;
  final String password;
  final int port;
  final int poolSize;
  final bool tls;
}

final class PostgresConnection
    implements DatabaseConnection, DialectAwareSession {
  @override
  SqlDialect get dialect => SqlDialect.postgres;

  PostgresConnection(PostgresConfig config)
    : _pool = pg.Pool<Object?>.withEndpoints(
        [
          pg.Endpoint(
            host: config.host,
            port: config.port,
            database: config.database,
            username: config.username,
            password: config.password,
          ),
        ],
        settings: pg.PoolSettings(
          maxConnectionCount: config.poolSize,
          sslMode: config.tls ? pg.SslMode.verifyFull : pg.SslMode.disable,
          connectTimeout: const Duration(seconds: 10),
          queryTimeout: const Duration(seconds: 30),
        ),
      );

  final pg.Pool<Object?> _pool;
  final Object _transactionKey = Object();
  bool _closed = false;
  Future<void>? _closeFuture;

  void _checkRoot() {
    if (_closed) throw StateError('Database connection is closed.');
    if (Zone.current[_transactionKey] == true) {
      throw StateError('Use the transaction session, not the root connection.');
    }
  }

  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) async {
    _checkRoot();
    return _execute(_pool, sql, parameters);
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(DatabaseSession tx) action,
  ) async {
    _checkRoot();
    return _pool.runTx((session) async {
      final tx = _TransactionSession(session);
      try {
        return await runZoned(
          () => action(tx),
          zoneValues: {_transactionKey: true},
        );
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
    _closed = true;
    return _closeFuture ??= _pool.close();
  }
}

Future<QueryResult> _execute(
  pg.Session session,
  String sql,
  List<Object?> parameters,
) async {
  final result = await session.execute(
    sql,
    parameters: parameters.isEmpty ? null : parameters,
  );
  return QueryResult(
    result.map((row) => Map<String, Object?>.from(row.toColumnMap())),
    result.affectedRows,
  );
}

final class _TransactionSession implements DialectAwareSession {
  @override
  SqlDialect get dialect => SqlDialect.postgres;

  _TransactionSession(this._session);
  final pg.Session _session;
  bool active = true;

  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) async {
    if (!active) throw StateError('Transaction session has expired.');
    return _execute(_session, sql, parameters);
  }
}
