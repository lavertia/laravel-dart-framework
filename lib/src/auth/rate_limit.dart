import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../database/casts.dart';
import '../database/connection.dart';
import '../database/migrations.dart';
import '../database/query.dart';
import '../database/schema.dart';
import '../http.dart';

Future<String> sha256Hex(String value) async =>
    (await Sha256().hash(utf8.encode(value))).bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();

final class CreateRateLimits extends Migration {
  const CreateRateLimits();
  @override
  String get name => '0006_create_rate_limits';
  @override
  Future<void> up(DatabaseSession tx) async {
    await Schema(tx).create('rate_limits', (t) {
      t.id();
      t.string('bucket', length: 64, unique: true);
      t.bigInteger('expires_at_ms');
      t.integer('hits');
    });
    await Schema(tx)
        .index('rate_limits_expiry_idx', 'rate_limits', ['expires_at_ms']);
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('rate_limits');
}

final class RateDecision {
  const RateDecision(this.allowed, this.remaining, this.retryAfterSeconds);
  final bool allowed;
  final int remaining, retryAfterSeconds;
}

/// Atomic fixed windows shared across processes using one SQL database.
final class SqlRateLimiter {
  SqlRateLimiter(this.connection, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final DatabaseConnection Function() connection;
  final DateTime Function() _clock;

  Future<RateDecision> hit(
    String key, {
    required int limit,
    required Duration window,
  }) async {
    if (key.isEmpty ||
        key.length > 1024 ||
        limit < 1 ||
        limit > 1000000 ||
        window < const Duration(seconds: 1) ||
        window > const Duration(days: 1)) {
      throw ArgumentError('Invalid rate limit.');
    }
    final bucket = await sha256Hex(key);
    return connection().transaction((tx) async {
      final now = _clock().millisecondsSinceEpoch;
      final dialect = dialectOf(tx);
      final params = List.generate(
        3,
        (i) => dialect.parameter(i + 1),
      ).join(', ');
      await tx.execute(
        'INSERT INTO rate_limits (bucket, expires_at_ms, hits) VALUES (' +
            params +
            ')' +
            (dialect == SqlDialect.mysql
                ? ' ON DUPLICATE KEY UPDATE bucket = bucket'
                : ' ON CONFLICT (bucket) DO NOTHING'),
        parameters: [bucket, now + window.inMilliseconds, 0],
      );
      final query = QueryBuilder(tx, 'rate_limits').where('bucket', bucket);
      final row = dialect == SqlDialect.sqlite
          ? await query.first()
          : await query.firstForUpdate();
      if (row == null) throw StateError('Rate limit bucket missing.');
      var expires = Casts.integer(row['expires_at_ms']);
      var hits = Casts.integer(row['hits']);
      if (expires <= now) {
        expires = now + window.inMilliseconds;
        hits = 0;
      }
      final retry = ((expires - now) / 1000).ceil().clamp(1, 86400).toInt();
      if (hits >= limit) return RateDecision(false, 0, retry);
      await query.update({'expires_at_ms': expires, 'hits': ++hits});
      return RateDecision(true, limit - hits, retry);
    });
  }

  Future<void> require(
    String key, {
    required int limit,
    required Duration window,
  }) async {
    final decision = await hit(key, limit: limit, window: window);
    if (!decision.allowed)
      throw HttpFailure(
        429,
        'Too many requests.',
        headers: {'retry-after': decision.retryAfterSeconds.toString()},
      );
  }

  Future<int> pruneExpired() => QueryBuilder(connection(), 'rate_limits')
      .where(
        'expires_at_ms',
        _clock().millisecondsSinceEpoch,
        comparison: Comparison.lessOrEqual,
      )
      .delete();
}
