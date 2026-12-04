# Feature parity roadmap

| Phase | Scope | State |
| --- | --- | --- |
| 0 | HTTP, routing, middleware, validation, DI, tests | Initial implementation; CI verification required |
| 1 | Configuration, providers, lifecycle, CLI and test helpers | Planned |
| 2 | PostgreSQL, transactions, parameterized query builder, migrations, ORM relationships, pagination | Planned |
| 3 | Authentication, policies, sessions, CSRF, password hashing, rate limits | Planned |
| 4 | Redis, cache, jobs, events, scheduler, workflows | Planned |
| 5 | Storage, mail, notifications, Inertia, WebSockets, codegen | Planned |
| 6 | Multi-isolate runtime, observability, benchmarks, security audit | Planned |

Acceptance: documented API, passing unit and integration tests, AOT builds, explicit security threat model, measured performance. Do not claim full parity prematurely.
