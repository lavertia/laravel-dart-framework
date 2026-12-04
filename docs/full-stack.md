# Phase 5B foundation

Mail: MailTransport, SmtpTransport using mailer 7.2.0 and strict certificate validation. STARTTLS default or implicit TLS. Explicit unauthenticated plaintext loopback development only. Bounded concurrent send, transport timeout, no automatic retry after ambiguous SMTP outcome. IdentityMailer sends the one-time proof by email, with a fixed HTTPS application URL and manual proof entry. Never log raw proofs or persist them in queue payloads. SMTP acceptance is not delivery guarantee, and durable outbox/MFA remain out of scope. MemoryMailTransport is a bounded test double.

Notifications: CreateNotifications (0008), DatabaseChannel with recipient-scoped inbox/read, stable ID deduplication, MailChannel, NotificationService ordered dispatch. Caller derives recipient from authenticated identity; no automatic tenant authorization, no exactly-once SMTP, no cross-channel transaction or push/SMS adapter.

S3Disk: path-style S3 GET/PUT/HEAD/DELETE with signed bodies using AWS Amplify aws_signature_v4 (no hand-rolled signing), preexisting private bucket, trusted configured endpoint, TLS required except explicit loopback dev, no redirects, bounded bytes. 403 is an error, not a missing object. Delete uses HEAD followed by idempotent DELETE, not atomic. No multipart streaming, bucket management, SDK credential-refresh daemon, encryption policy, cloud provider certification or direct HTTP uploads. Use least-privilege IAM and separate private bucket/prefix; credentials are environment/deployment secrets. Do not log AWS errors.

Inertia: core v3 HTTP adapter: initial HTML script data-page JSON escaped for raw-text context, page JSON, Vary X-Inertia, version mismatch 409 with relative location, partial top-level props and local 303 redirect. Assets and frontend app are application-owned. Only basic protocol subset, not full adapter parity: no SSR, deferred/merge props, history encryption, session flash/validation redirects or frontend build pipeline. Authorize before rendering, never put secrets in props.

WebSocket: BroadcastHub uses native Dart upgrade, explicit trusted browser origin, app-supplied authorization before join and rechecked per publication. Bounded clients, 16 KiB inbound frame and outgoing message limits, lifetime, ping, no compression, receive-only client protocol, slow client eviction. Local isolate only; no Redis fan-out or Pusher/Reverb protocol, no replay, no client subscription or message processing. Reverse proxy must enforce inbound limits and connection quotas; not a complete realtime security audit. App should capture credential/subject in callback, not raw request. Use provider shutdown.

Generators: make:controller, make:middleware, make:job, make:listener, make:provider, plus existing model/migration. Static source templates, no reflection, never overwrite; register generated types explicitly. Scope is a foundation, not full Laravel parity.
 
Framework minimum Dart 3.13 to use the explicit native WebSocket frame-size bound; CLI remains compatible with 3.10.

S3 CI uses a historical MinIO image only in an isolated ephemeral runner, pinned to the original multi-platform manifest digest because the original registry refused anonymous pulls. It is not a production deployment recommendation. S3_SSL_CA optionally supplies a private CA; commands enforce per-disk concurrency and a 30-second operation deadline. No automatic retry after ambiguous writes.

Presigned browser downloads are explicitly deferred: signed object CRUD works against the TLS S3-compatible test server, but the query-authenticated URL integration returned HTTP 403. No temporaryUrl API is exposed until this is fixed and tested. Use authorized server-side object reads instead.
