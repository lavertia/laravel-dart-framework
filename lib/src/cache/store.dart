import 'dart:convert';

/// String storage boundary. Repository adds JSON encoding. Never store
/// passwords, session secrets or authorization decisions in a disposable cache.
abstract interface class CacheStore {
  Future<String?> get(String key);
  Future<void> put(String key, String value, Duration ttl);
  Future<bool> add(String key, String value, Duration ttl);
  Future<bool> forget(String key);
  Future<void> close();
}

abstract final class CacheRules {
  static const maxValueBytes = 262144;
  static final _key = RegExp(r'^[A-Za-z0-9:._-]{1,200}$');
  static final _namespace = RegExp(r'^[A-Za-z0-9_-]{1,48}$');

  static String key(String value) {
    if (!_key.hasMatch(value)) throw ArgumentError('Invalid cache key.');
    return value;
  }

  static String namespace(String value) {
    if (!_namespace.hasMatch(value))
      throw ArgumentError('Invalid cache namespace.');
    return value;
  }

  static int valueBytes(String value) {
    if (value.length > maxValueBytes)
      throw ArgumentError('Cache value too large.');
    final bytes = utf8.encode(value).length;
    if (bytes > maxValueBytes) throw ArgumentError('Cache value too large.');
    return bytes;
  }

  static int ttlMs(Duration ttl) {
    final ms = ttl.inMilliseconds;
    if (ms < 1 || ms > const Duration(days: 30).inMilliseconds) {
      throw ArgumentError('Cache TTL must be between 1 ms and 30 days.');
    }
    return ms;
  }
}

final class CacheUnavailable implements Exception {
  const CacheUnavailable();
  @override
  String toString() => 'Cache backend unavailable.';
}
