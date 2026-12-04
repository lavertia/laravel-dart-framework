import 'dart:io';

import 'package:laravel_dart_framework/laravel.dart';

Application benchmarkApplication() => Application.configure(
  routes: (router) {
    router.get('/up', (_) => Response.json({'status': 'ok'}));
    router.get(
      '/json',
      (_) => Response.json({
        'message': 'Hello, world!',
        'items': [1, 2, 3],
      }),
    );
    router.get('/cpu', (_) {
      var count = 0;
      for (var value = 2; value <= 20000; value++) {
        var prime = true;
        for (var divisor = 2; divisor * divisor <= value; divisor++) {
          if (value % divisor == 0) {
            prime = false;
            break;
          }
        }
        if (prime) count++;
      }
      return Response.json({'primes': count});
    });
  },
);

Future<void> main() async {
  try {
    final env = Environment.load(path: null);
    final supervisor = await ServerSupervisor.start(
      factory: benchmarkApplication,
      config: SupervisorConfig(
        host: '127.0.0.1',
        port: env.integer('PORT', fallback: 18090),
        workers: env.integer('HTTP_WORKERS', fallback: 1),
      ),
    );
    stdout.writeln('ready');
    exit(await supervisor.runUntilSignal());
  } catch (_) {
    stderr.writeln('Benchmark server failed.');
    exit(1);
  }
}
