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
| 3B | SQL identity provider, role permissions, registration/login, password change/reset, email verification, session cookies, CSRF, shared SQL rate limits | Implemented; CI pending |
| 4A | Cache contract, memory LRU, Redis TLS client, atomic add, JSON cache repository and lifecycle | Implemented; CI pending |
| 4B | Durable jobs, queue workers, events, scheduler and workflows | Planned |
| 5 | Storage, mail, notifications, Inertia, WebSockets, codegen | Planned |
| 6 | Multi-isolate runtime, observability, benchmarks, security audit | Planned |

Acceptance: documented API, passing unit and integration tests, AOT builds, explicit security threat model, measured performance. Do not claim full parity prematurely.

Phase 2 foundation acceptance: all scoped milestones implemented and verified against PostgreSQL 18, SQLite and MySQL 8.4 over trusted TLS. This closes the planned database/ORM milestone, not complete Eloquent feature parity. Phase 3A started and verified; Phase 3B remains open.
