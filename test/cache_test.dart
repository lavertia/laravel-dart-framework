import 'dart:async';
import 'dart:io';

import 'package:laravel_dart_framework/cache.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:test/test.dart';

void main() {
  test('bounded memory LRU, TTL and exact atomic add', () async {
    var now = DateTime.utc(2026, 12, 4);
    final store = MemoryCacheStore(
      maxEntries: 2,
      maxBytes: 64,
      clock: () => now,
    );
    addTearDown(store.close);
    const ttl = Duration(seconds: 2);
    await store.put('a', 'first', ttl);
    await store.put('b', 'second', ttl);
    expect(await store.get('a'), 'first');
    await store.put('c', 'third', ttl);
    expect(await store.get('b'), isNull);
    expect(await store.get('a'), 'first');
    expect(await store.add('a', 'replacement', ttl), isFalse);
    now = now.add(ttl);
    expect(await store.get('a'), isNull);
    final results = await Future.wait(
      List.generate(8, (_) => store.add('a', 'new', ttl)),
    );
    expect(results.where((x) => x).length, 1);
    expect(await store.forget('a'), isTrue);
    expect(await store.forget('a'), isFalse);
    await expectLater(store.put('bad key', 'x', ttl), throwsArgumentError);
    await expectLater(store.put('big', 'x' * 65, ttl), throwsArgumentError);
    await expectLater(store.put('x', 'x', Duration.zero), throwsArgumentError);
  });

  test(
    'cache repository coalesces loaders and provider closes store',
    () async {
      final store = MemoryCacheStore();
      final app = Application.configure(
        routes: (_) {},
        providers: [CacheServiceProvider(store)],
      );
      await app.boot();
      final cache = app.container.make<CacheRepository>();
      var calls = 0;
      final ready = Completer<void>();
      Future<Object> load() async {
        calls++;
        await ready.future;
        return {'total': 42};
      }

      final requests = List.generate(
        10,
        (_) => cache.remember('total', const Duration(minutes: 1), load),
      );
      await Future<void>.delayed(Duration.zero);
      ready.complete();
      final results = await Future.wait(requests);
      expect(results.every((r) => (r as Map)['total'] == 42), isTrue);
      expect(calls, 1);
      expect(await cache.read('total', (v) => (v as Map)['total'] as int), 42);
      expect(await cache.add('total', 43, const Duration(minutes: 1)), isFalse);
      await app.shutdown();
      await expectLater(cache.get('total'), throwsStateError);
    },
  );

  test('Redis config refuses insecure remote and invalid namespaces', () {
    expect(
      () => RedisConfig(host: 'remote.example', tls: false),
      throwsFormatException,
    );
    expect(
      () => RedisConfig(host: '127.0.0.1', namespace: 'bad space'),
      throwsArgumentError,
    );
  });

  test(
    'real Redis TLS cache, namespace separation, expiry, atomic cross-client add',
    () async {
      final e = Platform.environment;
      RedisClient connect() => RedisClient(
        RedisConfig(
          host: e['REDIS_HOST']!,
          port: int.parse(e['REDIS_PORT']!),
          tls: true,
          password: e['REDIS_PASSWORD']!,
          caFile: e['REDIS_SSL_CA']!,
          namespace: 'framework_ci',
        ),
      );
      final a = RedisCacheStore(connect(), namespace: 'cache_test_a');
      final b = RedisCacheStore(connect(), namespace: 'cache_test_a');
      final other = RedisCacheStore(connect(), namespace: 'cache_test_b');
      addTearDown(() async {
        await a.close();
        await b.close();
        await other.close();
      });
      await a.forget('race');
      await other.forget('race');
      const ttl = Duration(seconds: 20);
      final result = await Future.wait(
        List.generate(
          16,
          (i) => (i.isEven ? a : b).add('race', 'winner-' + i.toString(), ttl),
        ),
      );
      expect(result.where((x) => x).length, 1);
      expect(await a.get('race'), startsWith('winner-'));
      expect(await b.get('race'), await a.get('race'));
      expect(await other.get('race'), isNull);
      final cache = CacheRepository(a);
      await cache.put('unicode', {'name': 'مرحبا 🌱'}, ttl);
      expect(await cache.get('unicode'), {'name': 'مرحبا 🌱'});
      await a.put('short', 'value', const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(await b.get('short'), isNull);
      expect(await b.forget('race'), isTrue);
      expect(await a.get('race'), isNull);
      await a.forget('unicode');
      final wrong = RedisClient(
        RedisConfig(
          host: e['REDIS_HOST']!,
          port: int.parse(e['REDIS_PORT']!),
          password: 'incorrect-test-password',
          caFile: e['REDIS_SSL_CA']!,
          tls: true,
        ),
      );
      try {
        await expectLater(
          wrong.execute(['PING']),
          throwsA(isA<CacheUnavailable>()),
        );
      } finally {
        await wrong.close();
      }
    },
    skip: Platform.environment['RUN_REDIS_TESTS'] == '1'
        ? false
        : 'Requires Redis TLS integration.',
  );
}
