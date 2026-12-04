# Phase 6 measured benchmarks

The comparative harness completed **40 cells with zero HTTP errors** on a Linux GitHub runner with 4 logical processors. The recorded source is the clean framework commit `291a36d95c4fecb562a2448ea42190340d3779bc`, workflow [47307797189](https://github.com/lavertia/laravel-dart-framework/actions/runs/47307797189), 2026-12-04. Each cell sends 1000 measured requests after 50 warmups; concurrency is 8 or 32 and each combination repeats twice.

These are medians of successful requests/second across the four cells for each variant/endpoint. They are smoke measurements of the exact reference servers, not production rankings.

| Reference | JSON requests/s | Fixed CPU requests/s |
|---|---:|---:|
| Dart framework AOT, 1 worker |8,677.1|1,138.5|
| Dart framework AOT, 2 workers |9,657.0|1,971.6|
| Go net/http, GOMAXPROCS=2 |10,874.7|2,298.0|
| Rust Axum/Tokio, 2 runtime threads |12,349.2|2,702.3|
| PHP development server, 2 fork workers plus master |4,682.3|497.5|

Versions: Dart 3.14.2, Go 1.27.4, Rust 1.100.1, PHP 8.5.4. `/json` returns identical decoded data. `/cpu` counts primes through 20,000 (2262). The second Dart worker increased throughput on this fixed CPU workload; it does not imply every application will scale the same way. Client and server compete for the same machine, and process/connection/middleware models differ.

**The PHP reference does not run Laravel, PHP-FPM or Octane.** No Laravel production-performance comparison is claimed. These results also exclude SQL, auth hashing, TLS, queues and realistic application traffic. They do not establish sustained capacity or security readiness.

The [raw report](benchmark-results/phase6-ci.json) preserves per-cell latencies, errors, server CPU, sampled aggregate RSS, load-generator RSS, versions, source digests and limitations. Resource sampling includes client startup and warmup as well as measured requests; the CPU percentage can exceed 100% across cores, and aggregate RSS can double count shared pages. Resource measurements are null on macOS.

See the [benchmark lab](../benchmarks/README.md) for exact reproduction/build commands and interpretation. New CI runs upload their own artifacts without rewriting this historical report.
