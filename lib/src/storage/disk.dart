import 'dart:typed_data';

abstract interface class StorageDisk {
  Future<void> put(String key, List<int> bytes);
  Future<Uint8List?> get(String key);
  Future<bool> exists(String key);
  Future<bool> delete(String key);
}

/// Logical object keys, not paths supplied directly to filesystem APIs.
/// Restrict to portable ASCII components, no empty/dot/hidden components,
/// Windows device names, separators other than slash, or encoded traversal.
abstract final class StorageKey {
  static final _part = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,119}$');
  static final _device = RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
    caseSensitive: false,
  );
  static List<String> parse(String key) {
    final parts = key.split('/');
    if (key.length > 512 ||
        parts.length > 16 ||
        parts.any(
          (p) => !_part.hasMatch(p) || p.endsWith('.') || _device.hasMatch(p),
        )) {
      throw ArgumentError('Invalid storage object key.');
    }
    return List.unmodifiable(parts);
  }
}

final class StorageFailure implements Exception {
  const StorageFailure();
  @override
  String toString() => 'Private storage operation failed.';
}
