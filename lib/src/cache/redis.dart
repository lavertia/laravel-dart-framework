import 'dart:async';
import 'dart:io';

import 'package:redis/redis.dart' as redis;

import '../config.dart';
import 'store.dart';

final class RedisConfig {
  RedisConfig({
    required this.host,
    this.port = 6379,
    this.tls = true,
    this.username,
    this.password,
    this.caFile,
    this.namespace = 'laravel_dart',
    this.timeout = const Duration(seconds: 3),
    this.maxPending = 64,
  }) {
    CacheRules.namespace(namespace);
    if (host.trim().isEmpty ||
        port < 1 ||
        port > 65535 ||
        timeout < const Duration(milliseconds: 100) ||
        timeout > const Duration(seconds: 30) ||
        maxPending < 1 ||
        maxPending > 1024 ||
        (username != null &&
            (username!.isEmpty || password == null || password!.isEmpty)) ||
        (password != null && password!.isEmpty)) {
      throw const FormatException('Invalid Redis configuration.');
    }
    if (!tls && !['127.0.0.1', '::1', 'localhost'].contains(host)) {
      throw const FormatException(
        'Redis TLS can be disabled only on loopback.',
      );
    }
  }

  factory RedisConfig.fromEnvironment(Environment env) {
    final tls = env.string('REDIS_TLS', fallback: 'true');
    if (tls != 'true' && tls != 'false')
      throw const FormatException('REDIS_TLS must be true or false.');
    return RedisConfig(
      host: env.string('REDIS_HOST', fallback: '127.0.0.1'),
      port: env.integer('REDIS_PORT', fallback: 6379),
      tls: tls == 'true',
      username: env.get('REDIS_USERNAME'),
      password: env.get('REDIS_PASSWORD'),
      caFile: env.get('REDIS_SSL_CA'),
      namespace: env.string('REDIS_NAMESPACE', fallback: 'laravel_dart'),
    );
  }

  final String host, namespace;
  final int port, maxPending;
  final bool tls;
  final String? username, password, caFile;
  final Duration timeout;
}

/// Serialized, bounded command connection. No automatic retry after ambiguous
/// writes. A subsequent request can open a new socket after a failure.
final class RedisClient {
  RedisClient(this.config);
  final RedisConfig config;
  Socket? _socket;
  redis.Command? _command;
  Future<void> _tail = Future.value();
  Future<void>? _closeFuture;
  int _pending = 0;
  bool _closed = false;

  Future<redis.Command> _open() async {
    final context = config.caFile == null || config.caFile!.isEmpty
        ? null
        : (SecurityContext(withTrustedRoots: true)
            ..setTrustedCertificates(config.caFile!));
    final socket = config.tls
        ? await SecureSocket.connect(
            config.host,
            config.port,
            context: context,
            timeout: config.timeout,
          )
        : await Socket.connect(
            config.host,
            config.port,
            timeout: config.timeout,
          );
    _socket = socket;
    final connection = redis.RedisConnection();
    final command = await connection
        .connectWithSocket(socket)
        .timeout(config.timeout);
    if (config.password != null) {
      final response = await command
          .send_object([
            'AUTH',
            if (config.username != null) config.username!,
            config.password!,
          ])
          .timeout(config.timeout);
      if (response != 'OK') throw const CacheUnavailable();
    }
    _command = command;
    return command;
  }

  void _retire() {
    _command = null;
    _socket?.destroy();
    _socket = null;
  }

  Future<Object?> _run(List<Object> args) async {
    try {
      final command = _command ?? await _open();
      return await command.send_object(args).timeout(config.timeout);
    } catch (_) {
      _retire();
      throw const CacheUnavailable();
    }
  }

  /// Trusted application commands only, not arbitrary client-supplied commands.
  /// No MULTI/pipeline/subscription support in this shared serialized connection.
  Future<Object?> execute(List<Object> args) async {
    if (_closed) throw StateError('Redis connection is closed.');
    if (args.isEmpty || _pending >= config.maxPending)
      throw const CacheUnavailable();
    final snapshot = List<Object>.unmodifiable(args);
    _pending++;
    final result = _tail.then((_) => _run(snapshot));
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    try {
      return await result;
    } finally {
      _pending--;
    }
  }

  Future<void> close() {
    _closed = true;
    return _closeFuture ??= _tail.then((_) => _retire());
  }
}

/// Uses namespaced keys only; no FLUSHDB/FLUSHALL, no wildcard deletion.
final class RedisCacheStore implements CacheStore {
  RedisCacheStore(this.client, {String? namespace})
    : namespace = CacheRules.namespace(namespace ?? client.config.namespace);

  final RedisClient client;
  final String namespace;

  String _key(String key) => namespace + ':cache:' + CacheRules.key(key);

  @override
  Future<String?> get(String key) async {
    final value = await client.execute(['GET', _key(key)]);
    if (value == null) return null;
    if (value is! String) throw const CacheUnavailable();
    CacheRules.valueBytes(value);
    return value;
  }

  @override
  Future<void> put(String key, String value, Duration ttl) async {
    CacheRules.valueBytes(value);
    final response = await client.execute([
      'SET',
      _key(key),
      value,
      'PX',
      CacheRules.ttlMs(ttl),
    ]);
    if (response != 'OK') throw const CacheUnavailable();
  }

  @override
  Future<bool> add(String key, String value, Duration ttl) async {
    CacheRules.valueBytes(value);
    final response = await client.execute([
      'SET',
      _key(key),
      value,
      'NX',
      'PX',
      CacheRules.ttlMs(ttl),
    ]);
    if (response == null) return false;
    if (response != 'OK') throw const CacheUnavailable();
    return true;
  }

  @override
  Future<bool> forget(String key) async {
    final response = await client.execute(['DEL', _key(key)]);
    if (response is! int) throw const CacheUnavailable();
    return response == 1;
  }

  @override
  Future<void> close() => client.close();
}
