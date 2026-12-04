# Architecture

References inspected: [Laravel Rust](https://github.com/laravel/rust-framework/blob/0.x/src/lib.rs), [Laravel Go](https://github.com/laravel/go-framework/blob/0.x/laravel.go), [Dox core](https://github.com/dartondox/dox/blob/main/packages/dox-core/lib/dox_core.dart).

- Separate independent framework and starter; no copied Dox source or mandatory Dox dependency.
- Start with dart:io; evaluate transport alternatives only with benchmarks. Dox uses dox_http_native; its measured speed is not guaranteed here.
- Explicit types and future build_runner generation instead of runtime mirrors for AOT.
- Request identity and tenant state must not live in global singletons.
- Freeze container and routes after configuration. Providers own asynchronous startup and reverse-order cleanup. Use a fresh application after shutdown.
- Split stable modules only when needed; no empty placeholder packages.
- Current router uses a sorted route list; benchmark indexed/trie lookup.
- Per-isolate pools, backpressure, bounded request draining and observability are future work.

Lifecycle: load config -> register providers and services -> freeze registrations -> boot providers -> serve or custom command -> stop server -> reverse-order shutdown. See [foundation](foundation.md).

Pre-alpha limitations: no authentication, sessions, CSRF, complete ORM, queue, cryptography, distributed rate limiting, full transport hardening, body deadlines or multi-isolate worker management. Loopback default. Not for public production traffic.

Database: see [Phase 2A database foundation](database.md). PostgreSQL is the only implemented dialect. No implicit request or tenant connection switching.
