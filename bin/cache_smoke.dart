import 'dart:io';

import 'package:laravel_dart_framework/cache.dart';
import 'package:laravel_dart_framework/laravel.dart';

Future<void> main() async {
  final store = Platform.environment['RUN_REDIS_TESTS'] == '1'
      ? RedisCacheStore(
          RedisClient(
            RedisConfig.fromEnvironment(Environment.load(path: null)),
          ),
        )
      : MemoryCacheStore();
  try {
    final cache = CacheRepository(store);
    await cache.put('native_smoke', {'ok': true}, const Duration(seconds: 15));
    final result = await cache.get('native_smoke');
    if (result is! Map || result['ok'] != true)
      throw StateError('Native cache smoke failed.');
    await cache.forget('native_smoke');
    print('Native cache smoke passed.');
  } finally {
    await store.close();
  }
}
