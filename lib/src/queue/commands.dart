import 'dart:async';
import 'dart:io';

import '../application.dart';
import '../config.dart';
import '../console.dart';
import '../container.dart';
import '../provider.dart';
import 'contract.dart';
import 'scheduler.dart';
import 'worker.dart';

final class QueueServiceProvider extends ServiceProvider {
  const QueueServiceProvider(this.queue);
  final QueueStore queue;
  @override
  void register(Container container, AppConfig config) =>
      container.instance<QueueStore>(queue);
  @override
  Future<void> shutdown(Application app) => queue.close();
}

final class QueueCommands {
  QueueCommands(
    this.handlers, {
    this.schedules = const [],
    this.poll = const Duration(seconds: 1),
    this.timeout = const Duration(seconds: 30),
    this.lease = const Duration(seconds: 60),
    this.backoff = const Duration(seconds: 5),
  }) {
    if (poll < const Duration(milliseconds: 100) ||
        poll > const Duration(seconds: 30))
      throw ArgumentError('Invalid worker poll interval.');
  }
  final Map<String, JobHandler> handlers;
  final List<ScheduledJob> schedules;
  final Duration poll, timeout, lease, backoff;
  QueueStore _queue(CommandContext ctx) => ctx.app.container.make<QueueStore>();

  List<ConsoleCommand> get commands => [
    ConsoleCommand(
      'queue:work',
      'Run worker; --once processes at most one job.',
      (ctx) async {
        if (ctx.arguments.isNotEmpty &&
            !(ctx.arguments.length == 1 && ctx.arguments.single == '--once'))
          return 2;
        final worker = QueueWorker(
          _queue(ctx),
          handlers,
          timeout: timeout,
          lease: lease,
          backoff: backoff,
        );
        final stop = Completer<void>();
        final subscriptions = <StreamSubscription<ProcessSignal>>[];
        void stopping(ProcessSignal _) {
          if (!stop.isCompleted) stop.complete();
        }

        final once = ctx.arguments.isNotEmpty;
        try {
          if (!once) {
            subscriptions.add(ProcessSignal.sigint.watch().listen(stopping));
            if (!Platform.isWindows)
              subscriptions.add(ProcessSignal.sigterm.watch().listen(stopping));
          }
          do {
            final result = await worker.runOnce();
            if (once || result != WorkerResult.idle)
              ctx.write('Queue: ' + result.name);
            if (result == WorkerResult.timedOut ||
                result == WorkerResult.lostLease)
              return 1;
            if (once) return 0;
            if (result == WorkerResult.idle)
              await Future.any([stop.future, Future<void>.delayed(poll)]);
          } while (!stop.isCompleted);
          return 0;
        } finally {
          for (final subscription in subscriptions) {
            await subscription.cancel();
          }
        }
      },
    ),
    ConsoleCommand(
      'queue:failed',
      'List up to 100 failed jobs, without payloads.',
      (ctx) async {
        if (ctx.arguments.isNotEmpty) return 2;
        for (final job in await _queue(ctx).failed()) {
          ctx.write(job.id + ' ' + job.name + ' ' + (job.reason ?? 'unknown'));
        }
        return 0;
      },
    ),
    ConsoleCommand('queue:retry', 'Retry one failed job ID.', (ctx) async {
      if (ctx.arguments.length != 1) return 2;
      final ok = await _queue(ctx).retry(ctx.arguments.single);
      ctx.write(ok ? 'Job requeued.' : 'No failed job found.');
      return ok ? 0 : 1;
    }),
    ConsoleCommand(
      'queue:prune',
      'Prune up to 100 terminal jobs older than 7 days.',
      (ctx) async {
        if (ctx.arguments.isNotEmpty) return 2;
        final removed = await _queue(ctx)
            .prune(DateTime.now().subtract(const Duration(days: 7)));
        ctx.write('Pruned: ' + removed.toString());
        return 0;
      },
    ),
    ConsoleCommand('schedule:run', 'Enqueue current UTC interval slots.', (
      ctx,
    ) async {
      if (ctx.arguments.isNotEmpty) return 2;
      final count = await Scheduler(_queue(ctx), schedules).tick();
      ctx.write('Scheduled: ' + count.toString());
      return 0;
    }),
  ];
}
