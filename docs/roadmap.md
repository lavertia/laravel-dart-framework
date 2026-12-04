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
| 6B | Multi-isolate supervisor, graceful drain, Prometheus, trusted proxies, comparative benchmarks, contributor security review and deployment | Scoped delivery complete in 0.14.0-dev.1; [Linux verification](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264804) and [macOS/benchmark verification](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264798) passed |
| 7 | Optional Dart contracts/client, Flutter integration/catalog, client generation and CLI installation | Scoped delivery complete in 0.15.0-dev.1; [optional-package and Mac verification](https://github.com/lavertia/laravel-dart-framework/actions/runs/47326084155) and [real Flutter/API browser flow](https://github.com/lavertia/laravel-dart/actions/runs/47326163680) passed |

Acceptance: documented API, passing unit and integration tests, AOT builds, explicit security threat model, measured performance. Do not claim full parity prematurely.

Phase 2 foundation acceptance: all scoped milestones implemented and verified against PostgreSQL 18 and SQLite, plus MySQL 8.4 over trusted TLS. This closes the planned database/ORM milestone, not complete Eloquent feature parity. Phase 3A and 3B are implemented and verified within the defined identity foundation scope.

Phase 3 acceptance: 50 passing framework tests across three SQL drivers, including password reset races, stamp-based invalidation, roles, HTTP session rotation, CSRF and shared rate limits. Email transport is an application-owned delivery adapter; production mail/outbox, MFA/passkeys, idle timeout, broader identity administration and independent security review remain outside this milestone.

Phase 4A acceptance: 54 passing framework tests and native bundle smoke checks including authenticated Redis 8 over trusted TLS, cross-client atomic add, expiration, namespace separation and bounded memory cache. Phase 4B is now implemented and verified within the defined queue/orchestration foundation.

Phase 4B acceptance: [72 passing tests](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300620167), SQL queues on PostgreSQL 18/SQLite/MySQL 8.4 and Redis 8 over TLS, lease expiry and fencing, concurrent reservation and scheduling, failed-job retry, checkpoint resumption, native queue smoke. Queue is at-least-once, with cooperative timeout and idempotent handlers; no exact-once, hard cancellation, arbitrary DAG, cron parser/catch-up, or cross-resource transaction outbox. Redis restart/power-loss durability has not been tested.

Phase 5A acceptance: [75 passing framework tests](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300795387), local private storage round trip, traversal/symlink rejection, concurrent atomic replacement and native smoke. Local POSIX semantics only; storage directories must be service-owned. Phase 5B foundation is now verified; see the follow-up row for unsupported capabilities.

Phase 5B and 6A acceptance: [87 framework tests, native bundles, TLS SMTP/S3 object CRUD and benchmark smoke](https://github.com/lavertia/laravel-dart-framework/actions/runs/47304890754); [15 starter tests, global CLI installed from Git, migrations/generators, React asset build and native Inertia HTTP/asset smoke](https://github.com/lavertia/laravel-dart/actions/runs/47304701574). Presigned S3 download URLs explicitly remain deferred after an HTTP 403 integration failure. No full Inertia parity, distributed WebSocket fan-out, production mail outbox, multipart streaming, or independent security audit. The sample benchmark exercised 500 loopback GET /up requests at concurrency 8 after 50 warm-up requests, on a Linux GitHub runner with 4 logical processors, Dart 3.14.2, native server and Dart load generator: 3083.45 requests/s, p50 2.503 ms, p95 4.186 ms, p99 6.534 ms, 0 errors. Smoke only; not an independent or comparative performance result. Phase 6B is now complete within the acceptance scope and evidence below.

## Phase 6 — scoped delivery complete

Phase 6A and 6B are complete for the defined **0.14.0-dev.1** milestone. The verified framework code revision is [`8da2ace0627b9039afd3e55ec2138cd6d645c785`](https://github.com/lavertia/laravel-dart-framework/commit/8da2ace0627b9039afd3e55ec2138cd6d645c785), checked on 2026-12-04. Documentation updates after that revision do not change which code these results verify.

### Delivered scope

The runtime provides configurable AOT worker isolates with shared listening, cleanup after partial startup and spawn rejection, fail-fast worker lifecycle, bounded graceful HTTP/WebSocket/provider draining, and process-level signal handling. A separate loopback listener supplies Prometheus metrics, liveness, and readiness that probes worker responsiveness. Explicit trusted-proxy middleware resolves bounded forwarding chains only from allowlisted socket peers so identity rate limits retain distinct client addresses.

The milestone also includes reproducible comparable-output Dart/Go/Rust/PHP reference workloads, server CPU and sampled RSS measurements, an explicit contributor security review and threat model, fail-closed hosted Pub advisory checking, locked dependency resolution, enforced formatting, and non-root deployment templates in the starter. The expanded Inertia adapter has request-local asynchronous props and protocol regression tests; its React example and browser/container checks are maintained in the starter repository.

### Verification evidence

| Evidence | Verified result at the code revision above |
| --- | --- |
| [Linux CI run 47308264804, job 144956718229](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264804/job/144956718229) | **120 framework tests passed**, with formatting, analysis, standalone CLI argument forwarding, native bundles, and runtime signal/crash smoke checks. Integration services include PostgreSQL 18, SQLite, MySQL 8.4 with trusted TLS, Redis TLS, SMTP STARTTLS, and S3-compatible TLS. PostgreSQL in this isolated CI job uses loopback without TLS. |
| [Pub advisory scan in the Linux run](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264804) | **78 resolved hosted Pub dependencies checked; no known advisories returned** at scan time. The run's dependency-audit artifact preserves the dated result. Local/Git/SDK packages and operating-system/container dependencies are outside that scan. |
| [Phase 6 portability and benchmarks run 47308264798](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264798) | **macOS 15 Intel and Apple Silicon jobs passed**: dependency resolution, analysis, applicable tests, native SQLite assets, and native runtime/signal smoke. Service-backed Linux integration coverage is not attributed to the macOS jobs. |
| [Comparative benchmark job in run 47308264798](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264798) | The Dart/Go/Rust/PHP harness completed successfully with its recorded comparison/resource artifact. [Measured benchmark documentation](benchmarks.md) separately identifies the exact source revision of its retained historical table. |

### Boundaries of completion

This completes the planned engineering milestone, not full Laravel or Inertia parity, official Laravel affiliation, production certification, or an independent security audit. The framework remains experimental.

- Admission limits and connection pools multiply by worker count. A reverse proxy still owns transport/header limits; timing out a Dart Future does not forcibly cancel it or reverse an external side effect. A process manager supplies the final hard-stop boundary after a failed drain.
- In-memory cache, events, and WebSocket peers remain worker-local. Shared state requires a shared backend; distributed WebSocket fan-out, replay, and delivery guarantees are not implemented.
- Inertia SSR, multipart uploads, persisted application session errors/flash, rescued deferred props, live/scroll metadata, and Precognition remain outside this adapter milestone. Authenticated forms require the application's identity/CSRF guards and session storage.
- S3 presigned downloads and multipart streaming remain deferred; private S3 object CRUD is the verified storage scope. Mail outbox/exactly-once delivery, Redis power-loss durability, and broader identity features retain their earlier boundaries.
- The comparative workloads are same-host microbenchmarks. The PHP reference uses its development server, not Laravel, PHP-FPM, or Octane. The measurements establish neither sustained production capacity nor language/framework superiority.
- Windows, multi-host deployment behavior, and an independent penetration test remain outside the verified platform/review scope. Known-advisory scans are time-bound and do not prove a dependency is safe.

See [runtime](runtime.md), [Inertia](inertia.md), [security review](security-review.md), and [benchmark methodology](../benchmarks/README.md) for the APIs, operating requirements, and remaining limits.

## Phase 7 — optional Flutter integration

Flutter is an independently installed client. The backend's resolved package graph cannot include Flutter, client, contracts or generator packages; CI checks this using only the standalone Dart SDK. Every optional package has its own analysis and test gate. Inertia remains an independent web option and can coexist with a Flutter app using the same guarded API.

Delivered source includes immutable starter DTOs, a bounded typed HTTP client, origin-bound bearer sessions, native OS token storage, Flutter authentication lifecycle handling, an English/Arabic paginated catalog, deterministic contract-based generation and no-overwrite CLI scaffolding. CORS is off by default and accepts only explicit origins when configured. Native notification streaming is separately enabled in the starter and remains receive-only, authenticated and worker-local. Browser clients use the HTTP inbox.

### Verification evidence

The reviewed client/runtime revision is [`ac4a33ea9dfa8a656021d03ab585dfa25cc79a7a`](https://github.com/lavertia/laravel-dart-framework/commit/ac4a33ea9dfa8a656021d03ab585dfa25cc79a7a), paired with starter [`62811b47c5ba595a626059bd773e216355e2b4c5`](https://github.com/lavertia/laravel-dart/commit/62811b47c5ba595a626059bd773e216355e2b4c5). Results below belong to that exact pair, checked on 2026-12-04. The subsequent release changes only the CLI's immutable starter reference and documentation; it keeps this verified runtime, client and catalog source.

| Gate | Observed result |
| --- | --- |
| [Framework Linux CI](https://github.com/lavertia/laravel-dart-framework/actions/runs/47326084050/job/145017473341) | **129 tests passed**, formatting/analysis, backend dependency isolation, PostgreSQL/SQLite/MySQL integration, trusted-TLS MySQL/Redis/SMTP/S3 checks, native runtime and service smokes. PostgreSQL uses isolated loopback without TLS in this CI fixture. **78 hosted Pub dependencies checked**, with no known advisories returned at scan time. |
| [Framework Phase 6 portability and benchmarks](https://github.com/lavertia/laravel-dart-framework/actions/runs/47326084047) | Both macOS architectures and the comparative benchmark job passed. The retained performance table remains separately tied to its historical measured revision. |
| [Independent Dart packages](https://github.com/lavertia/laravel-dart-framework/actions/runs/47326084155) | Contracts **7**, client **47**, generator **5**, CLI **12** tests passed. The client also passed **5 real Chromium Fetch cases**, a native auth/catalog/WebSocket/logout smoke and an advisory scan of **51 hosted dependencies** with no known advisories returned. |
| [Optional Flutter web](https://github.com/lavertia/laravel-dart-framework/actions/runs/47326084155/job/145017474203) | Flutter bridge **11 passed, 1 web-only skip** on VM; browser storage assertion passed; catalog **14 tests passed**; fresh translation generation, analysis, release web compilation and dependency advisory gate passed. Latin/Arabic fonts and web engine resources are served locally. |
| [Flutter and CLI on Apple Silicon](https://github.com/lavertia/laravel-dart-framework/actions/runs/47326084155/job/145017474544) | Catalog **14 tests passed**, native Debug app compiled, bridge **11 passed, 1 web-only skip**, CLI **12 tests passed**, and native launcher smoke passed with no toolchain on PATH. |
| [Flutter and CLI on Intel Mac](https://github.com/lavertia/laravel-dart-framework/actions/runs/47326084155/job/145017474674) | Catalog **14 tests passed**, native Debug app compiled, bridge **11 passed, 1 web-only skip**, CLI **12 tests passed**, and native launcher smoke passed with no toolchain on PATH. |
| [Starter Linux and Inertia](https://github.com/lavertia/laravel-dart/actions/runs/47326162540/job/145017743127) | **28 tests passed** with all three SQL drivers; native two-worker HTTP/Inertia/assets/metrics/SIGTERM smoke passed; **5 Inertia browser tests passed**; TLS Redis/service, identity, queue and private-storage checks passed. npm audit returned zero vulnerabilities for the resolved frontend tree at scan time. |
| [Real Flutter debug browser flow](https://github.com/lavertia/laravel-dart/actions/runs/47326163680/job/145017746574) | **Passed** against the isolated real SQLite-backed API: memory-only browser storage, invalid and valid login, pagination, create/rename/delete, validation and SKU conflicts, logout, member read-only controls and an actual forbidden API write. |
| [Starter macOS and container](https://github.com/lavertia/laravel-dart/actions/runs/47326162684) | Both macOS architectures passed **26 tests with 2 external-SQL-service skips**, native SQLite/runtime checks and **5 Inertia browser tests**. The container gate passed with UID 10001, a read-only root filesystem, dropped capabilities, two ready workers, private storage and graceful exit. |

The CLI release additionally passed a real fresh-project check: its compiled launcher fetched the pinned starter, installed the optional Flutter app, kept **67 backend files byte-identical**, and left the backend analyzer and dependency graph independent of Flutter. Locked client resolution retained **110 packages**; embedded source, font bytes and original licenses matched the canonical template. Ordinary `laravel about` still ran through standalone Dart with Flutter absent from PATH. These checks exercise the scaffold; they do not establish native signing or device storage behavior.

The [Phase 7 security addendum](security-review.md#phase-7-addendum--optional-clients) records the reviewed trust boundaries, concrete corrections and remaining risks. A compiled macOS app does not prove signed Keychain execution or physical-device compatibility.

This phase does not introduce mandatory Flutter dependencies, mirrored backend models, automatic token refresh, background/offline synchronization, push notification delivery, distributed WebSocket fan-out, arbitrary OpenAPI support, or publication to pub.dev. Android/iOS platform generation is provided; signed device and store-release validation remain application-owned.
