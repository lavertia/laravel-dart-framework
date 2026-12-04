import 'dart:convert';
import 'dart:io';

/// Bounded local load generator. Measures end-to-end HTTP latency, not CPU
/// microbenchmarks. Never accepts arbitrary remote targets.
Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln(
      'Usage: dart run tool/benchmark.dart http://127.0.0.1:8080/up requests concurrency',
    );
    exitCode = 2;
    return;
  }
  final uri = Uri.tryParse(args[0]),
      count = int.tryParse(args[1]),
      concurrency = int.tryParse(args[2]);
  if (uri == null ||
      uri.scheme != 'http' ||
      !['127.0.0.1', '::1', 'localhost'].contains(uri.host) ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      count == null ||
      count < 1 ||
      count > 100000 ||
      concurrency == null ||
      concurrency < 1 ||
      concurrency > 256 ||
      concurrency > count) {
    stderr.writeln('Invalid local benchmark configuration.');
    exitCode = 2;
    return;
  }
  final client = HttpClient()
    ..maxConnectionsPerHost = concurrency
    ..connectionTimeout = const Duration(seconds: 5);
  var issued = 0, errors = 0;
  final samples = <int>[];
  Future<void> request({required bool measure}) async {
    final timer = Stopwatch()..start();
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 5));
      req.followRedirects = false;
      final response = await req.close().timeout(const Duration(seconds: 10));
      var bytes = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        bytes += chunk.length;
        if (bytes > 1048576) throw StateError('Benchmark response too large.');
      }
      if (response.statusCode < 200 || response.statusCode >= 300)
        throw StateError('Unexpected status.');
    } catch (_) {
      if (measure) errors++;
    } finally {
      if (measure) samples.add(timer.elapsedMicroseconds);
    }
  }

  try {
    // Small warm-up; measured samples start after all warm-up requests.
    for (var i = 0; i < 50; i++) {
      await request(measure: false);
    }
    final total = Stopwatch()..start();
    await Future.wait(
      List.generate(concurrency, (_) async {
        while (issued < count) {
          issued++;
          await request(measure: true);
        }
      }),
    );
    total.stop();
    samples.sort();
    int percentile(double p) =>
        samples[((samples.length * p).ceil() - 1).clamp(0, samples.length - 1)];
    final seconds = total.elapsedMicroseconds / 1000000;
    stdout.writeln(
      jsonEncode({
        'requests': count,
        'concurrency': concurrency,
        'errors': errors,
        'elapsed_seconds': seconds,
        'requests_per_second': count / seconds,
        'successful_requests_per_second': (count - errors) / seconds,
        'p50_us': percentile(0.50),
        'p95_us': percentile(0.95),
        'p99_us': percentile(0.99),
        'load_generator_rss_bytes': ProcessInfo.currentRss,
        'dart': Platform.version.split(' ').first,
        'logical_processors': Platform.numberOfProcessors,
        'platform': Platform.operatingSystem,
        'timestamp_utc': DateTime.now().toUtc().toIso8601String(),
      }),
    );
    if (errors > 0) exitCode = 1;
  } finally {
    client.close(force: true);
  }
}
