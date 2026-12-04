import 'dart:convert';
import 'dart:io';

import 'application.dart';

/// Real loopback HTTP test transport using an ephemeral port.
final class TestClient {
  TestClient._(this._app, this._server);
  final Application _app;
  final HttpServer _server;
  final HttpClient _client = HttpClient();

  static Future<TestClient> start(Application app) async => TestClient._(
    app,
    await app.serve(address: InternetAddress.loopbackIPv4, port: 0),
  );

  Future<TestResponse> request(
    String method,
    String path, {
    Object? json,
    Map<String, String> headers = const {},
  }) async {
    if (!path.startsWith('/') || path.startsWith('//')) {
      throw ArgumentError('Expected a local absolute path.');
    }
    final uri = Uri.parse('http://127.0.0.1:' + _server.port.toString() + path);
    final request = await _client.openUrl(method, uri);
    request.followRedirects = false;
    if (json != null) request.headers.contentType = ContentType.json;
    headers.forEach((name, value) => request.headers.set(name, value));
    if (json != null) request.write(jsonEncode(json));
    final response = await request.close();
    final body = await utf8.decoder.bind(response).join();
    final responseHeaders = <String, List<String>>{};
    response.headers.forEach((name, values) {
      responseHeaders[name] = List.unmodifiable(values);
    });
    return TestResponse(
      response.statusCode,
      body,
      Map.unmodifiable(responseHeaders),
    );
  }

  Future<void> close() async {
    _client.close(force: true);
    await _app.shutdown(force: true);
  }
}

final class TestResponse {
  const TestResponse(this.status, this.body, this.headers);
  final int status;
  final String body;
  final Map<String, List<String>> headers;

  Object? json() => jsonDecode(body);
}
