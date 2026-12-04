import '../config.dart';
import '../container.dart';
import '../provider.dart';
import 'disk.dart';

final class StorageManager {
  StorageManager(Map<String, StorageDisk> disks, {this.defaultDisk = 'private'})
    : _disks = Map.unmodifiable(disks) {
    if (!_disks.containsKey(defaultDisk) ||
        _disks.keys.any(
          (name) => !RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(name),
        )) {
      throw ArgumentError('Invalid storage disk configuration.');
    }
  }
  final Map<String, StorageDisk> _disks;
  final String defaultDisk;
  StorageDisk disk([String? name]) =>
      _disks[name ?? defaultDisk] ??
      (throw ArgumentError('Unknown storage disk.'));
}

final class StorageServiceProvider extends ServiceProvider {
  const StorageServiceProvider(this.storage);
  final StorageManager storage;
  @override
  void register(Container container, AppConfig config) =>
      container.instance<StorageManager>(storage);
}
