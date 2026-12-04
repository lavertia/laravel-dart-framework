import 'dart:convert';

import '../auth/password.dart';

enum JobState { pending, leased, completed, failed }

String jobRandomId() =>
    secureBytes(16).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

abstract final class QueueRules {
  static String name(String value) {
    if (!RegExp(r'^[a-z][a-z0-9._-]{0,63}$').hasMatch(value))
      throw ArgumentError('Invalid queue/job name.');
    return value;
  }

  static String id(String value) {
    if (!RegExp(r'^[A-Za-z0-9:_-]{1,128}$').hasMatch(value))
      throw ArgumentError('Invalid job ID.');
    return value;
  }

  static String payload(Map<String, Object?> data) {
    final encoded = jsonEncode(data);
    if (utf8.encode(encoded).length > 61440)
      throw ArgumentError('Job payload exceeds 60 KiB.');
    return encoded;
  }

  static Map<String, Object?> decode(String encoded) =>
      Map.unmodifiable(Map<String, Object?>.from(jsonDecode(encoded) as Map));
  static int delay(Duration value) {
    if (value.isNegative || value > const Duration(days: 30))
      throw ArgumentError('Invalid job delay.');
    return value.inMilliseconds;
  }

  static int lease(Duration value) {
    if (value < const Duration(seconds: 1) || value > const Duration(hours: 1))
      throw ArgumentError('Invalid job lease.');
    return value.inMilliseconds;
  }

  static int limit(int value) {
    if (value < 1 || value > 100)
      throw ArgumentError('List/prune limit must be 1–100.');
    return value;
  }

  static String reason(String value) => name(value);
}

final class Job {
  Job(
    String name,
    Map<String, Object?> data, {
    String? id,
    this.maxAttempts = 3,
  }) : id = QueueRules.id(id ?? jobRandomId()),
       name = QueueRules.name(name),
       encoded = QueueRules.payload(data) {
    if (maxAttempts < 1 || maxAttempts > 25)
      throw ArgumentError('Attempts must be 1–25.');
  }
  final String id, name, encoded;
  final int maxAttempts;
  Map<String, Object?> get data => QueueRules.decode(encoded);
}

final class JobRecord {
  const JobRecord({
    required this.id,
    required this.name,
    required this.encoded,
    required this.state,
    required this.attempts,
    required this.maxAttempts,
    required this.availableAtMs,
    this.finishedAtMs,
    this.reason,
  });
  final String id, name, encoded;
  final JobState state;
  final int attempts, maxAttempts, availableAtMs;
  final int? finishedAtMs;
  final String? reason;
  Map<String, Object?> get data => QueueRules.decode(encoded);
}

final class JobLease {
  const JobLease(this.record, this.token);
  final JobRecord record;
  final String token;
}

abstract interface class QueueStore {
  /// False means this ID is already present, including terminal tombstones.
  Future<bool> dispatch(Job job, {Duration delay = Duration.zero});
  Future<JobLease?> reserve(Duration lease);
  Future<bool> complete(JobLease lease);
  Future<bool> fail(
    JobLease lease,
    String reason, {
    Duration retryDelay = Duration.zero,
    bool permanent = false,
  });
  Future<bool> checkpoint(JobLease lease, Map<String, Object?> data);
  Future<JobRecord?> inspect(String id);
  Future<List<JobRecord>> failed({int limit = 100});
  Future<bool> retry(String id);
  Future<int> prune(DateTime before, {int limit = 100});
  Future<void> close();
}
