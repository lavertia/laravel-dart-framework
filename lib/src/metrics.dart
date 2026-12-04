import 'dart:async';
import 'dart:io';

/// Administrative HTTP listener. Deliberately restricted to a loopback address;
/// expose through an authenticated TLS proxy or an SSH tunnel when necessary.
final class MetricsConfig {
  MetricsConfig({this.host = '127.0.0.1', this.port = 9090, this.bearerToken}) {
    final address = InternetAddress.tryParse(host);
    if (address == null || !address.isLoopback || port < 0 || port > 65535) {
      throw ArgumentError(
        'Metrics must bind a literal loopback IP and valid port.',
      );
    }
    final token = bearerToken;
    if (token != null &&
        (token.length < 32 ||
            token.length > 4096 ||
            !RegExp(r'^[\x21-\x7e]+$').hasMatch(token))) {
      throw ArgumentError(
        'Metrics bearer token must be 32-4096 printable characters.',
      );
    }
  }

  final String host;
  final int port;
  final String? bearerToken;
}

/// Prometheus text exposition with fixed, bounded labels. Snapshots contain no
/// paths, query strings, principals, credentials, or request payloads.
abstract final class PrometheusMetrics {
  static String render(Map<String, Object?> snapshot) {
    final output = StringBuffer();
    void scalar(String name, String help, String type, num value) {
      output.writeln('# HELP laravel_dart_$name $help');
      output.writeln('# TYPE laravel_dart_$name $type');
      output.writeln('laravel_dart_$name $value');
    }

    scalar(
      'workers',
      'Configured HTTP workers.',
      'gauge',
      _number(snapshot['workers']),
    );
    scalar(
      'workers_ready',
      'HTTP workers currently ready.',
      'gauge',
      _number(snapshot['workers_ready']),
    );
    scalar(
      'http_requests_total',
      'Completed HTTP requests.',
      'counter',
      _number(snapshot['requests']),
    );
    scalar(
      'http_requests_active',
      'Active admitted HTTP requests.',
      'gauge',
      _number(snapshot['active']),
    );
    scalar(
      'http_requests_peak',
      'Sum of per-worker peak request concurrency.',
      'gauge',
      _number(snapshot['peak_active']),
    );
    scalar(
      'http_overloaded_total',
      'Requests rejected by admission or drain.',
      'counter',
      _number(snapshot['overloaded']),
    );
    output.writeln(
      '# HELP laravel_dart_http_responses_total Completed responses by status class.',
    );
    output.writeln('# TYPE laravel_dart_http_responses_total counter');
    final statuses = snapshot['statuses'] as Map? ?? const {};
    for (final status in ['aborted', '1xx', '2xx', '3xx', '4xx', '5xx']) {
      output.writeln(
        'laravel_dart_http_responses_total{status="$status"} ${_number(statuses[status])}',
      );
    }
    output.writeln(
      '# HELP laravel_dart_http_request_duration_seconds HTTP request duration.',
    );
    output.writeln(
      '# TYPE laravel_dart_http_request_duration_seconds histogram',
    );
    final buckets = snapshot['latency_buckets'] as Map? ?? const {};
    for (final bound in _boundsUs) {
      output.writeln(
        'laravel_dart_http_request_duration_seconds_bucket{le="${bound / 1000000}"} ${_number(buckets['le_${bound}_us'])}',
      );
    }
    output.writeln(
      'laravel_dart_http_request_duration_seconds_bucket{le="+Inf"} ${_number(snapshot['requests'])}',
    );
    output.writeln(
      'laravel_dart_http_request_duration_seconds_sum ${_number(snapshot['duration_us_sum']) / 1000000}',
    );
    output.writeln(
      'laravel_dart_http_request_duration_seconds_count ${_number(snapshot['requests'])}',
    );
    return output.toString();
  }

  static const _boundsUs = [
    1000,
    5000,
    10000,
    25000,
    50000,
    100000,
    250000,
    500000,
    1000000,
    5000000,
  ];

  static num _number(Object? value) => value is num ? value : 0;

  static Map<String, Object?> aggregate(
    Iterable<Map<String, Object?>> workers, {
    required int configured,
    required int ready,
  }) {
    final result = <String, Object?>{
      'workers': configured,
      'workers_ready': ready,
      for (final key in [
        'requests',
        'active',
        'peak_active',
        'overloaded',
        'duration_us_sum',
      ])
        key: 0,
      'statuses': <String, int>{
        for (final key in ['aborted', '1xx', '2xx', '3xx', '4xx', '5xx'])
          key: 0,
      },
      'latency_buckets': <String, int>{
        for (final bound in _boundsUs) 'le_${bound}_us': 0,
        'inf': 0,
      },
    };
    for (final worker in workers) {
      for (final key in [
        'requests',
        'active',
        'peak_active',
        'overloaded',
        'duration_us_sum',
      ]) {
        result[key] = (result[key] as int) + (worker[key] as int? ?? 0);
      }
      for (final field in ['statuses', 'latency_buckets']) {
        final target = result[field] as Map<String, int>;
        final source = worker[field] as Map? ?? const {};
        for (final key in target.keys) {
          target[key] = target[key]! + (source[key] as int? ?? 0);
        }
      }
    }
    return result;
  }
}

/// Internal transport used by ServerSupervisor; its listener is independent of
/// application middleware and cannot accidentally publish metrics on the API.
final class MetricsListener {
  MetricsListener._(this._server, this._snapshot, this._ready, this._token);

  static Future<MetricsListener> start({
    required MetricsConfig config,
    required Future<Map<String, Object?>> Function() snapshot,
    required bool Function() ready,
  }) async {
    final server = await HttpServer.bind(
      InternetAddress(config.host),
      config.port,
    );
    server.serverHeader = null;
    final listener = MetricsListener._(
      server,
      snapshot,
      ready,
      config.bearerToken,
    );
    server.listen((request) => unawaited(listener._handle(request)));
    return listener;
  }

  final HttpServer _server;
  final Future<Map<String, Object?>> Function() _snapshot;
  final bool Function() _ready;
  final String? _token;
  int _active = 0;
  int get port => _server.port;

  Future<void> close() async {
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.set('cache-control', 'no-store');
    response.headers.set('x-content-type-options', 'nosniff');
    response.persistentConnection = false;
    if (_active >= 4) {
      response.statusCode = 503;
      try {
        await response.close();
      } catch (_) {}
      return;
    }
    _active++;
    try {
      final token = _token;
      if (token != null &&
          !_constantTimeEquals(
            request.headers.value('authorization') ?? '',
            'Bearer $token',
          )) {
        response.statusCode = 401;
        response.headers.set('www-authenticate', 'Bearer');
      } else if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = 405;
        response.headers.set('allow', 'GET, HEAD');
      } else if (request.uri.path == '/live') {
        response.statusCode = 200;
        if (request.method != 'HEAD') response.write('live\n');
      } else if (request.uri.path == '/ready') {
        var ready = _ready();
        if (ready) {
          // Lifecycle flags alone cannot detect a blocked worker event loop.
          // Reuse the same coalesced, bounded mailbox probe as metrics scrapes.
          final snapshot = await _snapshot().timeout(
            const Duration(seconds: 3),
          );
          ready = _ready() && snapshot['workers_ready'] == snapshot['workers'];
        }
        response.statusCode = ready ? 200 : 503;
        if (request.method != 'HEAD')
          response.write(ready ? 'ready\n' : 'not ready\n');
      } else if (request.uri.path == '/metrics') {
        final snapshot = await _snapshot().timeout(const Duration(seconds: 3));
        response.headers.set(
          'content-type',
          'text/plain; version=0.0.4; charset=utf-8',
        );
        if (request.method != 'HEAD')
          response.write(PrometheusMetrics.render(snapshot));
      } else {
        response.statusCode = 404;
      }
    } catch (_) {
      response.statusCode = 503;
    } finally {
      try {
        await response.close();
      } catch (_) {}
      _active--;
    }
  }

  static bool _constantTimeEquals(String actual, String expected) {
    var difference = actual.length ^ expected.length;
    // Loop over the configured secret length, independent of the supplied token.
    for (var i = 0; i < expected.length; i++) {
      difference |=
          expected.codeUnitAt(i) ^
          (i < actual.length ? actual.codeUnitAt(i) : 0);
    }
    return difference == 0;
  }
}
