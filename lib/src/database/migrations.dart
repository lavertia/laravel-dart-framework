import 'connection.dart';
import 'query.dart';

abstract class Migration {
  const Migration();
  String get name;
  Future<void> up(DatabaseSession tx);
  Future<void> down(DatabaseSession tx);
}

/// Transactional migration runner. PostgreSQL uses an advisory lock; SQLite
/// transactions acquire a database write reservation before reading the ledger.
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

  Future<List<Row>> _history(DatabaseSession tx) async {
    // Dedicated lock key for this migration ledger. Held until transaction ends.
    final dialect = dialectOf(tx);
    if (dialect == SqlDialect.postgres) {
      await tx.execute('SELECT pg_advisory_xact_lock(710494512, 1)');
    }
    await tx.execute('CREATE TABLE IF NOT EXISTS laravel_migrations '
        '(name TEXT PRIMARY KEY, batch INTEGER NOT NULL CHECK (batch > 0), '
        'applied_at ' + dialect.timestampType + ' NOT NULL DEFAULT CURRENT_TIMESTAMP)');
    final rows = await QueryBuilder(tx, _table).orderBy('name').get();
    for (var i = 0; i < rows.length; i++) {
      if (i >= migrations.length || rows[i]['name'] != migrations[i].name) {
        throw StateError('Migration history diverged from registered migrations.');
      }
    }
    return rows;
  }

  Future<List<String>> migrate() => connection.transaction((tx) async {
    final history = await _history(tx);
    if (history.length == migrations.length) return <String>[];
    final batch = history.fold<int>(0, (max, row) {
      final value = row['batch'] as int;
      return value > max ? value : max;
    }) + 1;
    final applied = <String>[];
    for (final migration in migrations.skip(history.length)) {
      await migration.up(tx);
      await QueryBuilder(tx, _table).insert({'name': migration.name, 'batch': batch});
      applied.add(migration.name);
    }
    return List.unmodifiable(applied);
  });

  Future<List<String>> rollback() => connection.transaction((tx) async {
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
      await migration.down(tx);
      await QueryBuilder(tx, _table).where('name', migration.name).delete();
      rolledBack.add(migration.name);
    }
    return List.unmodifiable(rolledBack);
  });

  Future<List<({String name, bool applied})>> status() =>
      connection.transaction((tx) async {
        final history = await _history(tx);
        return List.unmodifiable([
          for (var i = 0; i < migrations.length; i++)
            (name: migrations[i].name, applied: i < history.length),
        ]);
      });
}
