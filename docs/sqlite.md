# SQLite and SQL dialects (Phase 2C.1)

SQLite driver uses sqlite3 3.9.2 in a dedicated Dart isolate. Minimum Dart SDK is now 3.10. Build hooks require dart build cli rather than dart compile exe; distribute the complete bundle including lib/ native assets. PostgreSQL remains supported and is covered by the existing tests.

    final db = SqliteConnection(SqliteConfig(path: 'database.sqlite'));
    try {
      await Schema(db).create('items', (t) { t.id(); t.text('name'); });
      final row = await QueryBuilder(db, 'items').insert({'name': 'Desk'});
    } finally {
      await db.close();
    }

SQLite supports :memory: (one worker, nonpersistent) and file paths (WAL mode). One serialized connection per SqliteConnection; root queries wait behind transactions. BEGIN IMMEDIATE obtains a write reservation; busy timeout defaults to 5 seconds. Foreign keys are enabled on open. Use the explicit transaction session and await all operations. No nested transactions or savepoints; raw SQL is trusted and must not issue transaction-control or change safety PRAGMAs. Do not execute unawaited operations or hold transactions across external network calls. This is a single-worker implementation, not a concurrent read pool.

The grammar emits PostgreSQL numbered dollar placeholders or SQLite numbered question-mark placeholders. QueryBuilder, Schema and Migrator infer dialect from the session. Existing custom sessions default to PostgreSQL; wrappers around SQLite must implement DialectAwareSession and forward dialect. QueryBuilder values are bound, not interpolated. MySQL is not implemented: its lack of INSERT RETURNING and nontransactional DDL require a different insert and migration contract.

SQLite binding converts bool to 0/1, DateTime to UTC ISO-8601 text, and accepts null, int, double, String and Uint8List. Hydration intentionally returns raw SQLite storage classes: booleans are integers and timestamps text. Decoders must explicitly cast these; no universal automatic cast. SQLite schema supports the common subset, not PostgreSQL-specific types/DDL. Foreign keys, composite unique constraints, soft deletes, timestamps, relations and pagination use the portable query layer. The ledger stores migration timestamps as text and is serialized by SQLite write transactions instead of PostgreSQL advisory locks.

Do not use SQLite for heavy concurrent write workloads without measurement. Worker failure retires the connection; there is no automatic replay. No benchmark or production readiness claim.
