import 'dart:async';
import 'dart:io';

import 'config.dart';
import 'container.dart';
import 'http.dart';
import 'provider.dart';
import 'router.dart';
import 'runtime.dart';

final class Application {
  Application.configure({
    required void Function(Router) routes,
    List<Middleware> middleware = const [],
    void Function(Container)? services,
    List<ServiceProvider> providers = const [],
    AppConfig? config,
    int? maxJsonBodyBytes,
    HttpRuntime? runtime,
  }) : config = config ?? AppConfig(),
       runtime = runtime ?? HttpRuntime(),
       _middleware = List.unmodifiable(middleware),
       _providers = List.unmodifiable(providers),
       _maxJsonBodyBytes =
           maxJsonBodyBytes ?? config?.maxJsonBodyBytes ?? 1048576 {
    if (_maxJsonBodyBytes <= 0) {
      throw ArgumentError.value(_maxJsonBodyBytes, 'maxJsonBodyBytes');
    }
    container.instance<AppConfig>(this.config);
    container.instance<HttpRuntime>(this.runtime);
    for (final provider in _providers) {
      provider.register(container, this.config);
    }
    services?.call(container);
    container.seal();
    routes(_router);
    _router.seal();
  }

  final AppConfig config;
  final HttpRuntime runtime;
  final Container container = Container();
  final Router _router = Router();
  final List<Middleware> _middleware;
  final List<ServiceProvider> _providers;
  final int _maxJsonBodyBytes;
  final List<ServiceProvider> _activeProviders = [];
  Future<void>? _bootFuture;
  Future<HttpServer>? _serveFuture;
  Future<void>? _shutdownFuture;
  HttpServer? _server;
  bool _closing = false;
  bool _failed = false;
  final Set<Future<void>> _requests = {};
  final Set<WebSocket> _sockets = {};
  final Set<Future<void>> _socketHandlers = {};

  /// False while starting, draining, or after a failure.
  bool get isReady => _server != null && !_closing && !_failed;

  List<({String method, String path})> get routes => _router.routes;

  /// Boot once, even if several callers request boot concurrently.
  Future<void> boot() {
    if (_closing || _failed) {
      return Future.error(StateError('Application is closed or failed.'));
    }
    return _bootFuture ??= Future<void>.microtask(_bootProviders);
  }

  Future<void> _bootProviders() async {
    try {
      for (final provider in _providers) {
        _activeProviders.add(provider);
        await provider.boot(this);
      }
    } catch (_) {
      _failed = true;
      await _rollback();
      rethrow;
    }
  }

  Future<void> _rollback() async {
    try {
      await _stopProviders();
    } catch (_) {
      // Preserve the original startup error.
      stderr.writeln('Provider cleanup failed after startup error.');
    }
  }

  Future<void> _stopProviders() async {
    Object? firstError;
    StackTrace? firstStack;
    while (_activeProviders.isNotEmpty) {
      final provider = _activeProviders.removeLast();
      try {
        await provider.shutdown(this);
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  Future<HttpServer> serve({
    InternetAddress? address,
    int? port,
    bool shared = false,
  }) {
    if (_closing || _failed || _serveFuture != null) {
      return Future.error(
        StateError('Application cannot start another server.'),
      );
    }
    return _serveFuture = _startServer(address, port, shared);
  }

  Future<HttpServer> _startServer(
    InternetAddress? address,
    int? port,
    bool shared,
  ) async {
    await boot();
    try {
      final server = await HttpServer.bind(
        address ?? config.address,
        port ?? config.port,
        shared: shared,
      );
      _server = server;
      server.serverHeader = null;
      server.listen((request) {
        final task = _handle(request);
        _requests.add(task);
        unawaited(task.whenComplete(() => _requests.remove(task)));
      });
      return server;
    } catch (_) {
      _failed = true;
      await _rollback();
      rethrow;
    }
  }

  /// Stop accepting requests, drain accepted requests and WebSockets, then
  /// close providers in reverse boot order. The deadline includes provider
  /// cleanup. A timeout force-closes network connections and is reported to the
  /// caller; Dart Futures themselves cannot be forcibly cancelled.
  /// An application instance cannot be restarted after shutdown.
  Future<void> shutdown({
    bool force = false,
    Duration timeout = const Duration(seconds: 30),
  }) {
    if (timeout <= Duration.zero || timeout > const Duration(minutes: 5)) {
      return Future.error(ArgumentError.value(timeout, 'timeout'));
    }
    return _shutdownFuture ??= _shutdown(force, timeout);
  }

  Future<void> _shutdown(bool force, Duration timeout) async {
    _closing = true;
    final draining = _drain(force);
    try {
      await draining.timeout(timeout);
    } on TimeoutException {
      _failed = true;
      // Do not dispose resources out from under running handlers. The ongoing
      // drain will clean them up if handlers eventually finish; a supervisor
      // can terminate the isolate after the bounded deadline.
      unawaited(draining.catchError((Object _) {}));
      final server = _server;
      if (server != null) {
        unawaited(
          server
              .close(force: true)
              .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        );
      }
      for (final socket in _sockets.toList()) {
        unawaited(
          socket
              .close(WebSocketStatus.goingAway, 'Server shutting down')
              .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        );
      }
      throw TimeoutException(
        'Application shutdown deadline exceeded.',
        timeout,
      );
    }
  }

  Future<void> _drain(bool force) async {
    try {
      await (_serveFuture ?? _bootFuture);
    } catch (_) {
      // Failed startup already rolled back providers.
    }
    final closingServer = _server?.close(force: force);
    for (final socket in _sockets.toList()) {
      unawaited(
        socket
            .close(WebSocketStatus.goingAway, 'Server shutting down')
            .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
      );
    }
    await closingServer;
    while (_requests.isNotEmpty) {
      await Future.wait(_requests.toList());
    }
    while (_socketHandlers.isNotEmpty) {
      await Future.wait(_socketHandlers.toList());
    }
    await _stopProviders();
  }

  Future<void> _handle(HttpRequest raw) async {
    final timer = Stopwatch()..start();
    final id = runtime.newRequestId();
    final accepted = !_closing && runtime.enter();
    var status = 0;
    try {
      raw.response.headers.set('x-request-id', id.value);
      if (!accepted) {
        raw.response.statusCode = 503;
        raw.response.headers.set('retry-after', '1');
        raw.response.headers.set('cache-control', 'no-store');
        raw.response.headers.contentType = ContentType.json;
        raw.response.persistentConnection = false;
        if (raw.method != 'HEAD')
          raw.response.write('{"message":"Server busy."}');
        await raw.response.close();
        status = 503;
      } else {
        status = await _handleRequest(raw, id);
      }
    } catch (_) {
      try {
        await raw.response.close();
      } catch (_) {}
    } finally {
      runtime.finish(
        id,
        raw.method,
        status,
        timer.elapsedMicroseconds,
        accepted: accepted,
      );
    }
  }

  Future<int> _handleRequest(HttpRequest raw, RequestId id) async {
    Response response;
    try {
      final match = _router.resolve(raw.method, raw.uri);
      final request = Request(
        raw,
        match.params,
        _maxJsonBodyBytes,
        bodyTimeout: runtime.bodyTimeout,
      );
      request.setAttribute<RequestId>(id);
      Handler handler =
          match.handler ??
          (_) {
            final result = Response.json({
              'message': match.status == 404
                  ? 'Not found.'
                  : 'Method not allowed.',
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
      for (final entry in error.headers.entries) {
        response = response.withHeader(entry.key, entry.value);
      }
    } catch (_) {
      stderr.writeln('Unhandled request error');
      response = Response.json({
        'message': 'Internal server error.',
      }, status: 500);
    }
    final upgrade = response.onUpgrade;
    if (upgrade != null) {
      if (_closing) {
        response = Response.json({
          'message': 'Server shutting down.',
        }, status: 503);
      } else if (raw.method != 'GET' ||
          !WebSocketTransformer.isUpgradeRequest(raw)) {
        response = Response.json({
          'message': 'Expected WebSocket upgrade.',
        }, status: 400);
      } else {
        try {
          final socket = await WebSocketTransformer.upgrade(
            raw,
            compression: CompressionOptions.compressionOff,
            maxPayloadLength: 16384,
          );
          _sockets.add(socket);
          if (_closing) {
            unawaited(
              socket
                  .close(WebSocketStatus.goingAway, 'Server shutting down')
                  .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
            );
          }
          final task = _serveSocket(socket, upgrade);
          _socketHandlers.add(task);
          unawaited(
            task.whenComplete(() {
              _sockets.remove(socket);
              _socketHandlers.remove(task);
            }),
          );
          return 101;
        } catch (_) {
          try {
            await raw.response.close();
          } catch (_) {}
          return 0;
        }
      }
    }
    try {
      raw.response.statusCode = response.status;
      response.headers.forEach(
        (name, value) => raw.response.headers.set(name, value),
      );
      raw.response.headers.set('x-content-type-options', 'nosniff');
      if (response.status >= 400) {
        raw.response.headers.set('cache-control', 'no-store');
      }
      if (_closing || response.status == 413 || response.status == 408)
        raw.response.persistentConnection = false;
      if (raw.method != 'HEAD' &&
          response.status != 204 &&
          response.status != 304) {
        raw.response.write(response.body);
      }
      await raw.response.close();
      return response.status;
    } catch (_) {
      try {
        await raw.response.close();
      } catch (_) {
        // A disconnected client must not terminate the server.
      }
      return 0;
    }
  }

  Future<void> _serveSocket(
    WebSocket socket,
    Future<void> Function(WebSocket) handler,
  ) async {
    try {
      await handler(socket);
    } catch (_) {
      try {
        await socket.close(1011, 'Connection error');
      } catch (_) {}
    }
  }
}
