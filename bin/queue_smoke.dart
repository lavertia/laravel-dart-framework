import 'dart:io';

import 'package:laravel_dart_framework/cache.dart';
import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/queue.dart';

Future<void> main() async {
  final db = SqliteConnection(SqliteConfig(path: ':memory:'));
  await const CreateQueueJobs().up(db);
  final stores = <QueueStore>[
    SqlQueueStore(() => db),
    if (Platform.environment['RUN_REDIS_TESTS'] == '1')
      RedisQueueStore(
        RedisClient(RedisConfig.fromEnvironment(Environment.load(path: null))),
        queue: 'native_smoke',
      ),
  ];
  try {
    for (final store in stores) {
      final job = Job('native-report', {'value': 42});
      await store.dispatch(job);
      final worker = QueueWorker(store, {
        'native-report': (ctx) async {
          if (ctx.data['value'] != 42) throw StateError('Invalid payload.');
          await ctx.checkpoint({'done': true});
        },
      });
      if (await worker.runOnce() != WorkerResult.completed ||
          (await store.inspect(job.id))?.data['done'] != true)
        throw StateError('Native queue smoke failed.');
      await store.prune(DateTime.now());
    }
    print('Native queue smoke passed.');
  } finally {
    for (final store in stores) {
      await store.close();
    }
    await db.close();
  }
}
