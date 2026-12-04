# Changelog

## 0.15.0-dev.1 — optional Flutter support

- Add independently resolved `laravel_contracts`, `laravel_client`, `laravel_flutter` and `laravel_codegen` packages. The framework dependency graph stays free of Flutter and all optional client packages.
- Add typed catalog/identity/notification APIs, bounded native Dio and browser Fetch transports, redirect rejection, origin-bound token storage, authentication revision fencing and explicit development loopback options. There is no automatic write retry or refresh-token protocol.
- Add native receive-only notification streams with a no-redirect authenticated handshake, bounded frames/backlog, idle expiry and disposal. The browser uses the HTTP notification inbox.
- Add opt-in exact-origin `CorsPolicy` and an explicitly authorized native-origin exemption for `BroadcastHub.join`; the default browser-origin requirement remains enabled.
- Add Flutter auth/session Cubits, native OS secure storage, memory-only web credentials and an English/Arabic catalog example with paginated CRUD and real-backend integration checks.
- Extend CLI 0.2.0 with `new`, `install:flutter`, `generate:client` and dry runs. Scaffolding stages a new client directory, embeds versioned source, refuses existing targets and leaves backend files untouched. Bounded explicit JSON contracts generate immutable DTOs and typed client methods.
- Add separate optional-package, browser and Flutter/macOS CI jobs plus a backend dependency-boundary check. Phase 6 infrastructure and Inertia regression gates continue independently.
- Complete the scoped optional-client milestone at framework [`ac4a33e`](https://github.com/lavertia/laravel-dart-framework/commit/ac4a33ea9dfa8a656021d03ab585dfa25cc79a7a) and starter [`62811b4`](https://github.com/lavertia/laravel-dart/commit/62811b47c5ba595a626059bd773e216355e2b4c5): [all optional package/web/macOS gates passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47326084155), and the [real Flutter debug API/browser flow passed](https://github.com/lavertia/laravel-dart/actions/runs/47326163680). Pin the CLI's new-project template to that verified starter. See the roadmap for Linux, Inertia, native, container and advisory evidence.

Native OS key-store provisioning, physical Android/iOS devices, offline synchronization, push messaging, full OpenAPI generation and a distributed WebSocket broker are outside this release. Verification evidence is recorded in the Phase 7 section of [the roadmap](docs/roadmap.md).

## 0.14.0-dev.1 — Phase 6 and Inertia

- Add AOT worker supervisor, fail-fast worker lifecycle, bounded graceful drain, loopback Prometheus/readiness/liveness endpoints and native signal regressions.
- Extend Inertia v3 with request-scoped lazy/shared/optional/always/deferred/once props, merge/reset metadata, error bags, flash, history flags and safe asset handling.
- Add explicit trusted-proxy IP resolution with spoofing/SQL rate-limit regressions, and probe worker responsiveness for readiness.
- Correct unsupported WebSocket shutdown/busy codes and add real socket regressions.
- Add reproducible Dart/Go/Rust/PHP microbenchmarks with server CPU/RSS sampling, lockfile enforcement, Pub advisory scans, macOS Intel/Apple Silicon CI and deployment review.
- Format the Dart source and enforce formatting in CI.
- Complete the scoped Phase 6 milestone at verified code revision [`8da2ace0627b9039afd3e55ec2138cd6d645c785`](https://github.com/lavertia/laravel-dart-framework/commit/8da2ace0627b9039afd3e55ec2138cd6d645c785). [Linux CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264804/job/144956718229): **120 framework tests**, formatting/analysis, standalone CLI checks, native bundles, PostgreSQL/SQLite/MySQL integration, and TLS Redis/SMTP/S3 checks. PostgreSQL uses isolated loopback without TLS in this job; MySQL uses trusted TLS.
- Verify [macOS 15 Intel and Apple Silicon plus the comparative benchmark workflow](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264798). Both macOS jobs passed applicable tests and native SQLite/runtime signal checks; Linux services are tested separately.
- Record a successful hosted Pub advisory scan in [Linux CI](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264804): **78 resolved hosted dependencies**, no known advisories returned on 2026-12-04. Local/Git/SDK and operating-system/image dependencies are outside this scan.

Phase 6 completion is limited to the [documented acceptance scope](docs/roadmap.md#phase-6--scoped-delivery-complete). This development release remains experimental: no full Laravel/Inertia parity, official affiliation, independent security certification, arbitrary Future cancellation, distributed WebSocket broker, S3 presigned download support, or production-performance superiority is claimed. The PHP benchmark reference is its development server, not Laravel/PHP-FPM/Octane. Inertia SSR/uploads and application-owned session error/flash persistence remain outside the adapter scope.

## 0.13.0-dev.1

- Phase 6A: bounded HTTP admission, absolute JSON read deadline, generated request IDs, sanitized optional request events, per-isolate metrics and loopback benchmark harness. [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47304890754): 87 tests and native bundle/500-request loopback benchmark smoke, zero request errors.
- Dart >=3.13 for explicit WebSocket frame-size limits; standalone CLI stays >=3.10.

## 0.12.0-dev.1

- Add opt-in SMTP mail and identity delivery, database and mail notification channels, S3 path-style private object CRUD with AWS SigV4, core Inertia v3 page response protocol, bounded local authorized WebSocket broadcast, and controller/middleware/job/listener/provider generators. Presigned browser downloads deferred after HTTP 403 in integration. [Combined Phase 5B and 6A CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47304890754) for the supported scope.

## Unreleased CLI

- Add dependency-free laravel_dart_cli package, executable laravel and nearest project marker resolution. Forward exact arguments to the project's Artisan entrypoint without a shell. [Git installation and local project commands verified](https://github.com/lavertia/laravel-dart/actions/runs/47304701574).

## 0.11.0-dev.1

- Start Phase 5A with a named StorageDisk contract, private local files, bounded object keys/bytes, traversal and symlink rejection, atomic POSIX replacement and provider binding.
- [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300795387): 75 framework tests including private storage, traversal/symlink rejection, atomic concurrent replacement and native storage smoke. No public URL, cloud disk, streaming upload, mail or notification transport yet.

## 0.10.0-dev.1

- Add SQL and Redis job queues, atomic reservation and lease fencing, delayed jobs, retries/backoff, failed inspection/retry/prune, registered AOT-safe handlers and worker CLI.
- Add local and queued events, deterministic UTC interval scheduling and sequential workflow checkpoints. Delivery is at least once; cooperative timeouts, idempotent effects and terminal retention are explicit. [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300620167): 72 framework tests across four queue backends and native queue smoke.

## 0.9.0-dev.1

- Phase 4A: CacheStore contract, bounded isolate-local memory LRU, Redis client with TLS verification/authentication and bounded serialized commands, Redis namespaced TTL cache, atomic add, JSON cache repository and service provider.
- [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47297352911): 54 framework tests, real Redis 8 over trusted TLS, namespace isolation, expiration, cross-client atomic add and native cache smoke. Durable queues/events/scheduler/workflows remain planned.

## 0.8.0-dev.1

- Add SQL identity provider, role permissions, registration/login, password change/reset and single-use email verification proofs, security-stamp revocation, separate session cookies, Origin/CSRF checks and atomic shared SQL rate limits.
- Optional trusted delivery adapter; no public issuance of recovery credentials or role assignment. [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47297076143): 50 framework tests, three database engines, reset race and security-stamp invalidation, cookie rotation, CSRF, role enforcement and atomic rate limiting.

## 0.7.0-dev.1

- Phase 3A: Argon2id password hashing in bounded isolates; persistent SHA-256-digested opaque tokens with expiration/revocation, subject validation, request-local bearer guard and typed policies.
- Add portable auth token migration, HTTP authorization tests and native authentication smoke.
- [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47295113442): 42 tests, three database engines, static analysis, native SQLite and native Argon2id/token smoke. Password login, account management, distributed rate limiting, sessions and CSRF remain planned.

## 0.6.0-dev.2

- Add correlated whereHas, whereBetween, aggregates and explicit read-only joins.
- Add storage casts, transactional model observers and nested batched relations.
- Add no-overwrite Artisan generators for model and migration templates.
- Phase 2C.3 verified on PostgreSQL, SQLite and MySQL in [combined CI](https://github.com/lavertia/laravel-dart-framework/actions/runs/47295113442).

## 0.6.0-dev.1

- Add MySQL 8.4 driver, prepared parameter binding, pooling, MySQL SQL grammar, and same-transaction insert/read by unique key. Switched from mysql_client_plus to pinned mysql_dart 4.0.1 after integration tests exposed binary-collation text decoding defects.
- Introduce dirty migration markers and connection-scoped migration lock for nontransactional DDL; reject DDL in normal MySQL transactions.
- MySQL integration and regression CI passed in [combined verification](https://github.com/lavertia/laravel-dart-framework/actions/runs/47295113442) using trusted TLS and mysql_dart 4.0.1; corrected dialect-specific schema index/drop quoting.

## 0.5.0-dev.1

- Add SQLite 3.9.2 driver in a dedicated isolate, serialized transactions, file persistence, WAL and foreign-key enforcement.
- Introduce session dialects, portable numbered parameters, schema and migration ledger handling.
- Raise Dart minimum to 3.10 and use native asset-aware dart build cli bundles.
- [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47292454056): PostgreSQL and SQLite regression tests, independent SQLite worker locking, transactions, persistence, and native SQLite bundle execution.
- MySQL and remaining advanced ORM features are not implemented in this milestone.

## 0.4.0-dev.1

- Typed model definitions and explicit-session repositories; mass assignment rejection, equality scopes, timestamps and soft delete/restore/force-delete.
- Bound whereIn queries and batched HasOne, HasMany, BelongsTo and BelongsToMany eager loading.
- Foreign keys and composite unique constraints for PostgreSQL schema builder.
- [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47291125971): static analysis, PostgreSQL 18 integration, all four relations, query counts, batching, scope isolation, soft deletion, transaction rollback and native compilation. Existing ModelQuery API retained. Fixed a SQL placeholder patch error and added same-session eager loading protection before verification.
- MySQL/SQLite, model events, nested eager loading and generators deferred.

## 0.3.0-dev.1

- Phase 2A: PostgreSQL driver/pool, named database manager, explicit transactions, immutable parameterized queries, basic schema, transactional migrations, pagination and typed data mapper.
- Raise minimum Dart SDK to 3.9 to support postgres 3.7.0.
- Unit and PostgreSQL 18 integration tests passed, including concurrent migration serialization, DDL rollback, typed CRUD, transaction rollback, provider shutdown and native compilation. [CI evidence](https://github.com/lavertia/laravel-dart-framework/actions/runs/47289723068).
- MySQL, SQLite and complete ORM remain planned.

## 0.2.0-dev.1

- Immutable environment and application configuration with explicit .env loading.
- Typed container instances and registration sealing.
- Service providers, single startup, reverse shutdown and failed-boot rollback.
- Console commands help, about, route:list, serve and custom command registration.
- Loopback HTTP TestClient and foundation regression tests.
- [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47288882910) for the Phase 1 code commit: static analysis, tests, native compilation and CLI smoke checks.

## 0.1.0-dev.1

Initial HTTP kernel, route groups, validation, typed service container, integration tests, CI and parity roadmap. Static analysis, tests and native compilation passed on the initial commit.
