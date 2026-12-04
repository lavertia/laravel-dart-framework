import '../database/casts.dart';
import '../database/connection.dart';
import '../database/migrations.dart';
import '../database/query.dart';
import '../database/schema.dart';
import 'contract.dart';

final class CreateQueueJobs extends Migration {
  const CreateQueueJobs();
  @override
  String get name => '0007_create_queue_jobs';
  @override
  Future<void> up(DatabaseSession tx) async {
    final schema = Schema(tx);
    await schema.create('queue_jobs', (t) {
      t.id();
      t.string('queue_name', length: 64);
      t.string('job_id', length: 128);
      t.string('job_name', length: 64);
      t.text('payload');
      t.string('state', length: 16);
      t.integer('attempts');
      t.integer('max_attempts');
      t.bigInteger('available_at_ms');
      t.string('lease_token', length: 32, nullable: true);
      t.bigInteger('finished_at_ms', nullable: true);
      t.string('reason', length: 64, nullable: true);
      t.unique(['queue_name', 'job_id']);
    });
    await schema.index('queue_jobs_due_idx', 'queue_jobs', [
      'queue_name',
      'state',
      'available_at_ms',
    ]);
    await schema.index('queue_jobs_finished_idx', 'queue_jobs', [
      'queue_name',
      'state',
      'finished_at_ms',
    ]);
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('queue_jobs');
}

final class SqlQueueStore implements QueueStore {
  SqlQueueStore(
    this.connection, {
    String queue = 'default',
    DateTime Function()? clock,
  }) : queue = QueueRules.name(queue),
       _clock = clock ?? DateTime.now;
  final DatabaseConnection Function() connection;
  final String queue;
  final DateTime Function() _clock;
  int get _now => _clock().millisecondsSinceEpoch;
  QueryBuilder _all(DatabaseSession tx) =>
      QueryBuilder(tx, 'queue_jobs').where('queue_name', queue);
  QueryBuilder _id(DatabaseSession tx, String id) =>
      _all(tx).where('job_id', QueueRules.id(id));
  JobRecord _record(Row row) => JobRecord(
    id: Casts.string(row['job_id']),
    name: Casts.string(row['job_name']),
    encoded: Casts.string(row['payload']),
    state: JobState.values.byName(Casts.string(row['state'])),
    attempts: Casts.integer(row['attempts']),
    maxAttempts: Casts.integer(row['max_attempts']),
    availableAtMs: Casts.integer(row['available_at_ms']),
    finishedAtMs: Casts.nullable(row['finished_at_ms'], Casts.integer),
    reason: Casts.nullable(row['reason'], Casts.string),
  );

  @override
  Future<bool> dispatch(Job job, {Duration delay = Duration.zero}) async {
    final db = connection(), available = _now + QueueRules.delay(delay);
    final dialect = dialectOf(db);
    // A unique dispatch marker distinguishes insert from a duplicate even on
    // MySQL clients configured with found-rows semantics.
    final marker = jobRandomId();
    return db.transaction((tx) async {
      final placeholders = List.generate(
        9,
        (i) => dialect.parameter(i + 1),
      ).join(', ');
      await tx.execute(
        'INSERT INTO queue_jobs (queue_name, job_id, job_name, payload, state, attempts, max_attempts, available_at_ms, lease_token) VALUES (' +
            placeholders +
            ')' +
            (dialect == SqlDialect.mysql
                ? ' ON DUPLICATE KEY UPDATE job_id = job_id'
                : ' ON CONFLICT (queue_name, job_id) DO NOTHING'),
        parameters: [
          queue,
          job.id,
          job.name,
          job.encoded,
          'pending',
          0,
          job.maxAttempts,
          available,
          marker,
        ],
      );
      final q = _id(tx, job.id);
      final row = dialect == SqlDialect.sqlite
          ? await q.first()
          : await q.firstForUpdate();
      if (row == null || row['lease_token'] != marker) return false;
      await q.update({'lease_token': null});
      return true;
    });
  }

  @override
  Future<JobLease?> reserve(Duration lease) async {
    final duration = QueueRules.lease(lease);
    return connection().transaction((tx) async {
      final now = _now;
      for (var i = 0; i < 16; i++) {
        final q = _all(tx)
            .whereIn('state', ['pending', 'leased'])
            .where('available_at_ms', now, comparison: Comparison.lessOrEqual)
            .orderBy('available_at_ms')
            .orderBy('id')
            .limit(1);
        final sql = q.toSelect();
        final suffix = dialectOf(tx) == SqlDialect.sqlite
            ? ''
            : ' FOR UPDATE SKIP LOCKED';
        final rows = (await tx.execute(
          sql.sql + suffix,
          parameters: sql.parameters,
        )).rows;
        if (rows.isEmpty) return null;
        final row = rows.single, job = _record(row);
        final selected = _id(tx, job.id);
        if (job.attempts >= job.maxAttempts) {
          await selected.update({
            'state': 'failed',
            'finished_at_ms': now,
            'lease_token': null,
            'reason': 'lease-expired',
          });
          continue;
        }
        final token = jobRandomId();
        final updates = <String, Object?>{
          'state': 'leased',
          'attempts': job.attempts + 1,
          'available_at_ms': now + duration,
          'lease_token': token,
          'reason': null,
        };
        await selected.update(updates);
        return JobLease(_record({...row, ...updates}), token);
      }
      return null;
    });
  }

  QueryBuilder _owned(DatabaseSession tx, JobLease lease, int now) =>
      _id(tx, lease.record.id)
          .where('state', 'leased')
          .where('lease_token', lease.token)
          .where('available_at_ms', now, comparison: Comparison.greater);

  @override
  Future<bool> complete(JobLease lease) async {
    final now = _now;
    return await _owned(connection(), lease, now).update({
          'state': 'completed',
          'finished_at_ms': now,
          'lease_token': null,
          'reason': null,
        }) ==
        1;
  }

  @override
  Future<bool> fail(
    JobLease lease,
    String reason, {
    Duration retryDelay = Duration.zero,
    bool permanent = false,
  }) async {
    final now = _now, delay = QueueRules.delay(retryDelay);
    QueueRules.reason(reason);
    final terminal =
        permanent || lease.record.attempts >= lease.record.maxAttempts;
    return await _owned(connection(), lease, now).update({
          'state': terminal ? 'failed' : 'pending',
          'finished_at_ms': terminal ? now : null,
          'available_at_ms': now + delay,
          'lease_token': null,
          'reason': reason,
        }) ==
        1;
  }

  @override
  Future<bool> checkpoint(JobLease lease, Map<String, Object?> data) async {
    final encoded = QueueRules.payload(data);
    // MySQL can report 0 for identical values. Lock and check ownership first.
    return connection().transaction((tx) async {
      final q = _owned(tx, lease, _now);
      final row = dialectOf(tx) == SqlDialect.sqlite
          ? await q.first()
          : await q.firstForUpdate();
      if (row == null) return false;
      await q.update({'payload': encoded});
      return true;
    });
  }

  @override
  Future<JobRecord?> inspect(String id) async {
    final row = await _id(connection(), id).first();
    return row == null ? null : _record(row);
  }

  @override
  Future<List<JobRecord>> failed({int limit = 100}) async =>
      (await _all(connection())
              .where('state', 'failed')
              .orderBy('finished_at_ms')
              .orderBy('id')
              .limit(QueueRules.limit(limit))
              .get())
          .map(_record)
          .toList(growable: false);
  @override
  Future<bool> retry(String id) async =>
      await _id(connection(), id).where('state', 'failed').update({
        'state': 'pending',
        'attempts': 0,
        'available_at_ms': _now,
        'lease_token': null,
        'finished_at_ms': null,
        'reason': null,
      }) ==
      1;
  @override
  Future<int> prune(DateTime before, {int limit = 100}) async =>
      connection().transaction((tx) async {
        final q = _all(tx)
            .whereIn('state', ['completed', 'failed'])
            .where(
              'finished_at_ms',
              before.millisecondsSinceEpoch,
              comparison: Comparison.lessOrEqual,
            )
            .orderBy('finished_at_ms')
            .orderBy('id')
            .limit(QueueRules.limit(limit));
        final sql = q.toSelect();
        final suffix = dialectOf(tx) == SqlDialect.sqlite
            ? ''
            : ' FOR UPDATE SKIP LOCKED';
        final rows = (await tx.execute(
          sql.sql + suffix,
          parameters: sql.parameters,
        )).rows;
        if (rows.isEmpty) return 0;
        return _all(tx)
            .whereIn('job_id', rows.map((r) => Casts.string(r['job_id'])))
            .delete();
      });

  /// The application's DatabaseManager owns the underlying connection.
  @override
  Future<void> close() async {}
}
