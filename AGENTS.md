# Contributor instructions

Preserve Dart AOT compatibility; no dart:mirrors. Run dart pub get, dart format ., dart analyze, dart test and native asset-aware dart build cli checks before declaring a change verified. Add regression tests. Do not put request or tenant identity in global state. Use parameterized SQL. Update docs/roadmap.md and CHANGELOG.md. Do not claim official affiliation, production readiness or measured performance without evidence.

Identity integration: test against all three supported SQL engines with shared test databases serialized (`dart test --concurrency=1`). Preserve hashed credentials, explicit trusted origin and server-defined role assignments; never expose recovery proofs. Redis integration must use trusted TLS and authentication, not disable certificate checks. Do not cache authorization decisions. Keep main on verified code when feasible.
