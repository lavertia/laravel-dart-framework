import 'store.dart';

final class _Entry {
  const _Entry(this.value, this.expires, this.bytes);
  final String value;
  final int expires, bytes;
}

/// Isolate-local bounded LRU. TTL is absolute since insertion, not sliding.
/// Mutations contain no await points and are atomic in this isolate only.
final class MemoryCacheStore implements CacheStore {
  MemoryCacheStore({
    this.maxEntries = 1024,
    this.maxBytes = 16777216,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (maxEntries < 1 ||
        maxEntries > 100000 ||
        maxBytes < 1 ||
        maxBytes > 268435456) {
      throw ArgumentError('Invalid memory cache limits.');
    }
  }

  final int maxEntries, maxBytes;
  final DateTime Function() _clock;
  final _items = <String, _Entry>{};
  int _bytes = 0;
  bool _closed = false;

  void _guard() {
    if (_closed) throw StateError('Cache store is closed.');
  }

  int get size => _items.length;
  int get usedBytes => _bytes;
  int get _now => _clock().millisecondsSinceEpoch;

  _Entry? _remove(String key) {
    final previous = _items.remove(key);
    if (previous != null) _bytes -= previous.bytes;
    return previous;
  }

  _Entry? _live(String key) {
    final previous = _remove(key);
    if (previous == null || previous.expires <= _now) return null;
    _items[key] = previous;
    _bytes += previous.bytes;
    return previous;
  }

  void _put(String key, String value, Duration ttl) {
    final bytes = CacheRules.valueBytes(value);
    final expires = _now + CacheRules.ttlMs(ttl);
    // Key plus UTF-8 value length, not total Dart object memory.
    final weight = bytes + key.length;
    if (weight > maxBytes)
      throw ArgumentError('Entry exceeds memory cache budget.');
    _remove(key);
    _items[key] = _Entry(value, expires, weight);
    _bytes += weight;
    while (_items.length > maxEntries || _bytes > maxBytes) {
      _remove(_items.keys.first);
    }
  }

  @override
  Future<String?> get(String key) async {
    _guard();
    return _live(CacheRules.key(key))?.value;
  }

  @override
  Future<void> put(String key, String value, Duration ttl) async {
    _guard();
    _put(CacheRules.key(key), value, ttl);
  }

  @override
  Future<bool> add(String key, String value, Duration ttl) async {
    _guard();
    key = CacheRules.key(key);
    CacheRules.valueBytes(value);
    CacheRules.ttlMs(ttl);
    if (_live(key) != null) return false;
    _put(key, value, ttl);
    return true;
  }

  @override
  Future<bool> forget(String key) async {
    _guard();
    return _live(CacheRules.key(key)) != null && _remove(key) != null;
  }

  @override
  Future<void> close() async {
    _closed = true;
    _items.clear();
    _bytes = 0;
  }
}
