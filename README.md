# Laravel Dart Framework

## Phase 6 and documentation

Version 0.14.0-dev.1 adds supervised AOT HTTP workers, graceful drain, private Prometheus metrics and expanded Inertia v3 support. Read the [Laravel Dart documentation](https://github.com/lavertia/laravel-dart-docs) for installation, macOS commands, API guides, deployment and reusable development prompts. This is an independent experimental project.


Independent, unofficial Laravel-inspired backend framework in Dart, maintained under Lavertia. Not affiliated with Laravel or Dart on Dox.

Version 0.14.0-dev.1 — experimental, not production ready.

Includes HTTP server, routing, route groups, middleware, bounded JSON input, validation, typed DI, configuration, service providers, CLI and integration test helpers. Phase 2A adds PostgreSQL, parameterized query building, transactions, migrations, and a typed data mapper. See [database docs](docs/database.md). Requires Dart 3.13 or newer (the standalone launcher requires only Dart 3.10).

See the [starter](https://github.com/lavertia/laravel-dart), [foundation](docs/foundation.md), [architecture](docs/architecture.md), and [roadmap](docs/roadmap.md).

    dart pub get
    dart analyze
    dart test
    dart run example/server.dart route:list
    dart run example/server.dart serve
    dart build cli --target=bin/server.dart --output=build/server
    ./build/server/bundle/bin/server about

A first CI benchmark smoke is documented in [runtime](docs/runtime.md); no comparative performance or production readiness claims.

Phase 2B ORM foundation: [typed models, scoped repositories and eager relations](docs/orm.md).

Phase 2C.1: [SQLite driver and dialect-aware SQL](docs/sqlite.md). Native builds include SQLite assets; keep the whole bundle.

Phase 2C.2: [MySQL driver and nontransactional migration strategy](docs/mysql.md).

Phase 2C.3: [advanced ORM and generators](docs/advanced-orm.md).

Phase 3A: [authentication and authorization foundation](docs/auth.md).

Phase 3B: [identity, sessions and rate limiting](docs/identity.md).

Phase 4A: [cache and Redis](docs/cache.md).

Phase 4B: [queues, events, scheduler and workflows](docs/queue.md).

Phase 5A: [private local storage](docs/storage.md).

## Standalone CLI

See [laravel_dart_cli](packages/laravel_cli/README.md) for Dart 3.10+ global installation and short `laravel migrate` / `laravel serve` commands.

Phase 5B: [mail, notifications, S3, Inertia and broadcasting](docs/full-stack.md).

Phase 6A: [runtime and performance measurement](docs/runtime.md).
