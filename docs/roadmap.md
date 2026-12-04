# Feature parity roadmap

| Phase | Scope | State |
| --- | --- | --- |
| 0 | HTTP, routing, middleware, validation, DI, tests | CI passed (initial Phase 0 commit) |
| 1 | Configuration, providers, lifecycle, CLI and test helpers | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47288882910) on 0.2.0-dev.1 |
| 2A | PostgreSQL pool, named connections, transactions, query builder, schema, migration batches, pagination, typed mapper | Implemented; [PostgreSQL 18 CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47289723068) on 0.3.0-dev.1 |
| 2B | Typed model definitions, scoped repositories, mass assignment guards, timestamps, soft deletes, four batched relations, foreign keys | Implemented; [PostgreSQL 18 CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47291125971) on 0.4.0-dev.1 |
| 2C.1 | SQL dialect boundary, SQLite worker connection, migrations, native asset builds | Implemented; [PostgreSQL 18 and SQLite CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47292454056) on 0.5.0-dev.1 |
| 2C.2 | MySQL driver and nontransactional DDL migration strategy | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47295113442) on 0.7.0-dev.1 |
| 2C.3 | Transactional model observers, generators, casts, two-level eager loading, joins, aggregates and whereHas | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47295113442) on 0.7.0-dev.1 |
| 3A | Argon2id, persistent hashed bearer tokens, request-local principals and authorization policies | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47295113442) on 0.7.0-dev.1 |
| 3B | SQL identity provider, role permissions, registration/login, password change/reset, email verification, session cookies, CSRF, shared SQL rate limits | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47297076143) on 0.8.0-dev.1 |
| 4A | Cache contract, memory LRU, Redis TLS client, atomic add, JSON cache repository and lifecycle | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47297352911) on 0.9.0-dev.1 |
| 4B | SQL/Redis queues, workers, retries, lease recovery, failed jobs, local/queued events, UTC interval scheduler and checkpointed sequential workflows | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300620167) on 0.10.0-dev.1 |
| 5A | Private local storage, named disks, bounded bytes and atomic file replacement | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300795387) on 0.11.0-dev.1 |
| 5 CLI | Standalone global laravel launcher, local project dispatch | Implemented; [installed CLI verified](https://github.com/lavertia/laravel-dart/actions/runs/47304701574) |
| 5B | SMTP/identity delivery, SQL/mail notifications, private S3 object CRUD, core Inertia v3 protocol, local authorized WebSocket broadcast, code generators | Implemented within scoped foundation; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47304890754) |
| 6A | HTTP admission cap, absolute JSON body deadline, request IDs, bounded metrics and local benchmark harness | Implemented; [CI passed](https://github.com/lavertia/laravel-dart-framework/actions/runs/47304890754) on 0.13.0-dev.1 |
| 5 follow-up | Presigned S3 downloads, multipart streaming, Inertia SSR/advanced application features and distributed WebSocket fan-out | Deferred; presigned URL integration returned 403 |
| 6B | Multi-isolate supervisor, graceful drain, Prometheus, comparative benchmarks, contributor security review and deployment | Implemented in 0.14.0-dev.1; release CI verification in progress |

Acceptance: documented API, passing unit and integration tests, AOT builds, explicit security threat model, measured performance. Do not claim full parity prematurely.

Phase 2 foundation acceptance: all scoped milestones implemented and verified against PostgreSQL 18 and SQLite, plus MySQL 8.4 over trusted TLS. This closes the planned database/ORM milestone, not complete Eloquent feature parity. Phase 3A and 3B are implemented and verified within the defined identity foundation scope.

Phase 3 acceptance: 50 passing framework tests across three SQL drivers, including password reset races, stamp-based invalidation, roles, HTTP session rotation, CSRF and shared rate limits. Email transport is an application-owned delivery adapter; production mail/outbox, MFA/passkeys, idle timeout, broader identity administration and independent security review remain outside this milestone.

Phase 4A acceptance: 54 passing framework tests and native bundle smoke checks including authenticated Redis 8 over trusted TLS, cross-client atomic add, expiration, namespace separation and bounded memory cache. Phase 4B is now implemented and verified within the defined queue/orchestration foundation.

Phase 4B acceptance: [72 passing tests](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300620167), SQL queues on PostgreSQL 18/SQLite/MySQL 8.4 and Redis 8 over TLS, lease expiry and fencing, concurrent reservation and scheduling, failed-job retry, checkpoint resumption, native queue smoke. Queue is at-least-once, with cooperative timeout and idempotent handlers; no exact-once, hard cancellation, arbitrary DAG, cron parser/catch-up, or cross-resource transaction outbox. Redis restart/power-loss durability has not been tested.

Phase 5A acceptance: [75 passing framework tests](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300795387), local private storage round trip, traversal/symlink rejection, concurrent atomic replacement and native smoke. Local POSIX semantics only; storage directories must be service-owned. Phase 5B foundation is now verified; see the follow-up row for unsupported capabilities.

Phase 5B and 6A acceptance: [87 framework tests, native bundles, TLS SMTP/S3 object CRUD and benchmark smoke](https://github.com/lavertia/laravel-dart-framework/actions/runs/47304890754); [15 starter tests, global CLI installed from Git, migrations/generators, React asset build and native Inertia HTTP/asset smoke](https://github.com/lavertia/laravel-dart/actions/runs/47304701574). Presigned S3 download URLs explicitly remain deferred after an HTTP 403 integration failure. No full Inertia parity, distributed WebSocket fan-out, production mail outbox, multipart streaming, or independent security audit. The sample benchmark exercised 500 loopback GET /up requests at concurrency 8 after 50 warm-up requests, on a Linux GitHub runner with 4 logical processors, Dart 3.14.2, native server and Dart load generator: 3083.45 requests/s, p50 2.503 ms, p95 4.186 ms, p99 6.534 ms, 0 errors. Smoke only; not an independent or comparative performance result. Phase 6B implementation is now present; current verification is recorded below.

## Phase 6 acceptance scope

The implementation includes configurable AOT worker isolates with shared listening, fail-fast lifecycle, bounded graceful HTTP/WebSocket/provider drain, process-level signal handling, loopback Prometheus metrics and readiness/liveness, server CPU/RSS benchmark sampling, comparable-output Go/Rust/PHP reference workloads, an explicit contributor security review, dependency advisory checking, locked resolution, and non-root deployment templates in the starter. Runtime tests include startup failure, fatal worker exit, hanging drain, keepalive and WebSockets. The Inertia milestone includes real React browser tests in the starter.

Release CI is being verified on Linux plus macOS Intel/Apple Silicon. This scoped acceptance is not full Laravel parity, a production certification, an independent security audit or a performance-superiority claim. See [runtime](runtime.md), [Inertia](inertia.md), [security review](security-review.md) and [benchmark methodology](../benchmarks/README.md).
