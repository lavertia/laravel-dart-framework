# Phase 2A: PostgreSQL foundation

The driver boundary is DatabaseSession / DatabaseConnection. Only PostgreSQL is implemented; the builder and schema grammar use PostgreSQL syntax. MySQL and SQLite need separate dialects and verified drivers. Driver: postgres 3.7.0 (BSD-3-Clause), requiring Dart >=3.9.

Create a PostgresConfig explicitly, then a DatabaseManager with named lazy connection factories. Add DatabaseServiceProvider to the application. One manager and pool per isolate. Call application.shutdown() to close them after boot.

DB_SSL_MODE defaults to verify-full; disable is accepted only with loopback host. Configure DB_HOST, DB_PORT, DB_DATABASE, DB_USERNAME, DB_PASSWORD and DB_POOL_SIZE. Never commit credentials. No implicit global transaction scope: pass tx to every QueryBuilder in a transaction callback. Using the same root connection or nesting transactions inside its callback is rejected. Await all operations; do not retain the session or start unawaited work.

QueryBuilder is immutable. Supports projections, AND predicates, comparisons, nulls, ordering, limit/offset, first/count, insert returning row, filtered updates/deletes, and pagination with explicit ordering. Identifiers are restricted and quoted; values bound with positional parameters. Do not pass external data as identifier names; use an allowlist for user-selected fields and sort keys. Raw SQL is only trusted code. Pagination count and rows are separate reads, not snapshot-consistent unless the caller establishes an appropriate transaction isolation level. No joins or eager loading yet.

Schema helpers cover basic columns and indexes. Migrator runs the full batch transactionally with a PostgreSQL transaction-scoped advisory lock, records applied names and batch, checks history against ordered migrations, and rolls back the most recent batch in reverse. Register migrations explicitly. Do not edit applied migrations or use nontransactional DDL (e.g. CREATE INDEX CONCURRENTLY). The initial ledger does not store content checksums; one ledger per database/schema, not a tenancy migration solution. status may create the ledger.

ModelQuery maps rows to explicitly typed objects. The typed ModelDefinition/ModelRepository layer adds relations, batched eager loading, soft deletes, casts, scopes, observers and generators; see [ORM](orm.md). It does not implement Laravel Eloquent Active Record parity.

Verification: unit tests plus PostgreSQL service integration, including SQL binding, rollback and migrations. No production-readiness claim or benchmark results.

## Phase 2B extension

The original ModelQuery is retained. New typed models, explicit repositories and batched relations are described in [ORM](orm.md). The legacy limitations above describe Phase 2A.

## Phase 2C.1 extension

SQLite is now a second supported dialect; see [SQLite and native builds](sqlite.md). Previous PostgreSQL-only statements describe the earlier milestones.

## Phase 2 completion

MySQL 8.4 is supported in addition to PostgreSQL and SQLite. See [MySQL](mysql.md) for nontransactional DDL and TLS, and [advanced ORM](advanced-orm.md) for the portable advanced subset. The earlier PostgreSQL-only sections describe historical milestones.
