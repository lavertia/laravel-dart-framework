import 'dart:async';
import 'dart:io';

import 'package:laravel_dart_framework/cache.dart';
import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/queue.dart';
import 'package:test/test.dart';

DatabaseConnection sqlConnection(String driver) {
  final e = Platform.environment;
  if (driver == 'sqlite')
    return SqliteConnection(SqliteConfig(path: ':memory:'));
  if (driver == 'postgres') {
    final config = PostgresConfig.fromEnvironment(Environment.load(path: null));
    if (!config.database.endsWith('_test'))
      throw StateError('Dedicated test database required.');
    return PostgresConnection(config);
  }
  final database = e['MYSQL_DATABASE']!;
  if (!database.endsWith('_test'))
    throw StateError('Dedicated test database required.');
  return MysqlConnection(
    MysqlConfig(
      host: e['MYSQL_HOST']!,
      database: database,
      username: e['MYSQL_USERNAME']!,
      password: e['MYSQL_PASSWORD']!,
      port: int.parse(e['MYSQL_PORT']!),
      tls: true,
      caFile: e['MYSQL_SSL_CA']!,
    ),
  );
}

void main() {
  for (final driver in ['sqlite', 'postgres', 'mysql', 'redis']) {
    final enabled =
        driver == 'sqlite' ||
        Platform.environment[driver == 'redis'
                ? 'RUN_REDIS_TESTS'
                : driver == 'postgres'
                ? 'RUN_POSTGRES_TESTS'
                : 'RUN_MYSQL_TESTS'] ==
            '1';
    group(driver + ' queue', () {
      late QueueStore a, b, other;
      DatabaseConnection? db;
      late DateTime now;
      setUp(() async {
        now = DateTime.utc(2026, 12, 4);
        DateTime clock() => now;
        final name = 'test_' + jobRandomId();
        if (driver == 'redis') {
          RedisClient connect() => RedisClient(
            RedisConfig.fromEnvironment(Environment.load(path: null)),
          );
          a = RedisQueueStore(connect(), queue: name, clock: clock);
          b = RedisQueueStore(connect(), queue: name, clock: clock);
          other = RedisQueueStore(
            connect(),
            queue: name + '_other',
            clock: clock,
          );
        } else {
          db = sqlConnection(driver);
          await db!.execute('DROP TABLE IF EXISTS queue_jobs');
          await const CreateQueueJobs().up(db!);
          a = SqlQueueStore(() => db!, queue: name, clock: clock);
          b = SqlQueueStore(() => db!, queue: name, clock: clock);
          other = SqlQueueStore(
            () => db!,
            queue: name + '_other',
            clock: clock,
          );
        }
      });
      tearDown(() async {
        await a.close();
        await b.close();
        await other.close();
        if (db != null) {
          try {
            await db!.execute('DROP TABLE IF EXISTS queue_jobs');
          } finally {
            await db!.close();
            db = null;
          }
        }
      });

      test('duplicate dispatch, delay, concurrent claim, expiry, fencing and retry', () async {
        final job = Job(
          'report',
          {'text': 'مرحبا 🌱'},
          id: 'stable',
          maxAttempts: 2,
        );
        final results = await Future.wait(
          List.generate(
            8,
            (i) => (i.isEven ? a : b).dispatch(
              job,
              delay: const Duration(seconds: 2),
            ),
          ),
        );
        expect(results.where((v) => v).length, 1);
        expect(await other.inspect(job.id), isNull);
        expect(await a.reserve(const Duration(seconds: 5)), isNull);
        now = now.add(const Duration(seconds: 2));
        final claimed = await Future.wait([
          a.reserve(const Duration(seconds: 5)),
          b.reserve(const Duration(seconds: 5)),
        ]);
        expect(claimed.whereType<JobLease>().length, 1);
        final first = claimed.whereType<JobLease>().single;
        expect(first.record.attempts, 1);
        expect(first.record.data, job.data);
        expect(await a.checkpoint(first, {'step': 1}), isTrue);
        expect(await b.reserve(const Duration(seconds: 5)), isNull);
        now = now.add(const Duration(seconds: 5));
        expect(await a.complete(first), isFalse);
        final second = (await b.reserve(const Duration(seconds: 5)))!;
        expect(second.record.attempts, 2);
        expect(second.record.data, {'step': 1});
        expect(second.token, isNot(first.token));
        expect(await a.checkpoint(first, {'step': 99}), isFalse);
        expect(await a.fail(first, 'late'), isFalse);
        expect(await b.fail(second, 'test-error'), isTrue);
        expect((await a.failed()).single.reason, 'test-error');
        expect(await a.dispatch(job), isFalse);
        expect(await b.retry(job.id), isTrue);
        expect(await a.retry(job.id), isFalse);
        final third = (await a.reserve(const Duration(seconds: 5)))!;
        expect(third.record.attempts, 1);
        expect(await a.complete(third), isTrue);
        expect((await b.inspect(job.id))?.state, JobState.completed);
        expect(await b.complete(third), isFalse);
        expect(await a.dispatch(job), isFalse);
        expect(await a.prune(now), 1);
        expect(await a.inspect(job.id), isNull);
        expect(await a.dispatch(job), isTrue);
      });

      test('last crashed lease becomes failed; explicit permanent and delayed retry', () async {
        final crashed = Job('crash', {}, maxAttempts: 1);
        await a.dispatch(crashed);
        await a.reserve(const Duration(seconds: 1));
        now = now.add(const Duration(seconds: 1));
        expect(await b.reserve(const Duration(seconds: 1)), isNull);
        expect((await b.failed()).single.reason, 'lease-expired');
        final job = Job('retry', {});
        await a.dispatch(job);
        final first = (await a.reserve(const Duration(seconds: 5)))!;
        expect(
          await a.fail(
            first,
            'temporary',
            retryDelay: const Duration(seconds: 2),
          ),
          isTrue,
        );
        expect(await b.reserve(const Duration(seconds: 5)), isNull);
        now = now.add(const Duration(seconds: 2));
        final second = (await b.reserve(const Duration(seconds: 5)))!;
        expect(await b.fail(second, 'permanent', permanent: true), isTrue);
        expect((await a.failed()).length, 2);
      });

      test(
        'workflow resumes persisted step; worker rejects unknown handler',
        () async {
          final steps = <String>[];
          var fails = true;
          final flow = Workflow('export', [
            WorkflowStep('prepare', (ctx, input, key) {
              steps.add(key);
            }),
            WorkflowStep('publish', (ctx, input, key) {
              steps.add(key);
              if (fails) {
                fails = false;
                throw StateError('temporary');
              }
            }),
          ]);
          final job = flow.job({'id': 7}, id: 'workflow-test');
          await a.dispatch(job);
          final worker = QueueWorker(a, {
            'export': flow.handle,
          }, backoff: Duration.zero);
          expect(await worker.runOnce(), WorkerResult.released);
          expect((await b.inspect(job.id))?.data['next'], 1);
          expect(await worker.runOnce(), WorkerResult.completed);
          expect(steps, [
            'workflow-test:1:prepare',
            'workflow-test:1:publish',
            'workflow-test:1:publish',
          ]);
          expect((await a.inspect(job.id))?.data['next'], 2);
          final unknown = Job('missing-handler', {});
          await a.dispatch(unknown);
          expect(await worker.runOnce(), WorkerResult.released);
          expect((await b.inspect(unknown.id))?.reason, 'unknown-handler');
        },
      );

      test('queued events and concurrent interval ticks deduplicate', () async {
        final events = QueuedEventBus(a, {
          'order-created': ['notify', 'audit'],
        });
        expect(
          await events.emit('order-created', {'order': 7}, eventId: 'event7'),
          2,
        );
        expect(
          await events.emit('order-created', {'order': 7}, eventId: 'event7'),
          0,
        );
        final tasks = [
          ScheduledJob('daily-report', const Duration(minutes: 2), 'report', {
            'page': 1,
          }),
        ];
        final scheduled = await Future.wait([
          Scheduler(a, tasks, clock: () => now).tick(),
          Scheduler(b, tasks, clock: () => now).tick(),
        ]);
        expect(scheduled.reduce((x, y) => x + y), 1);
        now = now.add(const Duration(minutes: 1));
        expect(await Scheduler(a, tasks, clock: () => now).tick(), 0);
        now = now.add(const Duration(minutes: 1));
        expect(await Scheduler(a, tasks, clock: () => now).tick(), 1);
      });
    }, skip: enabled ? false : 'Requires dedicated integration backend.');
  }

  test(
    'timeout stops worker and fences context without acknowledging late future',
    () async {
      final db = SqliteConnection(SqliteConfig(path: ':memory:'));
      addTearDown(db.close);
      await const CreateQueueJobs().up(db);
      var now = DateTime.utc(2026, 12, 4);
      final queue = SqlQueueStore(() => db, clock: () => now);
      final job = Job('slow', {});
      await queue.dispatch(job);
      final release = Completer<void>(), finished = Completer<void>();
      final worker = QueueWorker(
        queue,
        {
          'slow': (ctx) async {
            await release.future;
            try {
              await ctx.checkpoint({'bad': true});
            } catch (_) {
              finished.complete();
            }
          },
        },
        timeout: const Duration(milliseconds: 20),
        lease: const Duration(seconds: 2),
      );
      expect(await worker.runOnce(), WorkerResult.timedOut);
      expect((await queue.inspect(job.id))?.state, JobState.leased);
      await expectLater(worker.runOnce(), throwsStateError);
      release.complete();
      await finished.future;
      expect((await queue.inspect(job.id))?.data, isEmpty);
      now = now.add(const Duration(seconds: 2));
      expect(
        (await queue.reserve(const Duration(seconds: 2)))?.record.attempts,
        2,
      );
    },
  );

  test(
    'local events are ordered; invalid names, payloads and worker config fail',
    () async {
      final seen = <int>[];
      final bus = EventBus({
        'created': [
          (data) {
            seen.add(data['value'] as int);
          },
          (_) {
            seen.add(2);
          },
        ],
      });
      await bus.emit('created', {'value': 1});
      expect(seen, [1, 2]);
      expect(() => Job('../bad', {}), throwsArgumentError);
      expect(() => Job('ok', {'x': 'x' * 61441}), throwsArgumentError);
      expect(
        () => ScheduledJob('bad', const Duration(seconds: 1), 'ok', {}),
        throwsArgumentError,
      );
    },
  );
}
