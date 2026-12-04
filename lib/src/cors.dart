import 'dart:io';

import 'http.dart';
import 'router.dart';

/// Explicit browser access for a bearer-token API. Disabled until registered.
/// This policy never permits browser cookies or substitutes for authorization.
final class CorsPolicy {
  CorsPolicy({
    required Iterable<String> origins,
    Iterable<String> pathPrefixes = const ['/api'],
    Iterable<String> methods = const [
      'GET',
      'HEAD',
      'POST',
      'PUT',
      'PATCH',
      'DELETE',
    ],
    Iterable<String> headers = const [
      'authorization',
      'content-type',
      'accept',
    ],
    this.maxAge = const Duration(minutes: 10),
    bool allowLocalHttp = false,
  }) : origins = Set.unmodifiable(
         origins.map((origin) => _origin(origin, allowLocalHttp)),
       ),
       pathPrefixes = List.unmodifiable(pathPrefixes),
       methods = Set.unmodifiable(methods),
       headers = Set.unmodifiable(
         headers.map((header) => header.toLowerCase()),
       ) {
    if (this.origins.isEmpty ||
        this.origins.length > 32 ||
        this.pathPrefixes.isEmpty ||
        this.pathPrefixes.length > 16 ||
        this.pathPrefixes.any(
          (path) =>
              !RegExp(r'^/[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*$').hasMatch(path),
        ) ||
        this.methods.isEmpty ||
        this.methods.length > 8 ||
        this.methods.any(
          (method) => !const {
            'GET',
            'HEAD',
            'POST',
            'PUT',
            'PATCH',
            'DELETE',
            'OPTIONS',
          }.contains(method),
        ) ||
        this.headers.isEmpty ||
        this.headers.length > 32 ||
        this.headers.any(
          (header) =>
              !_headerName.hasMatch(header) ||
              header == '*' ||
              header == 'cookie',
        ) ||
        maxAge < Duration.zero ||
        maxAge > const Duration(hours: 1)) {
      throw ArgumentError('Invalid CORS policy.');
    }
  }

  final Set<String> origins;
  final List<String> pathPrefixes;
  final Set<String> methods;
  final Set<String> headers;
  final Duration maxAge;
  static final _headerName = RegExp(r'^[a-z][a-z0-9-]{0,63}$');

  static String _origin(String input, bool allowLocalHttp) {
    final uri = Uri.tryParse(input);
    if (input.length > 512 ||
        uri == null ||
        uri.host.isEmpty ||
        uri.host.contains('*') ||
        uri.userInfo.isNotEmpty ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        input.contains(RegExp(r'[\s\\]')) ||
        uri.port < 1 ||
        uri.port > 65535 ||
        (uri.scheme != 'https' &&
            !(allowLocalHttp &&
                uri.scheme == 'http' &&
                const {'localhost', '127.0.0.1', '::1'}.contains(uri.host)))) {
      throw ArgumentError(
        'CORS origins must be exact HTTPS origins; local HTTP requires explicit opt-in.',
      );
    }
    return uri.origin;
  }

  Future<Response> middleware(Request request, Handler next) async {
    final path = request.uri.path;
    if (!pathPrefixes.any(
      (prefix) => path == prefix || path.startsWith('$prefix/'),
    )) {
      return next(request);
    }
    final origin = request.header('origin');
    if (origin == null) return _vary(await next(request), ['Origin']);
    if (origin.length > 512 || !origins.contains(origin)) {
      return _vary(_denied(), ['Origin']);
    }
    final requestedMethod = request.header('access-control-request-method');
    if (request.method == 'OPTIONS' && requestedMethod != null) {
      final requestedHeaders =
          request.header('access-control-request-headers') ?? '';
      final names = requestedHeaders.isEmpty
          ? <String>[]
          : requestedHeaders
                .split(',')
                .map((value) => value.trim().toLowerCase())
                .toList();
      if (!methods.contains(requestedMethod) ||
          requestedHeaders.length > 2048 ||
          names.length > 32 ||
          names.any(
            (name) => !_headerName.hasMatch(name) || !headers.contains(name),
          )) {
        return _vary(_denied(), [
          'Origin',
          'Access-Control-Request-Method',
          'Access-Control-Request-Headers',
        ]);
      }
      return _vary(
        _allow(Response.text('', status: 204), origin)
            .withHeader('access-control-allow-methods', methods.join(', '))
            .withHeader('access-control-allow-headers', headers.join(', '))
            .withHeader('access-control-max-age', maxAge.inSeconds.toString()),
        [
          'Origin',
          'Access-Control-Request-Method',
          'Access-Control-Request-Headers',
        ],
      );
    }
    if (!methods.contains(request.method)) return _vary(_denied(), ['Origin']);
    Response response;
    try {
      response = await next(request);
    } on HttpFailure catch (error) {
      // Error responses need the same CORS policy so a browser can distinguish
      // expired credentials, forbidden actions and field validation failures.
      response = Response.json({
        'message': error.message,
        if (error.details != null) 'errors': error.details,
      }, status: error.status);
      for (final entry in error.headers.entries) {
        response = response.withHeader(entry.key, entry.value);
      }
    } catch (_) {
      stderr.writeln('Unhandled request error');
      response = Response.json({
        'message': 'Internal server error.',
      }, status: 500);
    }
    return _vary(_allow(response, origin), ['Origin']);
  }

  static Response _denied() => Response.json({
    'message': 'Origin or preflight is not allowed.',
  }, status: 403).withHeader('cache-control', 'no-store');

  static Response _allow(Response response, String origin) => response
      .withoutHeader('access-control-allow-credentials')
      .withHeader('access-control-allow-origin', origin)
      .withHeader('access-control-expose-headers', 'x-request-id, retry-after')
      .withHeader('cache-control', 'no-store');

  static Response _vary(Response response, List<String> names) {
    final existing =
        response.headers['vary']
            ?.split(',')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList() ??
        [];
    if (existing.contains('*')) return response;
    for (final name in names) {
      if (!existing.any((value) => value.toLowerCase() == name.toLowerCase()))
        existing.add(name);
    }
    return response.withHeader('vary', existing.join(', '));
  }
}
