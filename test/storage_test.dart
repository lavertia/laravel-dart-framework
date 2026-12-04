import 'dart:convert';
import 'dart:io';

import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/storage.dart';
import 'package:test/test.dart';

void main() {
  test('private storage round trip, overwrite, missing, deletion, size and named disks', () async {
    final root = await Directory.systemTemp.createTemp('ld-storage-');
    addTearDown(() => root.delete(recursive: true));
    final disk = LocalDisk(root.path + '/private', maxBytes: 32);
    final app = Application.configure(
      routes: (_) {},
      providers: [
        StorageServiceProvider(StorageManager({'private': disk})),
      ],
    );
    await app.boot();
    addTearDown(app.shutdown);
    final store = app.container.make<StorageManager>().disk();
    expect(await store.get('reports/missing.json'), isNull);
    expect(await store.exists('reports/missing.json'), isFalse);
    await store.put('reports/item.json', utf8.encode('مرحبا'));
    expect(utf8.decode((await store.get('reports/item.json'))!), 'مرحبا');
    await store.put('reports/item.json', [0, 255, 7]);
    expect(await store.get('reports/item.json'), [0, 255, 7]);
    await expectLater(
      store.put('large', List.filled(33, 0)),
      throwsArgumentError,
    );
    await expectLater(store.put('invalid', [256]), throwsArgumentError);
    expect(await store.delete('reports/item.json'), isTrue);
    expect(await store.delete('reports/item.json'), isFalse);
    expect(
      () => app.container.make<StorageManager>().disk('unknown'),
      throwsArgumentError,
    );
  });

  test(
    'reject traversal, hidden paths, reserved names and symbolic links',
    () async {
      final root = await Directory.systemTemp.createTemp('ld-storage-guard-');
      addTearDown(() => root.delete(recursive: true));
      final private = await Directory(root.path + '/private').create();
      final outside = await Directory(root.path + '/outside').create();
      final secret = await File(outside.path + '/secret.txt')
          .writeAsString('outside');
      final disk = LocalDisk(private.path);
      for (final key in [
        '../outside/secret.txt',
        '/absolute',
        'a//b',
        'a/../b',
        r'a\b',
        'a/%2e%2e/b',
        '.hidden',
        'x/NUL.txt',
        'drive:C',
        'a/trailing.',
      ]) {
        await expectLater(disk.put(key, [1]), throwsArgumentError);
      }
      if (!Platform.isWindows) {
        await Link(private.path + '/link').create(outside.path);
        await Link(private.path + '/file-link').create(secret.path);
        for (final key in ['link/secret.txt', 'file-link']) {
          await expectLater(disk.get(key), throwsA(isA<StorageFailure>()));
          await expectLater(disk.put(key, [1]), throwsA(isA<StorageFailure>()));
          await expectLater(disk.delete(key), throwsA(isA<StorageFailure>()));
        }
        expect(await secret.readAsString(), 'outside');
      }
    },
  );

  test('concurrent atomic replacements leave a whole object', () async {
    final root = await Directory.systemTemp.createTemp('ld-storage-atomic-');
    addTearDown(() => root.delete(recursive: true));
    final disk = LocalDisk(root.path);
    final one = List.filled(4096, 1), two = List.filled(4096, 2);
    await disk.put('object.bin', one);
    await Future.wait([
      disk.put('object.bin', one),
      disk.put('object.bin', two),
    ]);
    final result = (await disk.get('object.bin'))!;
    expect(result.length, 4096);
    expect(result.every((b) => b == result.first), isTrue);
    expect((await root.list().toList()).length, 1);
  }, skip: Platform.isWindows ? 'Atomic replacement tested on POSIX.' : false);
}
