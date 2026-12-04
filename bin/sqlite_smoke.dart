import 'package:laravel_dart_framework/database.dart';

Future<void> main() async {
  final db = SqliteConnection(SqliteConfig(path: ':memory:'));
  try {
    await Schema(db).create('items', (table) {
      table.id();
      table.text('name');
    });
    final row = await QueryBuilder(
      db,
      'items',
    ).insert({'name': 'native SQLite'});
    if (row['name'] != 'native SQLite' ||
        await QueryBuilder(db, 'items').count() != 1) {
      throw StateError('SQLite AOT smoke failed.');
    }
    print('SQLite AOT smoke passed.');
  } finally {
    await db.close();
  }
}
