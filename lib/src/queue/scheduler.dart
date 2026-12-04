import 'contract.dart';

final class ScheduledJob {
  ScheduledJob(String name, this.every, this.jobName, this.payload)
    : name = QueueRules.name(name) {
    QueueRules.name(jobName);
    QueueRules.payload(payload);
    if (every < const Duration(minutes: 1) ||
        every > const Duration(days: 30) ||
        every.inMilliseconds % 60000 != 0)
      throw ArgumentError('Use whole-minute UTC intervals, 1 minute–30 days.');
  }
  final String name, jobName;
  final Duration every;
  final Map<String, Object?> payload;
}

/// Run once from an external scheduler (e.g. once per minute). A stable slot
/// ID and atomic enqueue make concurrent scheduler ticks deduplicated without
/// a separate lock/enqueue crash gap. No missed-slot catch-up or cron parser.
final class Scheduler {
  Scheduler(
    this.queue,
    Iterable<ScheduledJob> tasks, {
    DateTime Function()? clock,
  }) : tasks = List.unmodifiable(tasks),
       _clock = clock ?? DateTime.now {
    if (this.tasks.length > 100 ||
        this.tasks.map((t) => t.name).toSet().length != this.tasks.length) {
      throw ArgumentError(
        'Schedule requires distinct names and at most 100 tasks.',
      );
    }
  }
  final QueueStore queue;
  final List<ScheduledJob> tasks;
  final DateTime Function() _clock;

  Future<int> tick() async {
    final now = _clock().millisecondsSinceEpoch;
    var count = 0;
    for (final task in tasks) {
      // Only the first minute of a slot is eligible; long intervals cannot
      // be duplicated merely because their old terminal IDs were pruned.
      if (now % task.every.inMilliseconds >= 60000) continue;
      final slot = now ~/ task.every.inMilliseconds;
      if (await queue.dispatch(
        Job(
          task.jobName,
          task.payload,
          id: 'schedule:' + task.name + ':' + slot.toString(),
        ),
      ))
        count++;
    }
    return count;
  }
}
