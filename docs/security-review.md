# Phase 6 security and deployment review

Reviewed for 0.14.0-dev.1 on 2026-12-04. This is an implementation review and automated advisory check by the project contributors, **not an independent penetration test or security certification**. The framework remains experimental.

## Assets and trust boundaries

The protected assets are account passwords, hashed bearer/session credentials, email verification/reset proofs, tenant/application records, private objects, notification inboxes and service credentials. Internet requests cross the HTTP routing/middleware boundary; authenticated identities remain attached to one Request. Application code, registered queue handlers, migration code, environment files, database services, SMTP endpoints, S3 endpoints and service-owned storage directories are trusted administration inputs.

A reverse proxy owns public TLS, connection/header/read/idle timeouts, request size limits and transport-level abuse controls. The Dart JSON reader has an absolute body deadline and byte cap; these do not protect an unlimited number of idle TCP or incomplete-header connections. No HTTP handler can be forcibly cancelled by timing out a Future. External process/container limits remain necessary.

## Checks and resulting decisions

| Area | Evidence/control | Remaining boundary |
|---|---|---|
| HTTP admission | Per-worker active-request limit, absolute JSON body deadline, bounded metric labels, random server request IDs | Limits multiply by worker count; no universal handler deadline or transport flood defense |
| Isolation | Top-level AOT factory creates all providers/pools in each isolate; no captured connection or user context | Memory caches and WebSocket hubs are worker-local; use shared backends for shared semantics |
| Lifecycle | Startup cleanup, fatal-worker failure stops group, accepted-request drain before providers, finite deadline and native SIGTERM/crash tests | An in-flight Future may continue after timeout; executable exits after supervisor completion to kill remaining resource isolates |
| Authentication | Fixed bounded Argon2id 19MiB policy, 2 concurrent derivations per hasher; hashed tokens/proofs; live stamp/roles rechecked; SQL shared rate limits | No MFA/passkeys, automatic CSRF/session persistence for arbitrary Inertia forms, or independent cryptographic audit |
| Authorization/data | Parameterized queries, guarded assignment, explicit relationships/indexes, notification recipient scoping | Applications must apply their own tenant scopes/policies to every query; no implicit multi-tenancy |
| Cookies/CSRF | HttpOnly/SameSite cookies, Secure host cookie for HTTPS; unsafe session requests require configured Origin and CSRF | Trusted origin must be configured; forwarded addresses are used only through an explicit literal-IP proxy allowlist |
| Inertia | Safe script JSON, relative asset/redirect validation, bounded page output, request-scoped resolvers, prototype-key rejection; protocol and browser tests | Shared callbacks must not cache user data globally; SSR, uploads and application session error persistence need application implementation |
| Broadcast | Exact trusted Origin, auth check on join and publish, bounded clients/messages/lifetime and valid private 4001 slow-peer close | Worker-local; no distributed broker, replay, delivery guarantee or indefinite socket lifetime |
| Storage | Validated keys, bounded bytes/concurrency, service-owned roots, atomic local replace, no public filesystem paths, strict S3 TLS | Local symlink/TOCTOU boundary documented; presigned S3 URLs and multipart streaming remain deferred |
| Mail/queues | TLS/authenticated service connections; bounded mail fields/concurrency; explicit trusted job handlers; atomic lease fencing | Mail delivery/outbox is not exactly once; queue timeouts are cooperative; operators own durable Redis/noeviction configuration |
| Metrics | Separate loopback listener, optional 32–4096-character bearer token, constant-time token comparison,4 concurrent scrapes; no URL/user labels | Loopback users are trusted when no token; expose only through an authenticated tunnel/proxy |
| Dependencies | Committed Pub/npm/Cargo lockfiles, enforced Pub resolution, npm ci, OSV queries for all hosted Pub versions | Database updates lag vulnerabilities; source/Git/runtime/image dependencies need additional review; no ignored advisories added |
| Deployment | Non-root UID10001 container, read-only filesystem, no capabilities, bounded memory/PIDs, isolated writable volume, SIGTERM grace longer than app deadline | Image tags can change; promote a tested image digest. Migrate once before workers, never at every isolate startup |

## Concrete fixes during this phase

1. The previous CLI forced HTTP connections closed. It now waits for accepted requests and provider shutdown within a configured deadline; supervisor exits nonzero on failure.
2. Startup/spawn completion races are guarded so a worker which completes startup after shutdown is stopped.
3. WebSocket close codes 1012/1013 are rejected by dart:io. Shutdown now uses 1001 and busy broadcast peers use private code 4001. Regression tests exercise real WebSockets.
4. The Inertia adapter now evaluates props after selection, rejects unsafe prototype keys and oversized pages, and has explicit error/flash/history metadata instead of storing request state in the adapter.
5. Explicit trusted-proxy middleware now resolves bounded X-Forwarded-For chains from right to left only when the socket peer is allowlisted, preserving distinct SQL peer rate limits behind Caddy. Untrusted peers cannot spoof it; real HTTP and SQL rate-limit tests cover the boundary.
6. Reproducibility now includes committed npm/Pub lockfiles and fail-closed advisory scanning. CI formatting is an enforced gate.

## Advisory scan

Run from the framework root:

```bash
dart pub get --enforce-lockfile
dart run bin/dependency_audit.dart --output=build/security/pub-advisories.json
```

Or from an application depending on this framework:

```bash
dart run laravel_dart_framework:dependency_audit --output=build/security/pub-advisories.json
npm ci
npm audit --audit-level=high
```

The scanner sends only hosted package names and resolved versions to OSV. It reports local/Git/SDK packages as unscanned, fails on any returned advisory, and fails closed if the API is unavailable or pagination is incomplete. A no-known-advisories result is time-bound and is not proof of safety. Local scan on 2026-12-04 queried 78 hosted packages and found no published advisories; CI artifacts contain its current timestamp and findings. npm's threshold is high/critical; lower-severity findings still require review.

## Verification boundaries

Linux CI exercises PostgreSQL18 on isolated loopback without TLS, SQLite, MySQL8.4 with trusted TLS, Redis TLS, SMTP STARTTLS and S3-compatible TLS. PostgreSQL uses certificate/hostname verification by default in application configuration; custom DB_SSL_CA is currently a MySQL option. The macOS jobs cover Intel and Apple Silicon, unit/SQLite tests, native assets, runtime signals and the starter browser flow. Refer to workflow results for the precise revision and pass/fail state; a configured job is not itself evidence that it passed.

Windows behavior, Redis power-loss durability, multi-host WebSocket fanout, proxy deployment at scale and an independent security assessment remain outside Phase 6's scoped acceptance.
