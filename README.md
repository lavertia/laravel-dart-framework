# Laravel Dart Framework

## Optional Flutter clients and Phase 6

Version 0.15.0-dev.1 adds optional Dart contracts, a typed API client, Flutter authentication/storage integration, a bilingual catalog example, and CLI scaffolding/code generation. The backend and Inertia continue to run with the standalone Dart SDK. Read the [Laravel Dart documentation](https://github.com/lavertia/laravel-dart-docs) for installation, macOS commands, API guides, deployment and reusable development prompts. This is an independent experimental project.

The [Phase 7 verification table](docs/roadmap.md#phase-7--optional-flutter-integration) records the optional-client checks and exact framework/starter revisions. The historical Phase 6 runtime revision is [`8da2ace`](https://github.com/lavertia/laravel-dart-framework/commit/8da2ace0627b9039afd3e55ec2138cd6d645c785): [Linux CI](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264804) passed 120 tests, native integration checks and a 78-package hosted Pub advisory check; [Phase 6 CI](https://github.com/lavertia/laravel-dart-framework/actions/runs/47308264798) passed native macOS Intel/Apple silicon checks and the comparative benchmark harness. See the [Phase 6 acceptance scope](docs/roadmap.md#phase-6--scoped-delivery-complete) for evidence and limits.

Independent, unofficial Laravel-inspired backend framework in Dart, maintained under Lavertia. Not affiliated with Laravel or Dart on Dox.

Version 0.15.0-dev.1 — experimental, not production ready.

## Optional client packages

| Package | Purpose | Flutter SDK required |
| --- | --- | --- |
| [laravel_contracts](packages/laravel_contracts) | Immutable DTOs matching the starter API | No |
| [laravel_client](packages/laravel_client) | Typed HTTP API, origin-bound bearer sessions, native notification streams | No |
| [laravel_flutter](packages/laravel_flutter) | Auth Cubit, lifecycle handling and native secure token storage | Yes |
| [laravel_codegen](packages/laravel_codegen) | Bounded explicit JSON contract to DTO/client generation | No |
| [laravel_dart_cli](packages/laravel_cli) | New projects, opt-in Flutter installation and client generation | Only for Flutter scaffolding |

Each package owns its own pubspec and tests. None is a dependency of the framework. The [catalog application](examples/flutter_catalog) uses Flutter 3.50.0, Material 3 and English/Arabic translations. Native secure storage uses the operating system key store; browsers keep credentials in memory. Code generation supports the documented contract schema, not arbitrary OpenAPI.

The optional CORS policy allows exact configured origins, bearer authorization headers and bounded preflight requests. It never enables cookie credentials. Native WebSocket origin omission requires an explicit route setting and still authenticates before joining and every publication; supplied browser origins must match. The starter exposes this only with `API_BEARER_BROADCAST=true`. WebSocket hubs remain worker-local.

Includes HTTP server, routing, route groups, middleware, bounded JSON input, validation, typed DI, configuration, service providers, CLI and integration test helpers. Phase 2A adds PostgreSQL, parameterized query building, transactions, migrations, and a typed data mapper. See [database docs](docs/database.md). Requires Dart 3.13 or newer (the standalone launcher requires only Dart 3.10).

See the [starter](https://github.com/lavertia/laravel-dart), [foundation](docs/foundation.md), [architecture](docs/architecture.md), and [roadmap](docs/roadmap.md).

    dart pub get
    dart analyze
    dart test
    dart run example/server.dart route:list
    dart run example/server.dart serve
    dart build cli --target=bin/server.dart --output=build/server
    ./build/server/bundle/bin/server about

The [measured benchmark report](docs/benchmarks.md) records comparable-output Dart, Go, Rust and PHP development-server workloads, with raw measurements and explicit limits. It is not a Laravel/PHP-FPM comparison or a production capacity claim.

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

Phase 6B: [supervised workers, graceful drain and Prometheus](docs/runtime.md), [benchmark lab](benchmarks/README.md), and [contributor security review](docs/security-review.md).
