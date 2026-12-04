import 'dart:async';
import 'dart:io';

import 'container.dart';
import 'http.dart';
import 'router.dart';

final class Application {
  Application.configure({
    required void Function(Router) routes,
    List<Middleware> middleware = const [],
    void Function(Container)? services,
    int maxJsonBodyBytes = 1048576,
  })  : _middleware = List.unmodifiable(middleware),
        _maxJsonBodyBytes = maxJsonBodyBytes {
    if (maxJsonBodyBytes <= 0) throw ArgumentError.value(maxJsonBodyBytes);
    services?.call(container);
    routes(_router);
    _router.seal();
  }

  final Container container = Container();
  final Router _router = Router();
  final List<Middleware> _middleware;
  final int _maxJsonBodyBytes;

  Future<HttpServer> serve({
    InternetAddress? address,
    int port = 8080,
    bool shared = false,
  }) async {
    final server = await HttpServer.bind(
        address ?? InternetAddress.loopbackIPv4, port, shared: shared);
    server.serverHeader = null;
    server.listen((request) => unawaited(_handle(request)));
    return server;
  }

  Future<void> _handle(HttpRequest raw) async {
    Response response;
    try {
      final match = _router.resolve(raw.method, raw.uri);
      final request = Request(raw, match.params, _maxJsonBodyBytes);
      Handler handler = match.handler ??
          (_) {
            final result = Response.json({
              'message': match.status == 404 ? 'Not found.' : 'Method not allowed.',
            }, status: match.status);
            return match.status == 405
                ? result.withHeader('allow', match.allowed.join(', '))
                : result;
          };
      for (final middleware in [..._middleware, ...match.middleware].reversed) {
        final next = handler;
        handler = (request) => middleware(request, next);
      }
      response = await handler(request);
    } on HttpFailure catch (error) {
      response = Response.json({
        'message': error.message,
        if (error.details != null) 'errors': error.details,
      }, status: error.status);
    } catch (_) {
      stderr.writeln('Unhandled request error');
      response =
          Response.json({'message': 'Internal server error.'}, status: 500);
    }
    try {
      raw.response.statusCode = response.status;
      response.headers.forEach((name, value) => raw.response.headers.set(name, value));
      raw.response.headers.set('x-content-type-options', 'nosniff');
      if (response.status == 413) raw.response.persistentConnection = false;
      if (raw.method != 'HEAD' &&
          response.status != 204 &&
          response.status != 304) {
        raw.response.write(response.body);
      }
      await raw.response.close();
    } catch (_) {
      try {
        await raw.response.close();
      } catch (_) {
        // A disconnected client must not terminate the server.
      }
    }
  }
}
