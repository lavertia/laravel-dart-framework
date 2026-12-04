# Contributor instructions

Preserve Dart AOT compatibility; no dart:mirrors. Run dart pub get, dart format ., dart analyze, dart test and native asset-aware dart build cli checks before declaring a change verified. Add regression tests. Do not put request or tenant identity in global state. Use parameterized SQL. Update docs/roadmap.md and CHANGELOG.md. Do not claim official affiliation, production readiness or measured performance without evidence.

Identity integration: test against all three supported SQL engines with shared test databases serialized (`dart test --concurrency=1`). Preserve hashed credentials, explicit trusted origin and server-defined role assignments; never expose recovery proofs. Redis integration must use trusted TLS and authentication, not disable certificate checks. Do not cache authorization decisions. Keep main on verified code when feasible.

Queue changes must preserve atomic lease ownership, bounded JSON payloads, terminal deduplication and explicit at-least-once/idempotent semantics. Test PostgreSQL/MySQL/SQLite and Redis over trusted TLS. Never claim hard cancellation of a Dart Future. Private storage must use validated keys, service-owned roots, no public filesystem paths and bounded reads/writes; disclose platform and symlink-race limits.
