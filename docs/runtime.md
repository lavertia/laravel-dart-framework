# HTTP runtime, workers, and observability

The Phase 6 runtime consists of bounded HTTP admission, absolute JSON body read deadlines, request IDs, per-isolate counters, an AOT-compatible isolate supervisor, graceful draining, and a separate loopback Prometheus listener. These controls are foundations for operating the framework; they are not an independent security certification or evidence of a particular production capacity.

## Application limits

```dart
final app = Application.configure(
  runtime: HttpRuntime(
    maxConcurrentRequests: 256,
    bodyTimeout: const Duration(seconds: 15),
    onRequest: (event) => stdout.writeln(jsonEncode(event.toJson())),
  ),
  routes: (router) {
    router.get('/up', (_) => Response.json({'status': 'ok'}));
  },
);
```

Admission counts accepted HTTP handlers in one isolate. Excess requests receive HTTP 503, `Retry-After: 1`, and a nonpersistent response without consuming their bodies. Set capacity according to the resource limits of the application, including database connections. With four workers and a cap of 256, the process can admit up to 1,024 handlers; the cap is not a process-wide quota.

The JSON deadline covers the whole body read, not an idle gap between chunks. Deadline expiry raises an HTTP 408 failure in the handler; an incomplete request may cause `dart:io` to close its connection before an HTTP response is transmitted. Oversized JSON raises 413. These controls do not limit TCP connections, HTTP header read time, arbitrary handler execution, or resource use in application callbacks. Configure those limits at a trusted reverse proxy and use bounded external I/O.

WebSocket handshakes count as HTTP requests. Live sockets are tracked for shutdown; `BroadcastHub` independently limits peers and their lifetime. Broadcasting remains local to the worker that owns the connection. Multiple HTTP workers do not provide a distributed WebSocket broker.

## Request IDs and logs

Each accepted or rejected request receives a random 128-bit ID in `X-Request-ID`. Application code can retrieve `request.attribute<RequestId>()`. A supplied incoming ID is not trusted.

`HttpRuntime.snapshot()` exposes fixed latency buckets, status classes, active/peak counts, overloads, and cumulative elapsed microseconds. `onRequest` receives a `RequestEvent` with a bounded method category, generated ID, response status, duration, and overload flag. No request URL, query string, headers, body, credentials, or stack traces are included. Status `0` means an aborted response, and `101` means a completed WebSocket handshake. Log callbacks must be fast and nonblocking; callback errors do not fail the request.

## Trusted reverse proxies

`TrustedProxies(['127.0.0.1', '::1']).middleware` may be registered before application middleware when those exact addresses belong to your proxy. Trust defaults to an empty allowlist. Wildcards, CIDR ranges, hostnames, unspecified addresses, and scoped/ported address strings are rejected. Equivalent IPv6 forms and IPv4-mapped IPv6 addresses are canonicalized.

`Request.socketPeerAddress` always exposes the actual TCP peer. `Request.peerAddress` uses the validated request-local `ClientAddress` when this middleware resolves one; existing identity rate limits therefore distinguish external clients behind an approved proxy. A direct untrusted caller's forwarding header is ignored, including malformed values.

For a trusted immediate peer, `X-Forwarded-For` is limited to 1,024 bytes and 16 numeric IP hops. The middleware validates the whole list, then walks from right to left through allowlisted proxy hops and selects the first untrusted address. It does not use an attacker-controlled leftmost prefix. Malformed chains produce HTTP 400. `X-Forwarded-Host`, `X-Forwarded-Proto`, and other headers do not configure trust or override the application's origin.

Allowlisting loopback trusts local processes able to reach that listener. A container gateway is not necessarily loopback; configure only the actual proxy network peer, and restrict network access to the application listener. Never allowlist an address range simply because it is private. Without trusted-proxy middleware, callers behind a proxy share its socket address and therefore its peer rate-limit bucket.

## Multi-isolate server

Create a top-level or static factory that constructs a new application and its services. Do not capture a live application, SQL pool, socket, file handle, or request identity in a closure.

```dart
import 'dart:io';
import 'package:laravel_dart_framework/laravel.dart';

Application createWorkerApp() => Application.configure(
  routes: (router) {
    router.get('/up', (_) => Response.json({'status': 'ok'}));
  },
);

Future<void> main() async {
  try {
    final server = await ServerSupervisor.start(
      factory: createWorkerApp,
      config: SupervisorConfig(
        host: '127.0.0.1',
        port: 8080,
        workers: 2,
        startupTimeout: const Duration(seconds: 30),
        shutdownTimeout: const Duration(seconds: 30),
      ),
      metrics: MetricsConfig(port: 9090),
    );
    stdout.writeln('Listening on ${server.port}');
    exit(await server.runUntilSignal());
  } catch (_) {
    stderr.writeln('Server failed to start or stop cleanly.');
    exit(1);
  }
}
```

`SupervisorConfig` accepts 1–64 workers and a literal bind IP. A configured port of `0` selects an ephemeral port for tests; all workers share the chosen port. The total startup deadline defaults to 30 seconds and is capped at 2 minutes. Workers are started sequentially, with shared binding through `HttpServer.bind(shared: true)`; this distributes connections across isolates, not every request on an existing keep-alive connection.

Every worker owns a separate application container, database pools, in-memory cache, rate-limit state that is not backed by SQL, WebSocket peers, and any other in-memory services. Use shared SQL/Redis for cross-worker state. Budget database pools as `workers × pool size`, including queue/CLI processes. Do not run migrations, schedulers, queue consumers, or one-time seeding from the HTTP factory.

`isReady` becomes true only after every configured worker is ready and the optional metrics listener has bound. A startup failure closes already-started workers. An unhandled worker failure stops the whole group and makes `done` resolve to `1`. There is no unlimited restart loop; use a process/service manager for restarts and deployment replacement.

## Shutdown and deadlines

`await app.shutdown(timeout: Duration(seconds: 30))` stops acceptance, closes idle connections, lets accepted HTTP handlers complete, closes WebSockets with the standard `goingAway` status (1001), waits for socket handlers, then shuts providers down in reverse boot order. Responses completed while draining disable keep-alive. `app.isReady` becomes false at the start of draining.

A timeout force-closes network connections and throws `TimeoutException`. It does not forcibly cancel arbitrary Dart Futures or dispose resources while their accepted handlers are still running. The ongoing drain may finish cleanup if those handlers later complete.

`await server.shutdown()` coordinates the same operation across workers. Worker drain/cleanup receives `shutdownTimeout` (30 seconds by default, maximum 5 minutes). The supervisor allows one additional second for worker exit notifications, kills surviving HTTP isolates, and reports an unsuccessful shutdown. `server.done` resolves to `0` only when all workers report clean shutdown and exit; otherwise it resolves to `1`. `runUntilSignal()` listens for SIGINT/SIGTERM and returns that result.

The production entrypoint deliberately calls `exit` after `runUntilSignal`. An HTTP worker can create subordinate resource isolates, such as a SQLite worker; Dart does not provide a recursive parent-child isolate kill operation. Process exit and an external service manager's hard-stop deadline are the final boundary after a failed drain. Set the process manager's stop timeout above the configured drain deadline. Do not claim that killing an isolate rolls back remote side effects or cancels already-issued database/network work.

## Prometheus and readiness

`MetricsConfig` binds a **separate loopback-only listener**, default `127.0.0.1:9090`. Public/wildcard addresses are rejected. The listener accepts `GET` and `HEAD`; it is independent of application routes and middleware.

| Path | Meaning |
| --- | --- |
| `/live` | Supervisor listener is alive. |
| `/ready` | HTTP 200 only while all workers are ready and answer a bounded mailbox probe; 503 during drain/failure or an unresponsive event loop. |
| `/metrics` | Prometheus text exposition aggregated across ready workers. |

If `bearerToken` is set, every endpoint requires `Authorization: Bearer …`. Tokens must be 32–4,096 printable non-space characters and are compared without content-dependent early exits. Read the token from a secret environment variable rather than source control. Loopback is host-local, not user-isolated; use authentication on shared machines. For remote scraping use a trusted authenticated TLS proxy or SSH tunnel. A container's loopback is inside its own network namespace; a host Prometheus process cannot directly scrape it through a published wildcard listener.

The metrics listener caps concurrent requests at four. Concurrent scrapes and readiness checks share a bounded worker snapshot request. `/live` checks listener lifecycle only; `/ready` additionally probes worker responsiveness without killing a slow worker. A stalled worker makes the scrape return 503 instead of fabricating zeros. Labels are fixed status classes; metrics never use user-supplied paths, IDs, email addresses, tenant IDs, or arbitrary headers.

| Metric | Type | Notes |
| --- | --- | --- |
| `laravel_dart_workers` | Gauge | Configured worker count. |
| `laravel_dart_workers_ready` | Gauge | Ready workers; zero while draining/failing. |
| `laravel_dart_http_requests_total` | Counter | Completed HTTP requests. |
| `laravel_dart_http_requests_active` | Gauge | Currently admitted HTTP handlers. |
| `laravel_dart_http_requests_peak` | Gauge | Sum of per-worker historical peaks, not simultaneous process peak. |
| `laravel_dart_http_overloaded_total` | Counter | Rejected admission/drain requests. |
| `laravel_dart_http_responses_total{status="2xx"}` | Counter | Fixed classes: aborted, 1xx, 2xx, 3xx, 4xx, 5xx. |
| `laravel_dart_http_request_duration_seconds` | Histogram | Cumulative buckets, sum, and count. |

Scraping does not add application request counts. Counters belong to the lifetime of the worker group; they are not stored across restarts. CPU and memory measurements belong to the process benchmark/deployment instrumentation, not these HTTP counters.

## Verification

```bash
dart test test/supervisor_test.dart test/broadcast_runtime_test.dart test/trusted_proxy_test.dart --concurrency=1
dart build cli --target tool/runtime_smoke.dart --output build/runtime-smoke
./build/runtime-smoke/bundle/bin/runtime_smoke
```

The tests cover two workers receiving traffic, aggregation and metrics authentication, validation of limits, readiness during drain, handler-before-provider ordering, idle keep-alive sockets, WebSocket close/cleanup, startup failure/timeout, fatal worker errors, and bounded shutdown of a stuck handler. The native smoke starts a two-worker server, scrapes aggregated metrics, sends SIGTERM during an accepted request, verifies the response and exit status, and confirms that a fatal worker crash exits nonzero.

The broadcast regression verifies that overlapping publication closes a busy peer using the private application code `4001`. Dart's WebSocket implementation reserves `1013`; silently swallowing that close error could otherwise leave a dropped peer's connection open.

## Benchmarking

```bash
dart run tool/benchmark.dart http://127.0.0.1:8080/up 10000 32
```

The original loopback harness uses 50 warm-up requests followed by a fixed count of requests. It reports throughput, errors, p50/p95/p99 latency, and the **load generator's RSS**, not the server's. See [benchmarks](benchmarks.md) for the comparative harness and its exact evidence. Shared CI runners and same-host load generation are smoke measurements; they do not establish sustained production capacity or language superiority.

## Primary runtime references

- [Dart shared HTTP binding](https://api.dart.dev/dart-io/HttpServer/bind.html)
- [Dart HTTP server close semantics](https://api.dart.dev/dart-io/HttpServer/close.html)
- [Dart isolate spawning and sendable state](https://api.dart.dev/dart-isolate/Isolate/spawn.html)
