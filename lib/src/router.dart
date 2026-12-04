import 'dart:async';

import 'http.dart';

typedef Handler = FutureOr<Response> Function(Request request);
typedef Middleware = FutureOr<Response> Function(Request request, Handler next);

final class Router {
  final List<_Route> _routes = [];
  final List<({String prefix, List<Middleware> middleware})> _groups = [];
  bool _sealed = false;

  List<({String method, String path})> get routes => List.unmodifiable(
    _routes.map((route) => (method: route.method, path: route.path)),
  );

  void get(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) => add('GET', path, handler, middleware: middleware);

  void post(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) => add('POST', path, handler, middleware: middleware);

  void put(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) => add('PUT', path, handler, middleware: middleware);

  void patch(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) => add('PATCH', path, handler, middleware: middleware);

  void delete(
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) => add('DELETE', path, handler, middleware: middleware);

  void group(
    String prefix,
    void Function(Router) routes, {
    List<Middleware> middleware = const [],
  }) {
    if (_sealed) throw StateError('Routes are sealed.');
    _validatePath(prefix);
    _groups.add((
      prefix: prefix == '/' ? '' : prefix,
      middleware: List.unmodifiable(middleware),
    ));
    try {
      routes(this);
    } finally {
      _groups.removeLast();
    }
  }

  void add(
    String method,
    String path,
    Handler handler, {
    List<Middleware> middleware = const [],
  }) {
    if (_sealed) throw StateError('Routes are sealed.');
    _validatePath(path);
    final prefix = _groups.map((group) => group.prefix).join();
    final fullPath = prefix.isNotEmpty && path == '/' ? prefix : '$prefix$path';
    final route = _Route(method.toUpperCase(), fullPath, handler, [
      for (final group in _groups) ...group.middleware,
      ...middleware,
    ]);
    if (_routes.any(
      (r) => r.method == route.method && r.shape == route.shape,
    )) {
      throw StateError('Duplicate route: $method $fullPath');
    }
    _routes.add(route);
  }

  static void _validatePath(String path) {
    if (!path.startsWith('/') ||
        path.contains('?') ||
        path.contains('#') ||
        path.contains('//') ||
        (path.length > 1 && path.endsWith('/'))) {
      throw ArgumentError.value(path, 'path', 'Invalid route path.');
    }
  }

  void seal() {
    _routes.sort((a, b) {
      final length = a.segments.length.compareTo(b.segments.length);
      if (length != 0) return length;
      for (var i = 0; i < a.segments.length; i++) {
        final order = (a.isParameter(i) ? 1 : 0).compareTo(
          b.isParameter(i) ? 1 : 0,
        );
        if (order != 0) return order;
      }
      return a.shape.compareTo(b.shape);
    });
    _sealed = true;
  }

  RouteResolution resolve(String method, Uri uri) {
    final allowed = <String>{};
    RouteResolution? headFallback;
    for (final route in _routes) {
      final params = route.match(uri.pathSegments);
      if (params == null) continue;
      final match = RouteResolution(
        route.handler,
        params,
        route.middleware,
        200,
        [],
      );
      if (route.method == method) return match;
      if (method == 'HEAD' && route.method == 'GET') {
        headFallback ??= match;
      }
      allowed.add(route.method);
      if (route.method == 'GET') allowed.add('HEAD');
    }
    return headFallback ??
        RouteResolution(
          null,
          const {},
          const [],
          allowed.isEmpty ? 404 : 405,
          allowed.toList()..sort(),
        );
  }
}

final class RouteResolution {
  const RouteResolution(
    this.handler,
    this.params,
    this.middleware,
    this.status,
    this.allowed,
  );

  final Handler? handler;
  final Map<String, String> params;
  final List<Middleware> middleware;
  final int status;
  final List<String> allowed;
}

final class _Route {
  _Route(this.method, this.path, this.handler, List<Middleware> middleware)
    : segments = path == '/' ? const [] : path.substring(1).split('/'),
      middleware = List.unmodifiable(middleware) {
    final names = <String>{};
    for (final segment in segments) {
      if (segment.contains('{') || segment.contains('}')) {
        if (!RegExp(r'^\{[a-zA-Z_][a-zA-Z0-9_]*\}$').hasMatch(segment)) {
          throw ArgumentError('Invalid parameter: $segment');
        }
        if (!names.add(segment)) {
          throw ArgumentError('Duplicate parameter: $segment');
        }
      }
    }
  }

  final String method;
  final String path;
  final List<String> segments;
  final Handler handler;
  final List<Middleware> middleware;

  bool isParameter(int i) => segments[i].startsWith('{');
  String get shape =>
      segments.map((s) => s.startsWith('{') ? '{}' : s).join('/');

  Map<String, String>? match(List<String> path) {
    if (path.length != segments.length) return null;
    final params = <String, String>{};
    for (var i = 0; i < path.length; i++) {
      if (isParameter(i)) {
        if (path[i].isEmpty || path[i].contains('/')) return null;
        params[segments[i].substring(1, segments[i].length - 1)] = path[i];
      } else if (segments[i] != path[i]) {
        return null;
      }
    }
    return params;
  }
}
