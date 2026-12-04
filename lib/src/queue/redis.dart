import 'dart:convert';

import '../cache/redis.dart';
import 'contract.dart';

/// Redis queue state uses one hash plus due/terminal/failed sorted sets.
/// Lua makes ownership transitions atomic on one Redis primary. No cluster
/// or replication durability claim; configure dedicated persistence/noeviction.
final class RedisQueueStore implements QueueStore {
  RedisQueueStore(
    this.client, {
    String queue = 'default',
    DateTime Function()? clock,
  }) : queue = QueueRules.name(queue),
       _clock = clock ?? DateTime.now;
  final RedisClient client;
  final String queue;
  final DateTime Function() _clock;
  int get _now => _clock().millisecondsSinceEpoch;
  List<String> get _keys {
    final p = client.config.namespace + ':queue:' + queue + ':';
    return [p + 'records', p + 'due', p + 'terminal', p + 'failed'];
  }

  Future<Object?> _eval(String script, List<Object> args) =>
      client.execute(['EVAL', script, 4, ..._keys, ...args]);
  JobRecord _record(Object? raw) {
    final row = jsonDecode(raw as String) as Map;
    return JobRecord(
      id: row['id'] as String,
      name: row['name'] as String,
      encoded: row['payload'] as String,
      state: JobState.values.byName(row['state'] as String),
      attempts: row['attempts'] as int,
      maxAttempts: row['maxAttempts'] as int,
      availableAtMs: row['available'] as int,
      finishedAtMs: row['finished'] as int?,
      reason: row['reason'] as String?,
    );
  }

  static const _dispatch = '''
if redis.call('HEXISTS', KEYS[1], ARGV[1]) == 1 then return 0 end
redis.call('HSET', KEYS[1], ARGV[1], ARGV[2])
redis.call('ZADD', KEYS[2], ARGV[3], ARGV[1])
return 1
''';

  @override
  Future<bool> dispatch(Job job, {Duration delay = Duration.zero}) async {
    final available = _now + QueueRules.delay(delay);
    final record = jsonEncode({
      'id': job.id,
      'name': job.name,
      'payload': job.encoded,
      'state': 'pending',
      'attempts': 0,
      'maxAttempts': job.maxAttempts,
      'available': available,
    });
    return await _eval(_dispatch, [job.id, record, available]) == 1;
  }

  static const _reserve = '''
local now = tonumber(ARGV[1])
local ids = redis.call('ZRANGEBYSCORE', KEYS[2], '-inf', now, 'LIMIT', 0, 16)
for _, id in ipairs(ids) do
  local raw = redis.call('HGET', KEYS[1], id)
  if not raw then
    redis.call('ZREM', KEYS[2], id)
  else
    local j = cjson.decode(raw)
    if j.attempts >= j.maxAttempts then
      j.state = 'failed'; j.finished = now; j.token = nil; j.reason = 'lease-expired'
      redis.call('HSET', KEYS[1], id, cjson.encode(j))
      redis.call('ZREM', KEYS[2], id)
      redis.call('ZADD', KEYS[3], now, id)
      redis.call('ZADD', KEYS[4], now, id)
    else
      j.state = 'leased'; j.attempts = j.attempts + 1
      j.available = now + tonumber(ARGV[2]); j.token = ARGV[3]; j.reason = nil
      local value = cjson.encode(j)
      redis.call('HSET', KEYS[1], id, value)
      redis.call('ZADD', KEYS[2], j.available, id)
      return value
    end
  end
end
return false
''';

  @override
  Future<JobLease?> reserve(Duration lease) async {
    final token = jobRandomId();
    final value = await _eval(_reserve, [_now, QueueRules.lease(lease), token]);
    return value == null ? null : JobLease(_record(value), token);
  }

  static const _transition = '''
local id = ARGV[1]
local raw = redis.call('HGET', KEYS[1], id)
if not raw then return 0 end
local j = cjson.decode(raw)
local now = tonumber(ARGV[3])
if j.state ~= 'leased' or j.token ~= ARGV[2] or j.available <= now then return 0 end
local op = ARGV[4]
if op == 'checkpoint' then
  j.payload = ARGV[5]
else
  j.token = nil
  if op == 'complete' then
    j.state = 'completed'; j.reason = nil
  else
    j.reason = ARGV[5]
    if ARGV[7] == '1' or j.attempts >= j.maxAttempts then
      j.state = 'failed'
    else
      j.state = 'pending'; j.available = now + tonumber(ARGV[6])
    end
  end
  if j.state == 'pending' then
    redis.call('ZADD', KEYS[2], j.available, id)
  else
    j.finished = now
    redis.call('ZREM', KEYS[2], id)
    redis.call('ZADD', KEYS[3], now, id)
    if j.state == 'failed' then redis.call('ZADD', KEYS[4], now, id) end
  end
end
redis.call('HSET', KEYS[1], id, cjson.encode(j))
return 1
''';

  Future<bool> _change(
    JobLease lease,
    String op, [
    String value = '',
    int delay = 0,
    bool permanent = false,
  ]) async =>
      await _eval(_transition, [
        QueueRules.id(lease.record.id),
        lease.token,
        _now,
        op,
        value,
        delay,
        permanent ? '1' : '0',
      ]) ==
      1;

  @override
  Future<bool> complete(JobLease lease) => _change(lease, 'complete');
  @override
  Future<bool> fail(
    JobLease lease,
    String reason, {
    Duration retryDelay = Duration.zero,
    bool permanent = false,
  }) => _change(
    lease,
    'fail',
    QueueRules.reason(reason),
    QueueRules.delay(retryDelay),
    permanent,
  );
  @override
  Future<bool> checkpoint(JobLease lease, Map<String, Object?> data) =>
      _change(lease, 'checkpoint', QueueRules.payload(data));
  @override
  Future<JobRecord?> inspect(String id) async {
    final raw = await client.execute(['HGET', _keys.first, QueueRules.id(id)]);
    return raw == null ? null : _record(raw);
  }

  static const _listFailed = '''
local ids = redis.call('ZRANGE', KEYS[4], 0, tonumber(ARGV[1]) - 1)
local result = {}
for _, id in ipairs(ids) do
  local raw = redis.call('HGET', KEYS[1], id)
  if raw then table.insert(result, raw) end
end
return result
''';
  @override
  Future<List<JobRecord>> failed({int limit = 100}) async =>
      ((await _eval(_listFailed, [QueueRules.limit(limit)])) as List)
          .map(_record)
          .toList(growable: false);

  static const _retry = '''
local raw = redis.call('HGET', KEYS[1], ARGV[1])
if not raw then return 0 end
local j = cjson.decode(raw)
if j.state ~= 'failed' then return 0 end
j.state = 'pending'; j.attempts = 0; j.available = tonumber(ARGV[2])
j.finished = nil; j.token = nil; j.reason = nil
redis.call('HSET', KEYS[1], ARGV[1], cjson.encode(j))
redis.call('ZREM', KEYS[3], ARGV[1])
redis.call('ZREM', KEYS[4], ARGV[1])
redis.call('ZADD', KEYS[2], j.available, ARGV[1])
return 1
''';
  @override
  Future<bool> retry(String id) async =>
      await _eval(_retry, [QueueRules.id(id), _now]) == 1;

  static const _prune = '''
local ids = redis.call('ZRANGEBYSCORE', KEYS[3], '-inf', ARGV[1], 'LIMIT', 0, ARGV[2])
for _, id in ipairs(ids) do
  redis.call('HDEL', KEYS[1], id)
  redis.call('ZREM', KEYS[3], id)
  redis.call('ZREM', KEYS[4], id)
end
return #ids
''';
  @override
  Future<int> prune(DateTime before, {int limit = 100}) async => (await _eval(
    _prune,
    [before.millisecondsSinceEpoch, QueueRules.limit(limit)],
  )) as int;
  @override
  Future<void> close() => client.close();
}
