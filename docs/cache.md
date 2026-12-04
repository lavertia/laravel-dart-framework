# Phase 4A: Cache and Redis

Import package:laravel_dart_framework/cache.dart. Use CacheServiceProvider(store) to register CacheStore and CacheRepository and close the store at application shutdown. MemoryCacheStore provides bounded isolate-local LRU, TTL and atomic per-isolate add. maxBytes measures UTF-8 payload plus key bytes, not total heap. Expired entries are removed lazily; bounded LRU also evicts older entries. RedisCacheStore uses a RedisClient with namespaced keys, real SET PX and SET NX PX, and no database flush API.

    final store = RedisCacheStore(RedisClient(RedisConfig.fromEnvironment(env)));
    final cache = CacheRepository(store);
    final value = await cache.remember('catalog:page:1', Duration(minutes: 5), loadPublicCatalog);

RedisConfig defaults to verified TLS; plaintext only explicitly on loopback. Set REDIS_HOST, REDIS_PORT, REDIS_TLS, REDIS_USERNAME, REDIS_PASSWORD, REDIS_SSL_CA and REDIS_NAMESPACE. Use a dedicated Redis ACL limited to required commands and application prefix. Server must be trusted, isolated and configured with memory/eviction policy. No automatic retries on failed/ambiguous writes. One serialized connection, bounded pending queue, connect/operation timeouts; subsequent commands may reconnect. This is not a connection pool, cluster client, pub/sub or durable queue. Command execute is trusted application code; never pass user-supplied command lists.

Keys limited to safe ASCII, values to 256 KiB UTF-8, TTL 1 ms–30 days. Redis add uses atomic SET NX PX, not a distributed lock. CacheRepository accepts JSON-encodable nonnull values. read decodes explicitly; remember coalesces concurrent loaders only in one repository/isolate. No guarantee of cache/database consistency; concurrent invalidation/remember can repopulate old data. Do not store credentials, authorization decisions or sensitive data without an explicit separate threat model. Backend failures are surfaced rather than silently treated as misses. No full cache tags, distributed locks, Redis rate limiter, durable jobs/events/scheduler/workflows yet. Integration CI uses Redis 8 with password and trusted short-lived TLS certificate; no benchmark or production certification.

## Verification

[Phase 4A CI](https://github.com/lavertia/laravel-dart-framework/actions/runs/47297352911): 54 passing framework tests, authenticated Redis 8 over trusted TLS, atomic cross-client add, TTL expiry, namespace isolation, Unicode JSON, wrong-password rejection, bounded memory LRU and native Redis cache smoke.

## Phase 4B extension

Dedicated SQL/Redis queues, workers and orchestration are implemented; see [queue](queue.md). Keep durable Redis queue configuration separate from evictable cache data. Cache is not the queue itself.
