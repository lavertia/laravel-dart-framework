# Advanced ORM and generators

The portable query layer includes whereBetween, aggregate SUM/AVG/MIN/MAX, correlated whereHas and explicit two-table inner/left JoinQuery. Aggregates return driver-native values; no implicit float conversion of financial decimals. Joins are read-only, have explicit projected aliases and a bounded limit. Join predicates are WHERE predicates (a right-side predicate may filter unmatched left rows). Joins and raw query APIs are trusted and do not automatically inherit model scopes. ORM whereHas reapplies related model scope and soft-delete predicates, requires same session, and supports nested correlated predicates. whereHas is read-only; do not use it directly for mutation. Use trusted column names and relation mappings.

Casts provides explicit integer, boolean, string, nullable, exact decimal string and UTC date/time casts. SQLite timestamps are text, PostgreSQL timestamps typically DateTime, MySQL DATETIME uses an application UTC convention. SQLite stores booleans as integers. Casts does not impose constraints on untrusted input or promise perfect conversion of driver-specific values.

Model observers receive operation, table, optional supplied ID, and changed column names (not values). They run synchronously in the transaction before and after SQL, not after commit. Root repository operations with observers start a transaction automatically. In explicit transactions, propagate observer failures so the entire transaction rolls back. before may run for a missing target; after runs only after success. Use for transactional audit writes; do not send email or other external side effects in observers. Do not recursively write the same observed model.

withNestedMany loads two levels of related data in batched queries through one session. The first relation must return a collection; nested relation may return to-one or to-many values. Use explicit model scopes and paginate parent sets. No arbitrary graph hydration, lazy loading, polymorphic relations, or identity map.

GeneratorCommands exposes make:model ClassName table_name and make:migration ClassName. Register commands in an application Console. Files are created exclusively under the project root; migration stubs must be implemented and registered manually. No overwrites or automatic execution. Generated source can be formatted with dart format.

The Phase 2 foundation is deliberately bounded rather than a full Eloquent clone. Additional query forms, composite primary keys, optimistic concurrency, schema diffing and more complex relationship mutations are future work.
