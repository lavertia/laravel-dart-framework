# Laravel Dart Framework

Independent, unofficial Laravel-inspired backend framework in Dart, maintained under Lavertia. Not affiliated with Laravel or Dart on Dox.

Version 0.4.0-dev.1 — experimental, not production ready.

Includes HTTP server, routing, route groups, middleware, bounded JSON input, validation, typed DI, configuration, service providers, CLI and integration test helpers. Phase 2A adds PostgreSQL, parameterized query building, transactions, migrations, and a typed data mapper. See [database docs](docs/database.md). Requires Dart 3.9 or newer.

See the [starter](https://github.com/lavertia/laravel-dart), [foundation](docs/foundation.md), [architecture](docs/architecture.md), and [roadmap](docs/roadmap.md).

    dart pub get
    dart analyze
    dart test
    dart run example/server.dart route:list
    dart run example/server.dart serve
    dart compile exe example/server.dart -o server

No benchmark results or production readiness claims yet.

Phase 2B ORM foundation: [typed models, scoped repositories and eager relations](docs/orm.md).
