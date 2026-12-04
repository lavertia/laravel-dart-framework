import 'dart:async';
import 'dart:convert';

import 'package:laravel_contracts/laravel_contracts.dart';

import 'errors.dart';
import 'notification_stream.dart';
import 'tokens.dart';
import 'transport.dart';
import 'transport_dio.dart'
    if (dart.library.js_interop) 'transport_web.dart'
    as platform;

/// A token-free authenticated UI snapshot. Role is display data, not authority.
final class AuthSession {
  const AuthSession({required this.user, required this.expiresAt});
  final UserDto user;
  final DateTime expiresAt;
  @override
  String toString() => 'AuthSession(<redacted>)';
}

final class LaravelClient {
  LaravelClient({
    required Uri baseUrl,
    TokenStore? tokenStore,
    ApiTransport? transport,
    bool allowInsecureLoopback = false,
    bool allowInsecureAndroidEmulator = false,
    this.requestTimeout = const Duration(seconds: 30),
    this.storageTimeout = const Duration(seconds: 10),
    this.maxResponseBytes = 1048576,
    this.maxRequestBytes = 65536,
    this.maxConcurrentRequests = 8,
    DateTime Function()? clock,
  }) : baseUrl = _validateBase(
         baseUrl,
         allowInsecureLoopback,
         allowInsecureAndroidEmulator,
       ),
       _transport = transport ?? platform.createTransport(),
       _clock = clock ?? DateTime.now {
    if (requestTimeout <= Duration.zero ||
        requestTimeout > const Duration(minutes: 2) ||
        storageTimeout <= Duration.zero ||
        storageTimeout > const Duration(minutes: 1) ||
        maxResponseBytes < 1024 ||
        maxResponseBytes > 16777216 ||
        maxRequestBytes < 1024 ||
        maxRequestBytes > 1048576 ||
        maxConcurrentRequests < 1 ||
        maxConcurrentRequests > 64) {
      _transport.close();
      throw ArgumentError('Invalid client limits.');
    }
    auth = AuthApi._(this, tokenStore ?? MemoryTokenStore());
    products = ProductsApi._(this);
    categories = CategoriesApi._(this);
    notifications = NotificationsApi._(this);
  }
  final Uri baseUrl;
  final Duration requestTimeout, storageTimeout;
  final int maxResponseBytes, maxRequestBytes, maxConcurrentRequests;
  final ApiTransport _transport;
  final DateTime Function() _clock;
  final Set<RequestCancellation> _requests = {};
  bool _closed = false;
  Future<void>? _closing;
  late final AuthApi auth;
  late final ProductsApi products;
  late final CategoriesApi categories;
  late final NotificationsApi notifications;

  static Uri _validateBase(Uri value, bool loopback, bool emulator) {
    final local =
        loopback && ['127.0.0.1', '::1', 'localhost'].contains(value.host);
    final android = emulator && value.host == '10.0.2.2';
    if (value.host.isEmpty ||
        !RegExp(r'^[A-Za-z0-9.:-]+$').hasMatch(value.host) ||
        value.userInfo.isNotEmpty ||
        value.hasQuery ||
        value.hasFragment ||
        (value.path.isNotEmpty && value.path != '/') ||
        value.port < 1 ||
        value.port > 65535 ||
        !(value.scheme == 'https' ||
            value.scheme == 'http' && (local || android))) {
      throw ArgumentError(
        'Use an HTTPS API origin, or explicitly enabled local development origin.',
      );
    }
    return Uri.parse(value.origin);
  }

  void _checkOpen() {
    if (_closed)
      throw const ApiTransportException(ApiTransportFailure.cancelled);
  }

  Uri _uri(String path, Map<String, String>? query) {
    if (path.length > 2048 ||
        !path.startsWith('/') ||
        path.startsWith('//') ||
        path.contains(RegExp(r'[\x00-\x20\x7f\\?#]'))) {
      throw ArgumentError(
        'Expected a root-relative API path without a query or fragment.',
      );
    }
    // Check before Uri.parse normalizes dot segments (including %2e%2e).
    try {
      for (final segment in path.split('/')) {
        final part = Uri.decodeComponent(segment);
        if (part == '.' ||
            part == '..' ||
            part.contains(RegExp(r'[\x00-\x20\x7f\\/]'))) {
          throw const FormatException();
        }
      }
    } on FormatException {
      throw ArgumentError('Invalid API path.');
    }
    final parsed = Uri.tryParse(path);
    if (parsed == null ||
        parsed.hasScheme ||
        parsed.hasAuthority ||
        parsed.pathSegments.any(
          (part) =>
              part == '.' ||
              part == '..' ||
              part.contains(RegExp(r'[\x00-\x20\x7f\\/]')),
        )) {
      throw ArgumentError('Invalid API path.');
    }
    if (query != null &&
        (query.length > 32 ||
            query.entries.any(
              (e) => e.key.length > 64 || e.value.length > 2048,
            ))) {
      throw ArgumentError('Query parameters exceed the configured contract.');
    }
    final resolved = baseUrl.resolve(path).replace(queryParameters: query);
    if (resolved.origin != baseUrl.origin || resolved.toString().length > 8192)
      throw ArgumentError('Invalid API URL.');
    return resolved;
  }

  /// Low-level extension point used by generated typed endpoints. It cannot set
  /// arbitrary headers or send a bearer token outside the configured origin.
  Future<Object?> requestJson(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
    bool authenticated = true,
  }) async {
    _checkOpen();
    final uri = _uri(path, query);
    final credential = authenticated
        ? await auth._credentialForRequest()
        : null;
    return _send(method, uri, body: body, credential: credential);
  }

  Future<Object?> _send(
    String method,
    Uri uri, {
    Map<String, Object?>? body,
    _Credential? credential,
    bool allowChangedSession = false,
  }) async {
    _checkOpen();
    if (!const {
          'GET',
          'POST',
          'PUT',
          'PATCH',
          'DELETE',
          'HEAD',
        }.contains(method) ||
        (body != null && (method == 'GET' || method == 'HEAD')))
      throw ArgumentError('Unsupported request method/body.');
    List<int>? bytes;
    try {
      if (body != null) bytes = utf8.encode(jsonEncode(body));
    } catch (_) {
      throw ArgumentError('Expected explicit JSON request values.');
    }
    if (bytes != null && bytes.length > maxRequestBytes)
      throw const ApiTransportException(ApiTransportFailure.oversized);
    if (_requests.length >= maxConcurrentRequests)
      throw const ApiException('Too many API requests are active.');
    final cancellation = RequestCancellation();
    _requests.add(cancellation);
    try {
      final response =
          await Future.any<TransportResponse>([
            _transport.send(
              TransportRequest(
                method: method,
                uri: uri,
                headers: {
                  'accept': 'application/json',
                  if (body != null) 'content-type': 'application/json',
                  if (credential != null)
                    'authorization': 'Bearer ${credential.token.value}',
                },
                body: bytes,
                timeout: requestTimeout,
                maxResponseBytes: maxResponseBytes,
                cancellation: cancellation,
              ),
            ),
            cancellation.whenCancelled.then<TransportResponse>(
              (_) => throw const ApiTransportException(
                ApiTransportFailure.cancelled,
              ),
            ),
          ]).timeout(
            requestTimeout,
            onTimeout: () {
              cancellation.cancel();
              throw const ApiTransportException(ApiTransportFailure.timeout);
            },
          );
      _checkOpen();
      if (response.statusCode < 100 || response.statusCode > 599)
        throw const ApiTransportException(ApiTransportFailure.invalidResponse);
      if (response.statusCode >= 300 && response.statusCode < 400)
        throw const ApiTransportException(ApiTransportFailure.redirect);
      if (response.body.length > maxResponseBytes)
        throw const ApiTransportException(ApiTransportFailure.oversized);
      final status = response.statusCode;
      if (status == 401 && credential != null)
        await auth._clearIfCurrent(credential.revision);
      if (!allowChangedSession &&
          credential != null &&
          status != 401 &&
          credential.revision != auth._revision) {
        throw const ApiSessionChangedException();
      }
      Object? value;
      if (response.body.isNotEmpty) {
        try {
          value = jsonDecode(utf8.decode(response.body));
        } catch (_) {
          if (status < 400)
            throw const ApiTransportException(
              ApiTransportFailure.invalidResponse,
            );
        }
      }
      final rawId = response.headers['x-request-id'];
      final requestId =
          rawId != null && RegExp(r'^[a-f0-9]{32}$').hasMatch(rawId)
          ? rawId
          : null;
      if (status >= 400) {
        throw switch (status) {
          401 => ApiUnauthorizedException(requestId: requestId),
          403 => ApiForbiddenException(requestId: requestId),
          404 => ApiNotFoundException(requestId: requestId),
          409 => ApiConflictException(requestId: requestId),
          422 => ApiValidationException(
            _fields(value, body, credential?.token.value),
            requestId: requestId,
          ),
          429 => ApiRateLimitException(
            retryAfterSeconds: _retry(response.headers['retry-after']),
            requestId: requestId,
          ),
          _ => ApiHttpException(status, requestId: requestId),
        };
      }
      if (status < 200)
        throw const ApiTransportException(ApiTransportFailure.invalidResponse);
      if (status == 204 || method == 'HEAD') {
        if (response.body.isNotEmpty && status == 204)
          throw const ApiTransportException(
            ApiTransportFailure.invalidResponse,
          );
        return null;
      }
      final type = response.headers['content-type']
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (type != 'application/json' &&
          !(type?.startsWith('application/') == true &&
              type!.endsWith('+json'))) {
        throw const ApiTransportException(ApiTransportFailure.invalidResponse);
      }
      return value;
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiTransportException(ApiTransportFailure.network);
    } finally {
      cancellation.cancel();
      _requests.remove(cancellation);
    }
  }

  static int? _retry(String? value) {
    if (value == null || !RegExp(r'^[0-9]{1,6}$').hasMatch(value)) return null;
    final seconds = int.tryParse(value);
    return seconds != null && seconds <= 86400 ? seconds : null;
  }

  static Map<String, List<String>> _fields(
    Object? value,
    Map<String, Object?>? body,
    String? token,
  ) {
    if (value is! Map || value['errors'] is! Map) return const {};
    final fields = value['errors'] as Map;
    final secrets = <String>[
      if (token != null) token,
      for (final key in ['password', 'current_password', 'token'])
        if (body?[key] is String && (body![key] as String).isNotEmpty)
          body[key] as String,
    ];
    final result = <String, List<String>>{};
    for (final entry in fields.entries.take(32)) {
      if (entry.key is! String ||
          !RegExp(r'^[A-Za-z0-9_.-]{1,128}$').hasMatch(entry.key as String))
        continue;
      final messages = entry.value is String
          ? [entry.value]
          : entry.value is List
          ? entry.value as List
          : const [];
      result[entry.key as String] = [
        for (final message in messages.take(4))
          if (message is String) _redact(message, secrets),
      ];
    }
    return result;
  }

  static String _redact(String message, List<String> secrets) {
    var safe = message;
    for (final secret in secrets) {
      safe = safe.replaceAll(secret, '[redacted]');
    }
    safe = safe.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ');
    return safe.length > 512 ? safe.substring(0, 512) : safe;
  }

  T _decode<T>(Object? value, T Function(Object?) decode) {
    try {
      return decode(value);
    } on ContractException {
      throw const ApiTransportException(ApiTransportFailure.invalidResponse);
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    if (_closed) return;
    _closed = true;
    for (final request in _requests.toList()) {
      request.cancel();
    }
    _transport.close();
    auth._dispose();
    await notifications._close();
  }
}

final class _Credential {
  const _Credential(this.token, this.revision);
  final StoredToken token;
  final int revision;
}

final class AuthApi {
  AuthApi._(this._client, this._store);
  final LaravelClient _client;
  final TokenStore _store;
  final StreamController<AuthSession?> _changes = StreamController.broadcast();
  Future<void> _storeTail = Future.value();
  Future<void>? _loading;
  StoredToken? _token;
  AuthSession? _session;
  bool _loaded = false, _storageBroken = false;
  int _revision = 0, _intent = 0;
  AuthSession? get session => _session;
  Stream<AuthSession?> get sessionChanges => _changes.stream;

  void _emit(AuthSession? value) {
    _session = value;
    if (!_changes.isClosed) _changes.add(value);
  }

  void _storageFailure() {
    _storageBroken = true;
    _revision++;
    _intent++;
    _token = null;
    _emit(null);
  }

  Future<T> _storage<T>(Future<T> Function() action) {
    if (_storageBroken) return Future.error(const ApiStorageException());
    final operation = _storeTail.then((_) async {
      if (_storageBroken) throw const ApiStorageException();
      try {
        return await action();
      } on ApiSessionChangedException {
        rethrow;
      } catch (_) {
        _storageFailure();
        throw const ApiStorageException();
      }
    });
    // Serialize actual completion, not a timed-out view of the storage future.
    _storeTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return operation.timeout(
      _client.storageTimeout,
      onTimeout: () {
        _storageFailure();
        throw const ApiStorageException();
      },
    );
  }

  Future<void> _ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    final revision = _revision;
    final saved = await _storage(_store.read);
    if (_client._closed || _loaded || revision != _revision) return;
    _loaded = true;
    if (saved == null || saved.origin != _client.baseUrl.origin) return;
    _token = saved;
    if (!saved.expiresAt.isAfter(_client._clock().toUtc()))
      await _clearIfCurrent(_revision);
  }

  Future<_Credential> _credentialForRequest() async {
    _client._checkOpen();
    await _ensureLoaded();
    if (_storageBroken) throw const ApiStorageException();
    final token = _token;
    if (token == null) throw const ApiUnauthorizedException();
    if (!token.expiresAt.isAfter(_client._clock().toUtc())) {
      await _clearIfCurrent(_revision);
      throw const ApiUnauthorizedException();
    }
    return _Credential(token, _revision);
  }

  Future<bool> _clearIfCurrent(int revision) async {
    if (revision != _revision) return false;
    _token = null;
    _loaded = true;
    _emit(null);
    final clearing = ++_revision;
    await _storage(() async {
      if (_revision == clearing && _token == null) await _store.clear();
    });
    return true;
  }

  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    _client._checkOpen();
    if (_storageBroken) throw const ApiStorageException();
    final intent = ++_intent;
    final value = await _client.requestJson(
      'POST',
      '/api/identity/login',
      body: {'email': email, 'password': password},
      authenticated: false,
    );
    final json = _client._decode(value, ContractJson.object);
    final user = _client._decode(json['user'], UserDto.fromJson);
    StoredToken token;
    try {
      final expiry = ContractJson.string(json['expires_at'], maximum: 40);
      final date = expiry.endsWith('Z') ? DateTime.tryParse(expiry) : null;
      if (date == null || !date.isAfter(_client._clock().toUtc()))
        throw const ContractException('Invalid token expiry.');
      token = StoredToken(
        value: ContractJson.string(json['token'], maximum: 46),
        expiresAt: date,
        origin: _client.baseUrl.origin,
      );
    } catch (_) {
      throw const ApiTransportException(ApiTransportFailure.invalidResponse);
    }
    final next = AuthSession(user: user, expiresAt: token.expiresAt);
    await _storage(() async {
      if (intent != _intent || _client._closed)
        throw const ApiSessionChangedException();
      await _store.write(token);
      if (intent != _intent || _client._closed || _storageBroken) {
        await _store.clear();
        throw const ApiSessionChangedException();
      }
      _loaded = true;
      _token = token;
      _revision++;
      _emit(next);
    });
    return next;
  }

  /// Restores only a matching-origin, unexpired credential, then verifies /me.
  /// Offline/network failure preserves the stored credential and throws.
  Future<AuthSession?> restoreSession() async {
    _client._checkOpen();
    final intent = ++_intent;
    await _ensureLoaded();
    if (intent != _intent) throw const ApiSessionChangedException();
    if (_token == null) return null;
    try {
      final credential = await _credentialForRequest();
      final value = await _client._send(
        'GET',
        _client._uri('/api/identity/me', null),
        credential: credential,
      );
      if (intent != _intent) throw const ApiSessionChangedException();
      final json = _client._decode(value, ContractJson.object);
      final next = AuthSession(
        user: _client._decode(json['user'], UserDto.fromJson),
        expiresAt: credential.token.expiresAt,
      );
      _emit(next);
      return next;
    } on ApiUnauthorizedException {
      return null;
    }
  }

  Future<UserDto> me() async {
    final credential = await _credentialForRequest();
    final value = await _client._send(
      'GET',
      _client._uri('/api/identity/me', null),
      credential: credential,
    );
    final json = _client._decode(value, ContractJson.object);
    final user = _client._decode(json['user'], UserDto.fromJson);
    _emit(AuthSession(user: user, expiresAt: credential.token.expiresAt));
    return user;
  }

  /// Clears local credentials first. A failed network revoke still throws;
  /// callers must not claim that the server token was revoked when offline.
  Future<void> logout() async {
    _client._checkOpen();
    final intent = ++_intent;
    await _ensureLoaded();
    if (intent != _intent) throw const ApiSessionChangedException();
    final token = _token;
    final credential = token == null ? null : _Credential(token, _revision);
    ApiStorageException? storageFailure;
    try {
      await _clearIfCurrent(_revision);
    } on ApiStorageException catch (error) {
      storageFailure = error;
    }
    if (credential != null) {
      try {
        await _client._send(
          'POST',
          _client._uri('/api/identity/logout', null),
          credential: credential,
          allowChangedSession: true,
        );
      } on ApiUnauthorizedException {
        /* Already revoked/expired. */
      } on ApiException {
        if (storageFailure == null) rethrow;
      }
    }
    // Even a successful server revoke does not establish that secure storage
    // was cleared. Keep this distinct from an offline revoke failure.
    if (storageFailure != null) throw storageFailure;
  }

  Future<void> clearSession({AuthSession? expectedSession}) async {
    _client._checkOpen();
    if (expectedSession != null && !identical(expectedSession, _session))
      return;
    _intent++;
    await _clearIfCurrent(_revision);
  }

  Future<void> changePassword({
    required String currentPassword,
    required String password,
  }) async {
    final credential = await _credentialForRequest();
    await _client._send(
      'POST',
      _client._uri('/api/identity/password/change', null),
      body: {'current_password': currentPassword, 'password': password},
      credential: credential,
    );
    await _clearIfCurrent(credential.revision);
  }

  Future<void> register({
    required String email,
    required String password,
  }) async {
    await _client.requestJson(
      'POST',
      '/api/identity/register',
      body: {'email': email, 'password': password},
      authenticated: false,
    );
  }

  Future<void> resendVerification({required String email}) async {
    await _client.requestJson(
      'POST',
      '/api/identity/verification/resend',
      body: {'email': email},
      authenticated: false,
    );
  }

  Future<void> forgotPassword({required String email}) async {
    await _client.requestJson(
      'POST',
      '/api/identity/password/forgot',
      body: {'email': email},
      authenticated: false,
    );
  }

  Future<void> verifyEmail({
    required String token,
    required String password,
  }) async {
    await _client.requestJson(
      'POST',
      '/api/identity/verify',
      body: {'token': token, 'password': password},
      authenticated: false,
    );
  }

  Future<void> resetPassword({
    required String token,
    required String password,
  }) async {
    await _client.requestJson(
      'POST',
      '/api/identity/password/reset',
      body: {'token': token, 'password': password},
      authenticated: false,
    );
  }

  void _dispose() {
    _intent++;
    _revision++;
    _token = null;
    _session = null;
    unawaited(_changes.close());
  }
}

void _positiveId(int id) {
  if (id < 1 || id > ContractJson.maxSafeInteger)
    throw ArgumentError('Expected a positive exact identifier.');
}

final class ProductsApi {
  ProductsApi._(this._client);
  final LaravelClient _client;
  Future<PageDto<ProductDto>> list({int page = 1, int perPage = 25}) async {
    if (page < 1 || page > 1000000 || perPage < 1 || perPage > 100)
      throw ArgumentError('Invalid pagination bounds.');
    final value = await _client.requestJson(
      'GET',
      '/api/products',
      query: {'page': '$page', 'per_page': '$perPage'},
    );
    return _client._decode(
      value,
      (j) => PageDto<ProductDto>.fromJson(j, ProductDto.fromJson),
    );
  }

  Future<ProductDto> find(int id) async {
    _positiveId(id);
    return _client._decode(
      await _client.requestJson('GET', '/api/products/$id'),
      ProductDto.fromJson,
    );
  }

  Future<ProductDto> create({
    required String name,
    required String sku,
    int? categoryId,
  }) async {
    if (categoryId != null) _positiveId(categoryId);
    return _client._decode(
      await _client.requestJson(
        'POST',
        '/api/products',
        body: {'name': name, 'sku': sku, 'category_id': categoryId},
      ),
      ProductDto.fromJson,
    );
  }

  Future<ProductDto> update(int id, {required String name}) async {
    _positiveId(id);
    return _client._decode(
      await _client.requestJson(
        'PATCH',
        '/api/products/$id',
        body: {'name': name},
      ),
      ProductDto.fromJson,
    );
  }

  Future<void> delete(int id) async {
    _positiveId(id);
    await _client.requestJson('DELETE', '/api/products/$id');
  }
}

final class CategoriesApi {
  CategoriesApi._(this._client);
  final LaravelClient _client;

  /// Backend currently returns first100 categories and ignores page parameters.
  Future<PageDto<CategoryDto>> list() async => _client._decode(
    await _client.requestJson('GET', '/api/categories'),
    (j) => PageDto<CategoryDto>.fromJson(j, CategoryDto.fromJson),
  );
  Future<CategoryDto> create({required String name}) async => _client._decode(
    await _client.requestJson('POST', '/api/categories', body: {'name': name}),
    CategoryDto.fromJson,
  );
}

final class NotificationsApi {
  NotificationsApi._(this._client);
  final LaravelClient _client;
  final Set<NotificationConnection> _connections = {};
  Completer<void>? _connecting;

  /// One receive-only native stream per client. The server must explicitly
  /// enable its bearer broadcast route. Browser callers use [inbox] instead.
  Future<NotificationConnection> watch({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    _client._checkOpen();
    if (_connecting != null || _connections.isNotEmpty) {
      throw const ApiException('A notification stream is already active.');
    }
    final connecting = Completer<void>();
    _connecting = connecting;
    try {
      final credential = await _client.auth._credentialForRequest();
      bool isCurrent() =>
          !_client._closed &&
          credential.revision == _client.auth._revision &&
          credential.token.expiresAt.isAfter(_client._clock().toUtc());
      final uri = _client.baseUrl.replace(
        scheme: _client.baseUrl.scheme == 'https' ? 'wss' : 'ws',
        path: '/api/broadcast/token/notifications',
      );
      late final NotificationConnection connection;
      try {
        connection = await openNotificationStream(
          uri,
          credential.token.value,
          isCurrent: isCurrent,
          invalidations: _client.auth.sessionChanges.map((_) {}),
          timeout: timeout,
        );
      } on ApiUnauthorizedException {
        await _client.auth._clearIfCurrent(credential.revision);
        rethrow;
      }
      if (!isCurrent()) {
        await connection.close();
        throw const ApiSessionChangedException();
      }
      _connections.add(connection);
      final expiry = Timer(
        credential.token.expiresAt.difference(_client._clock().toUtc()),
        () => unawaited(connection.close()),
      );
      unawaited(
        connection.done.then((_) {
          expiry.cancel();
          _connections.remove(connection);
        }),
      );
      return connection;
    } finally {
      _connecting = null;
      connecting.complete();
    }
  }

  Future<void> _close() async {
    await Future.wait(_connections.toList().map((item) => item.close()));
    await _connecting?.future;
  }

  Future<NotificationInboxDto> inbox() async => _client._decode(
    await _client.requestJson('GET', '/api/notifications'),
    NotificationInboxDto.fromJson,
  );
  Future<void> markRead(String id) async {
    if (!RegExp(r'^[A-Za-z0-9:._-]{1,128}$').hasMatch(id))
      throw ArgumentError('Invalid notification identifier.');
    await _client.requestJson(
      'POST',
      '/api/notifications/${Uri.encodeComponent(id)}/read',
    );
  }
}
