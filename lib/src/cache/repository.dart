import 'dart:convert';

import '../application.dart';
import '../config.dart';
import '../container.dart';
import '../provider.dart';
import 'store.dart';

/// JSON-only cache values. Null means missing. A remembered loader is
/// coalesced only within this repository/isolate; no distributed lock.
final class CacheRepository {
  CacheRepository(this.store, {this.maxLoads = 256}) {
    if (maxLoads < 1 || maxLoads > 1024)
      throw ArgumentError('Invalid cache loader limit.');
  }
  final CacheStore store;
  final int maxLoads;
  final _loading = <String, Future<Object>>{};

  Future<Object?> get(String key) async {
    final raw = await store.get(key);
    return raw == null ? null : jsonDecode(raw);
  }

  Future<T?> read<T>(String key, T Function(Object) decode) async {
    final value = await get(key);
    return value == null ? null : decode(value);
  }

  Future<void> put(String key, Object value, Duration ttl) =>
      store.put(key, jsonEncode(value), ttl);
  Future<bool> add(String key, Object value, Duration ttl) =>
      store.add(key, jsonEncode(value), ttl);
  Future<bool> forget(String key) => store.forget(key);

  Future<Object> remember(
    String key,
    Duration ttl,
    Future<Object> Function() load,
  ) async {
    CacheRules.key(key);
    CacheRules.ttlMs(ttl);
    final cached = await get(key);
    if (cached != null) return cached;
    final existing = _loading[key];
    if (existing != null) return existing;
    if (_loading.length >= maxLoads) throw const CacheUnavailable();
    final future = Future<Object>.microtask(() async {
      final result = await load();
      await put(key, result, ttl);
      return result;
    });
    _loading[key] = future;
    try {
      return await future;
    } finally {
      _loading.remove(key);
    }
  }
}

final class CacheServiceProvider extends ServiceProvider {
  const CacheServiceProvider(this.store);
  final CacheStore store;

  @override
  void register(Container container, AppConfig config) {
    container.instance<CacheStore>(store);
    container.instance<CacheRepository>(CacheRepository(store));
  }

  @override
  Future<void> shutdown(Application app) => store.close();
}
