# Architecture

References inspected: [Laravel Rust](https://github.com/laravel/rust-framework/blob/0.x/src/lib.rs), [Laravel Go](https://github.com/laravel/go-framework/blob/0.x/laravel.go), [Dox core](https://github.com/dartondox/dox/blob/main/packages/dox-core/lib/dox_core.dart).

- Keep the framework and application starter separate.
- Independent Dart implementation; no copied Dox source or mandatory Dox dependency.
- Start with dart:io, evaluate transport alternatives only with benchmarks. Dox uses dox_http_native, so its measured speed is not guaranteed here.
- Explicit types and future build_runner generation rather than dart:mirrors for AOT.
- Keep request identity and tenant state out of global singletons.
- Split stable modules only when needed; no empty placeholder packages.
- Current router uses a sorted route list; benchmark indexed/trie lookup.
- Per-isolate pools, backpressure, graceful shutdown and observability are future work.

Lifecycle: configure -> register services -> register and seal routes -> serve -> route resolution -> middleware -> handler -> response.

Pre-alpha limitations: no authentication, sessions, CSRF, database, queue, cryptography, distributed rate limiting, full transport hardening, body deadlines or multi-isolate worker management. Loopback default. Not for public production traffic.
