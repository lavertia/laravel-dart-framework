import 'dart:convert';
import 'dart:io';

import 'package:laravel_dart_framework/storage.dart';

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('ld-storage-native-');
  try {
    final disk = LocalDisk(root.path);
    await disk.put('private/example.txt', utf8.encode('Native storage'));
    if (utf8.decode((await disk.get('private/example.txt'))!) !=
        'Native storage') {
      throw StateError('Native storage smoke failed.');
    }
    if (!await disk.delete('private/example.txt'))
      throw StateError('Native storage delete failed.');
    print('Native storage smoke passed.');
  } finally {
    await root.delete(recursive: true);
  }
}
