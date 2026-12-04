import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:laravel_client/laravel_client.dart';

/// A platform storage error with no token, plugin message or keychain details.
final class FlutterTokenStorageException implements Exception {
  const FlutterTokenStorageException();
  @override
  String toString() => 'Unable to access the secure session store.';
}

/// The recommended default: native OS secure storage; transient memory on web.
///
/// Web tokens never go to localStorage, sessionStorage or an encrypted browser
/// persistence layer. Memory storage does not protect a running page from XSS.
TokenStore createPlatformTokenStore({
  required Uri apiBaseUrl,
  FlutterSecureStorage? secureStorage,
}) {
  if (kIsWeb) return MemoryTokenStore();
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.macOS:
      return FlutterSecureTokenStore(
        apiBaseUrl: apiBaseUrl,
        storage: secureStorage,
      );
    case TargetPlatform.linux:
    case TargetPlatform.windows:
    case TargetPlatform.fuchsia:
      throw UnsupportedError(
        'Supply an explicit TokenStore for this platform. '
        'The default integration targets Android, iOS, macOS and web.',
      );
  }
}

/// Native-only implementation, scoped to an API origin and app keychain.
final class FlutterSecureTokenStore implements TokenStore {
  FlutterSecureTokenStore({
    required Uri apiBaseUrl,
    FlutterSecureStorage? storage,
  }) : _storage =
           storage ??
           const FlutterSecureStorage(
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.unlocked_this_device,
               synchronizable: false,
             ),
             mOptions: MacOsOptions(
               accessibility: KeychainAccessibility.unlocked_this_device,
               synchronizable: false,
             ),
           ),
       _key = _storageKey(apiBaseUrl),
       _origin = apiBaseUrl.origin {
    if (kIsWeb) {
      throw UnsupportedError(
        'Persistent bearer-token storage is intentionally unavailable on web. '
        'Use createPlatformTokenStore or MemoryTokenStore.',
      );
    }
  }

  final FlutterSecureStorage _storage;
  final String _key;
  final String _origin;

  static String _storageKey(Uri baseUrl) {
    if (!baseUrl.hasAuthority ||
        baseUrl.host.isEmpty ||
        baseUrl.userInfo.isNotEmpty ||
        baseUrl.hasQuery ||
        baseUrl.hasFragment ||
        (baseUrl.path.isNotEmpty && baseUrl.path != '/') ||
        !['https', 'http'].contains(baseUrl.scheme)) {
      throw ArgumentError(
        'Expected an API origin without credentials, path or query.',
      );
    }
    final normalized = baseUrl.origin;
    if (normalized.length > 2048)
      throw ArgumentError('API base URL is too long.');
    final namespace = base64Url
        .encode(utf8.encode(normalized))
        .replaceAll('=', '');
    return 'laravel_dart.auth.v1.$namespace';
  }

  @override
  Future<StoredToken?> read() async {
    String? raw;
    try {
      raw = await _storage.read(key: _key);
    } catch (_) {
      throw const FlutterTokenStorageException();
    }
    if (raw == null) return null;
    try {
      if (raw.length > 16384) throw const FormatException();
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic> ||
          json['version'] != 1 ||
          json['token'] is! String ||
          json['expires_at'] is! String ||
          json['origin'] != _origin) {
        throw const FormatException();
      }
      final token = json['token'] as String;
      final expiresAt = DateTime.tryParse(json['expires_at'] as String);
      if (token.isEmpty ||
          token.length > 8192 ||
          expiresAt == null ||
          !expiresAt.isUtc) {
        throw const FormatException();
      }
      return StoredToken(
        value: token,
        expiresAt: expiresAt.toUtc(),
        origin: _origin,
      );
    } catch (_) {
      // A malformed record cannot authenticate. Remove only this API's record.
      await clear();
      return null;
    }
  }

  @override
  Future<void> write(StoredToken token) async {
    if (token.value.isEmpty ||
        token.value.length > 8192 ||
        token.origin != _origin) {
      throw const FlutterTokenStorageException();
    }
    final raw = jsonEncode({
      'version': 1,
      'origin': token.origin,
      'token': token.value,
      'expires_at': token.expiresAt.toUtc().toIso8601String(),
    });
    try {
      await _storage.write(key: _key, value: raw);
    } catch (_) {
      throw const FlutterTokenStorageException();
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      throw const FlutterTokenStorageException();
    }
  }

  @override
  String toString() => 'FlutterSecureTokenStore(<redacted>)';
}
