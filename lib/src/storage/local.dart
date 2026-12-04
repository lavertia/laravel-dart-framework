import 'dart:io';
import 'dart:typed_data';

import 'disk.dart';

/// Private filesystem disk for a directory exclusively owned by the service.
/// Reject existing symlink components; this is not a sandbox against a hostile
/// local process that can race filesystem changes. Never share the directory
/// with untrusted local writers or serve it directly through a web server.
final class LocalDisk implements StorageDisk {
  LocalDisk(String root, {this.maxBytes = 8388608})
    : _directory = Directory(root).absolute {
    if (root.trim().isEmpty || maxBytes < 1 || maxBytes > 67108864) {
      throw ArgumentError('Invalid local storage configuration.');
    }
  }
  final Directory _directory;
  final int maxBytes;
  Future<String>? _resolved;
  String _join(String parent, String part) =>
      parent + Platform.pathSeparator + part;

  Future<String> _root() => _resolved ??= _initialize();

  Future<String> _initialize() async {
    final type = await FileSystemEntity.type(
      _directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      await _directory.create(recursive: true);
    } else if (type != FileSystemEntityType.directory) {
      throw const StorageFailure();
    }
    if (await FileSystemEntity.type(_directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const StorageFailure();
    }
    return _directory.resolveSymbolicLinks();
  }

  Future<String?> _path(
    List<String> parts, {
    required bool createParents,
  }) async {
    var current = await _root();
    for (final part in parts.take(parts.length - 1)) {
      current = _join(current, part);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        if (!createParents) return null;
        await Directory(current).create();
      } else if (type != FileSystemEntityType.directory) {
        throw const StorageFailure();
      }
      if (await FileSystemEntity.type(current, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw const StorageFailure();
      }
    }
    final target = _join(current, parts.last);
    final type = await FileSystemEntity.type(target, followLinks: false);
    if (type == FileSystemEntityType.notFound)
      return createParents ? target : null;
    if (type != FileSystemEntityType.file) throw const StorageFailure();
    return target;
  }

  @override
  Future<void> put(String key, List<int> bytes) async {
    final parts = StorageKey.parse(key);
    if (bytes.length > maxBytes || bytes.any((b) => b < 0 || b > 255)) {
      throw ArgumentError('Invalid or oversized storage value.');
    }
    final snapshot = Uint8List.fromList(bytes);
    Directory? temporary;
    try {
      final target = (await _path(parts, createParents: true))!;
      temporary = await File(target).parent.createTemp('.ld-write-');
      final file = File(_join(temporary.path, 'payload'));
      await file.writeAsBytes(snapshot, flush: true);
      // Same-filesystem rename prevents readers seeing a partially written file
      // on supported local POSIX filesystems. Concurrent writers: last wins.
      await file.rename(target);
    } on FileSystemException {
      throw const StorageFailure();
    } finally {
      if (temporary != null) {
        try {
          await temporary.delete(recursive: true);
        } on FileSystemException {
          /* Orphan temp directories require maintenance. */
        }
      }
    }
  }

  @override
  Future<Uint8List?> get(String key) async {
    final parts = StorageKey.parse(key);
    RandomAccessFile? handle;
    try {
      final path = await _path(parts, createParents: false);
      if (path == null) return null;
      handle = await File(path).open();
      if (await handle.length() > maxBytes) throw const StorageFailure();
      final bytes = await handle.read(maxBytes + 1);
      if (bytes.length > maxBytes) throw const StorageFailure();
      return bytes;
    } on FileSystemException {
      throw const StorageFailure();
    } finally {
      await handle?.close();
    }
  }

  @override
  Future<bool> exists(String key) async {
    final parts = StorageKey.parse(key);
    try {
      return await _path(parts, createParents: false) != null;
    } on FileSystemException {
      throw const StorageFailure();
    }
  }

  @override
  Future<bool> delete(String key) async {
    final parts = StorageKey.parse(key);
    try {
      final path = await _path(parts, createParents: false);
      if (path == null) return false;
      await File(path).delete();
      return true;
    } on FileSystemException {
      throw const StorageFailure();
    }
  }
}
