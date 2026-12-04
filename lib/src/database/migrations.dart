import 'connection.dart';
import 'query.dart';

abstract class Migration {
  const Migration();
  String get name;
  Future<void> up(DatabaseSession tx);
  Future<void> down(DatabaseSession tx);
}

/// PostgreSQL/SQLite use transactional batches; MySQL uses a pinned named
/// lock and a durable dirty marker because DDL implicitly commits.
final class Migrator {
  Migrator(this.connection, List<Migration> migrations)
    : migrations = List.unmodifiable(migrations) {
    final names = <String>{};
    String? previous;
    for (final migration in migrations) {
      final name = migration.name;
      if (!RegExp(r'^[A-Za-z0-9_]{1,200}$').hasMatch(name) ||
          !names.add(name) ||
          (previous != null && previous.compareTo(name) >= 0)) {
        throw ArgumentError('Migrations must have unique, ascending names.');
      }
      previous = name;
    }
  }

  final DatabaseConnection connection;
  final List<Migration> migrations;
  static const _table = 'laravel_migrations';

  Future<T> _run<T>(Future<T> Function(DatabaseSession) callback) {
    final conn = connection;
    if (dialectOf(conn) == SqlDialect.mysql) {
      if (conn is! NonTransactionalMigrationConnection) {
        throw StateError(
          'MySQL migrations require a dedicated migration session.',
        );
      }
      return conn.migrationSession(callback);
    }
    return conn.transaction(callback);
  }

  Future<List<Row>> _history(DatabaseSession tx) async {
    // Dedicated lock key for this migration ledger. Held until transaction ends.
    final dialect = dialectOf(tx);
    if (dialect == SqlDialect.postgres) {
      await tx.execute('SELECT pg_advisory_xact_lock(710494512, 1)');
    }
    if (dialect == SqlDialect.mysql) {
      await tx.execute(
        'CREATE TABLE IF NOT EXISTS laravel_migrations '
        '(name VARCHAR(191) PRIMARY KEY, batch INTEGER NOT NULL CHECK (batch > 0), '
        'state VARCHAR(16) NOT NULL, applied_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)) '
        'ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin',
      );
    } else {
      await tx.execute(
        'CREATE TABLE IF NOT EXISTS laravel_migrations '
                '(name TEXT PRIMARY KEY, batch INTEGER NOT NULL CHECK (batch > 0), '
                'applied_at ' +
            dialect.timestampType +
            ' NOT NULL DEFAULT CURRENT_TIMESTAMP)',
      );
    }
    final rows = await QueryBuilder(tx, _table).orderBy('name').get();
    for (var i = 0; i < rows.length; i++) {
      if (dialect == SqlDialect.mysql && rows[i]['state'] != 'applied') {
        throw StateError(
          'Dirty MySQL migration ledger. Inspect schema and recover manually before retrying.',
        );
      }
      if (i >= migrations.length || rows[i]['name'] != migrations[i].name) {
        throw StateError(
          'Migration history diverged from registered migrations.',
        );
      }
    }
    return rows;
  }

  Future<List<String>> migrate() => _run((tx) async {
    final history = await _history(tx);
    if (history.length == migrations.length) return <String>[];
    final batch =
        history.fold<int>(0, (max, row) {
          final value = row['batch'] as int;
          return value > max ? value : max;
        }) +
        1;
    final applied = <String>[];
    for (final migration in migrations.skip(history.length)) {
      final ledger = QueryBuilder(tx, _table);
      if (dialectOf(tx) == SqlDialect.mysql) {
        if (migration.name.length > 191)
          throw ArgumentError('MySQL migration name exceeds 191 characters.');
        await ledger.insertOnly({
          'name': migration.name,
          'batch': batch,
          'state': 'applying',
        });
        await migration.up(tx);
        await ledger.where('name', migration.name).update({'state': 'applied'});
      } else {
        await migration.up(tx);
        await ledger.insertOnly({'name': migration.name, 'batch': batch});
      }
      applied.add(migration.name);
    }
    return List.unmodifiable(applied);
  });

  Future<List<String>> rollback() => _run((tx) async {
    final history = await _history(tx);
    if (history.isEmpty) return <String>[];
    final lastBatch = history.fold<int>(0, (max, row) {
      final value = row['batch'] as int;
      return value > max ? value : max;
    });
    final rolledBack = <String>[];
    for (var i = history.length - 1; i >= 0; i--) {
      if (history[i]['batch'] != lastBatch) break;
      final migration = migrations[i];
      final entry = QueryBuilder(tx, _table).where('name', migration.name);
      if (dialectOf(tx) == SqlDialect.mysql)
        await entry.update({'state': 'reverting'});
      await migration.down(tx);
      await entry.delete();
      rolledBack.add(migration.name);
    }
    return List.unmodifiable(rolledBack);
  });

  Future<List<({String name, bool applied})>> status() => _run((tx) async {
    final history = await _history(tx);
    return List.unmodifiable([
      for (var i = 0; i < migrations.length; i++)
        (name: migrations[i].name, applied: i < history.length),
    ]);
  });
}
