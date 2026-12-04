import 'dart:async';

import 'contract.dart';
import 'worker.dart';

typedef WorkflowAction = FutureOr<void> Function(
  JobContext context,
  Map<String, Object?> input,
  String idempotencyKey,
);

final class WorkflowStep {
  WorkflowStep(String name, this.run) : name = QueueRules.name(name);
  final String name;
  final WorkflowAction run;
}

/// Versioned, sequential workflow. Checkpoint after each completed step;
/// retries resume from the checkpoint, but a crash before it can repeat a
/// step. Use stable idempotency keys for every external effect.
final class Workflow {
  Workflow(String name, Iterable<WorkflowStep> steps, {this.version = 1})
    : name = QueueRules.name(name),
      steps = List.unmodifiable(steps) {
    if (version < 1 ||
        this.steps.isEmpty ||
        this.steps.length > 32 ||
        this.steps.map((s) => s.name).toSet().length != this.steps.length) {
      throw ArgumentError('Invalid workflow definition.');
    }
  }
  final String name;
  final int version;
  final List<WorkflowStep> steps;

  Job job(Map<String, Object?> input, {String? id, int maxAttempts = 3}) => Job(
    name,
    {'version': version, 'next': 0, 'input': input},
    id: id,
    maxAttempts: maxAttempts,
  );

  Future<void> handle(JobContext context) async {
    final data = context.data;
    final next = data['next'];
    if (data['version'] != version ||
        next is! int ||
        next < 0 ||
        next > steps.length ||
        data['input'] is! Map) {
      throw StateError('Workflow checkpoint incompatible with definition.');
    }
    final input = Map<String, Object?>.from(data['input'] as Map);
    for (var i = next; i < steps.length; i++) {
      context.ensureActive();
      final step = steps[i];
      await step.run(
        context,
        Map.unmodifiable(input),
        context.id + ':' + version.toString() + ':' + step.name,
      );
      await context.checkpoint({
        'version': version,
        'next': i + 1,
        'input': input,
      });
    }
  }
}
