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
| 5 CLI | Standalone global laravel launcher, local project dispatch | Implemented; CI pending |
| 5B | SMTP/identity delivery, SQL/mail notifications, S3, core Inertia v3 protocol, local authorized WebSocket broadcast, code generators | Implemented; CI pending |
| 6A | HTTP admission cap, absolute JSON body deadline, request IDs, bounded metrics and local benchmark harness | Implemented; CI pending |
| 5 follow-up | Presigned S3 downloads, multipart streaming, broader Inertia features and distributed WebSocket fan-out | Deferred; presigned URL integration returned 403 |
| 6B | Multi-isolate supervisor, graceful drain, comparative benchmarks, audit and deployment | Planned |

Acceptance: documented API, passing unit and integration tests, AOT builds, explicit security threat model, measured performance. Do not claim full parity prematurely.

Phase 2 foundation acceptance: all scoped milestones implemented and verified against PostgreSQL 18, SQLite and MySQL 8.4 over trusted TLS. This closes the planned database/ORM milestone, not complete Eloquent feature parity. Phase 3A and 3B are implemented and verified within the defined identity foundation scope.

Phase 3 acceptance: 50 passing framework tests across three SQL drivers, including password reset races, stamp-based invalidation, roles, HTTP session rotation, CSRF and shared rate limits. Email transport is an application-owned delivery adapter; production mail/outbox, MFA/passkeys, idle timeout, broader identity administration and independent security review remain outside this milestone.

Phase 4A acceptance: 54 passing framework tests and native bundle smoke checks including authenticated Redis 8 over trusted TLS, cross-client atomic add, expiration, namespace separation and bounded memory cache. Phase 4B is now implemented and verified within the defined queue/orchestration foundation.

Phase 4B acceptance: [72 passing tests](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300620167), SQL queues on PostgreSQL 18/SQLite/MySQL 8.4 and Redis 8 over TLS, lease expiry and fencing, concurrent reservation and scheduling, failed-job retry, checkpoint resumption, native queue smoke. Queue is at-least-once, with cooperative timeout and idempotent handlers; no exact-once, hard cancellation, arbitrary DAG, cron parser/catch-up, or cross-resource transaction outbox. Redis restart/power-loss durability has not been tested.

Phase 5A acceptance: [75 passing framework tests](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300795387), local private storage round trip, traversal/symlink rejection, concurrent atomic replacement and native smoke. Local POSIX semantics only; storage directories must be service-owned. Phase 5B remains open.
