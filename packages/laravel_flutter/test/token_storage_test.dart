import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:laravel_flutter/laravel_flutter.dart';

final class FakeSecureStorage extends FlutterSecureStorage {
  final records = <String, String>{};
  bool fail = false;
  String? lastKey;
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (fail) throw StateError('sensitive-platform-detail');
    lastKey = key;
    return records[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (fail) throw StateError('sensitive-platform-detail');
    lastKey = key;
    if (value != null) records[key] = value;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (fail) throw StateError('sensitive-platform-detail');
    records.remove(key);
  }
}

void main() {
  test(
    'default web storage is memory-only and persistent constructor refuses web',
    () async {
      final store = createPlatformTokenStore(
        apiBaseUrl: Uri.parse('https://api.example.test'),
      );
      expect(store, isA<MemoryTokenStore>());
      expect(
        () => FlutterSecureTokenStore(
          apiBaseUrl: Uri.parse('https://api.example.test'),
        ),
        throwsUnsupportedError,
      );
    },
    skip: !kIsWeb,
  );

  test(
    'native storage persists token expiry+origin and scopes API environments',
    () async {
      final platform = FakeSecureStorage();
      final first = FlutterSecureTokenStore(
        apiBaseUrl: Uri.parse('https://api.example.test'),
        storage: platform,
      );
      final second = FlutterSecureTokenStore(
        apiBaseUrl: Uri.parse('https://staging.example.test'),
        storage: platform,
      );
      final expires = DateTime.utc(2030);
      await first.write(
        StoredToken(
          value: 'ld_' + 'a' * 43,
          expiresAt: expires,
          origin: 'https://api.example.test',
        ),
      );
      expect((await first.read())?.expiresAt, expires);
      expect((await first.read())?.origin, 'https://api.example.test');
      expect(await second.read(), isNull);
      expect(first.toString(), isNot(contains('ld_' + 'a' * 43)));
      await second.clear();
      expect(await first.read(), isNotNull);
      await first.clear();
      expect(await first.read(), isNull);
    },
    skip: kIsWeb,
  );

  test(
    'corrupt and cross-origin records are discarded, never trusted',
    () async {
      final platform = FakeSecureStorage();
      final store = FlutterSecureTokenStore(
        apiBaseUrl: Uri.parse('https://api.example.test'),
        storage: platform,
      );
      await store.read();
      final key = platform.lastKey!;
      platform.records[key] = '{broken';
      expect(await store.read(), isNull);
      expect(platform.records, isEmpty);
      platform.records[key] = jsonEncode({
        'version': 1,
        'token': 'ld_' + 'b' * 43,
        'expires_at': '2030-01-01T00:00:00Z',
        'origin': 'https://other.example.test',
      });
      expect(await store.read(), isNull);
      expect(platform.records, isEmpty);
    },
    skip: kIsWeb,
  );

  test(
    'plugin failures and wrong-origin writes expose only safe storage errors',
    () async {
      final platform = FakeSecureStorage()..fail = true;
      final store = FlutterSecureTokenStore(
        apiBaseUrl: Uri.parse('https://api.example.test'),
        storage: platform,
      );
      await expectLater(
        store.read(),
        throwsA(isA<FlutterTokenStorageException>()),
      );
      expect(
        const FlutterTokenStorageException().toString(),
        isNot(contains('sensitive-platform-detail')),
      );
      await expectLater(
        store.write(
          StoredToken(
            value: 'ld_' + 'b' * 43,
            expiresAt: DateTime.utc(2030),
            origin: 'https://other.example.test',
          ),
        ),
        throwsA(isA<FlutterTokenStorageException>()),
      );
    },
    skip: kIsWeb,
  );
}
