import 'dart:async';
import 'dart:convert';

import 'package:laravel_client/laravel_client.dart';

final now = DateTime.utc(2026, 12, 4);
final expiry = now.add(const Duration(hours: 8));
final tokenA = 'ld_${'a' * 43}';
final tokenB = 'ld_${'b' * 43}';
const userA = <String, Object?>{
  'id': 1,
  'email': 'a@example.test',
  'role': 'member',
  'email_verified': true,
};
const userB = <String, Object?>{
  'id': 2,
  'email': 'b@example.test',
  'role': 'member',
  'email_verified': true,
};
const product = <String, Object?>{
  'id': 1,
  'name': 'Coffee',
  'sku': 'COF',
  'category_id': null,
};
TransportResponse jsonResponse(
  Object? value, {
  int status = 200,
  Map<String, String> headers = const {},
}) => TransportResponse(
  statusCode: status,
  headers: {'content-type': 'application/json', ...headers},
  body: status == 204 ? [] : utf8.encode(jsonEncode(value)),
);
TransportResponse loginResponse({bool second = false}) => jsonResponse({
  'user': second ? userB : userA,
  'token': second ? tokenB : tokenA,
  'expires_at': expiry.toIso8601String(),
});
StoredToken savedToken({String? origin, bool expired = false}) => StoredToken(
  value: tokenA,
  expiresAt: expired ? now.subtract(const Duration(seconds: 1)) : expiry,
  origin: origin ?? 'https://api.example.test',
);

class FakeTransport implements ApiTransport {
  FakeTransport(this.handler);
  final FutureOr<TransportResponse> Function(TransportRequest) handler;
  final List<TransportRequest> requests = [];
  bool closed = false;
  @override
  Future<TransportResponse> send(TransportRequest request) async {
    requests.add(request);
    return await handler(request);
  }

  @override
  void close() {
    closed = true;
  }
}

class ControlledTransport implements ApiTransport {
  final List<TransportRequest> requests = [];
  final List<Completer<TransportResponse>> responses = [];
  bool closed = false;
  @override
  Future<TransportResponse> send(TransportRequest request) {
    requests.add(request);
    final response = Completer<TransportResponse>();
    responses.add(response);
    return response.future;
  }

  @override
  void close() {
    closed = true;
  }

  Future<void> waitFor(int count) async {
    for (var i = 0; i < 100; i++) {
      if (requests.length >= count) return;
      await Future<void>.delayed(Duration.zero);
    }
    throw StateError('Expected $count requests, got ${requests.length}.');
  }
}

class FailingStore implements TokenStore {
  FailingStore({
    this.failRead = false,
    this.failWrite = false,
    this.failClear = false,
  });
  bool failRead, failWrite, failClear;
  StoredToken? value;
  @override
  Future<StoredToken?> read() async {
    if (failRead) throw StateError('secret $tokenA');
    return value;
  }

  @override
  Future<void> write(StoredToken token) async {
    if (failWrite) throw StateError('secret $tokenA');
    value = token;
  }

  @override
  Future<void> clear() async {
    if (failClear) throw StateError('secret $tokenA');
    value = null;
  }
}

LaravelClient fakeClient(
  ApiTransport transport, {
  TokenStore? store,
  int maxResponseBytes = 1048576,
  int maxRequestBytes = 65536,
  int maxConcurrentRequests = 8,
  Duration requestTimeout = const Duration(seconds: 2),
  Duration storageTimeout = const Duration(seconds: 1),
}) => LaravelClient(
  baseUrl: Uri.parse('https://api.example.test'),
  transport: transport,
  tokenStore: store,
  clock: () => now,
  maxResponseBytes: maxResponseBytes,
  maxRequestBytes: maxRequestBytes,
  maxConcurrentRequests: maxConcurrentRequests,
  requestTimeout: requestTimeout,
  storageTimeout: storageTimeout,
);
