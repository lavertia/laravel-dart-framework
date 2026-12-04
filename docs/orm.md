# Phase 2B: typed ORM

The ORM is an AOT-friendly explicit data mapper and repository layer, inspired by Eloquent. It is not a dynamic Active Record clone. Existing ModelQuery remains supported.

    final users = Model<User>(
      table: 'users',
      decode: User.fromRow,
      fillable: ['name', 'email'],
      softDeletes: true,
      timestamps: true,
    );
    final repo = users.using(db.connection());
    final user = await repo.create({'name': 'Example', 'email': 'user@example.test'});
    final page = await repo.query().orderBy('id').paginate();
    await repo.delete(user.id);
    await repo.restore(user.id);

Models require a real unique primary key, normally the database primary key. Explicitly declare writable fields. Unknown, primary-key, timestamp, soft-delete and scope attributes are rejected rather than silently dropped. Decoders own casting. Timestamps are UTC application-clock values; create requires matching schema columns. Soft deletes require nullable deleted_at TIMESTAMPTZ. Force delete is allowed only after soft deletion. No optimistic concurrency or automatic transaction wrapping across multiple operations.

Equality scopes can be bound to a Model instance (for example scope: {'company_id': authorizedCompanyId}). They constrain reads, updates, deletes and insert values; never derive the scope from an unverified request. Raw QueryBuilder, rows() and raw SQL are trusted lower-level interfaces and bypass mass-assignment safeguards. The scope feature is not automatic tenancy, authorization or database RLS.

Use the same DatabaseSession (including transaction session) for parent and child queries. withRelation rejects a different session before issuing SQL; callers using loadRelation with previously loaded parents must enforce this themselves. Example:

    final postsForUser = HasMany<User, Post>(
      posts, parentKey: (user) => user.id, foreignKey: 'user_id',
    );
    final result = await users.query(tx).orderBy('id').withRelation(tx, postsForUser);

HasOne and BelongsTo return nullable related records and reject ambiguous to-one keys. HasMany and BelongsToMany return lists, including empty lists. Relations honor related model scopes and soft-delete visibility. BelongsToMany accepts a trusted equality pivotScope. Configure foreign keys and indexes; use unique constraints on to-one and pivot keys. There is no implicit tenant constraint across different model definitions. Eager loads use bound IN predicates in batches of 500 distinct keys; within one batch has-one/many and belongs-to use one additional query, and many-to-many up to two additional queries (more for larger result sets). No lazy hidden I/O, nested eager loading, pivot writes or relationship mutation helpers yet. Large parent or related result sets still require explicit application-level pagination. Parent and relation reads are separate SQL statements; snapshot consistency requires an appropriate transaction isolation policy.

Use Blueprint.foreignId and Blueprint.unique for constraints and Schema.index for composite indexes. PostgreSQL and SQLite are supported for the portable ORM subset; see [SQLite storage casts and dialects](sqlite.md). No code generation, model events or MySQL yet. No measured performance claims.

## Phase 2C.2–2C.3 extension

MySQL 8.4 joins PostgreSQL and SQLite in the tested portable subset. See [advanced ORM and generators](advanced-orm.md) for scoped whereHas, casts, transactional observers and two-level eager loading. Earlier limitations are historical.
