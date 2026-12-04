import 'dart:io';

import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:test/test.dart';

typedef User = ({int id, String name, int company});
typedef Post = ({int id, String title, int userId});
typedef Tag = ({int id, String name});
typedef Profile = ({int id, int userId});

final class CountedSession implements DatabaseSession {
  CountedSession(this.inner);
  final DatabaseSession inner;
  int calls = 0;
  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) {
    calls++;
    return inner.execute(sql, parameters: parameters);
  }
}

Model<User> users(int company) => Model(
  table: 'orm_users',
  decode: (r) => (
    id: r['id'] as int,
    name: r['name'] as String,
    company: r['company_id'] as int,
  ),
  fillable: ['name'],
  scope: {'company_id': company},
  softDeletes: true,
  timestamps: true,
);

final posts = Model<Post>(
  table: 'orm_posts',
  decode: (r) => (
    id: r['id'] as int,
    title: r['title'] as String,
    userId: r['user_id'] as int,
  ),
  fillable: ['title', 'user_id'],
  softDeletes: true,
);
final tags = Model<Tag>(
  table: 'orm_tags',
  decode: (r) => (id: r['id'] as int, name: r['name'] as String),
  fillable: ['name'],
);
final profiles = Model<Profile>(
  table: 'orm_profiles',
  decode: (r) => (id: r['id'] as int, userId: r['user_id'] as int),
  fillable: ['user_id'],
);

Future<void> cleanup(DatabaseSession db) async {
  for (final table in [
    'orm_post_tag',
    'orm_profiles',
    'orm_posts',
    'orm_tags',
    'orm_users',
  ]) {
    await db.execute('DROP TABLE IF EXISTS ' + quoteIdentifier(table));
  }
}

void main() {
  group(
    'PostgreSQL ORM',
    () {
      late DatabaseConnection db;
      setUp(() async {
        final config = PostgresConfig.fromEnvironment(
          Environment.load(path: null),
        );
        if (!config.database.endsWith('_test'))
          throw StateError('Dedicated test DB required.');
        db = PostgresConnection(config);
        await cleanup(db);
        final schema = Schema(db);
        await schema.create('orm_users', (t) {
          t.id();
          t.text('name');
          t.integer('company_id');
          t.timestamps();
          t.timestamp('deleted_at', nullable: true);
        });
        await schema.create('orm_posts', (t) {
          t.id();
          t.text('title');
          t.foreignId('user_id', referencesTable: 'orm_users');
          t.timestamp('deleted_at', nullable: true);
        });
        await schema.index('orm_posts_user_idx', 'orm_posts', [
          'user_id',
          'id',
        ]);
        await schema.create('orm_profiles', (t) {
          t.id();
          t.foreignId('user_id', referencesTable: 'orm_users');
          t.unique(['user_id']);
        });
        await schema.create('orm_tags', (t) {
          t.id();
          t.text('name');
        });
        await schema.create('orm_post_tag', (t) {
          t.foreignId('post_id', referencesTable: 'orm_posts');
          t.foreignId('tag_id', referencesTable: 'orm_tags');
          t.unique(['post_id', 'tag_id']);
        });
      });
      tearDown(() async {
        try {
          await cleanup(db);
        } finally {
          await db.close();
        }
      });

      test(
        'scoped CRUD, timestamps, soft delete, restore, and force delete',
        () async {
          final repo = users(1).using(db);
          final user = await repo.create({'name': 'Alice'});
          expect(user.company, 1);
          final row = await QueryBuilder(
            db,
            'orm_users',
          ).where('id', user.id).first();
          expect(row?['created_at'], isA<DateTime>());
          expect(row?['updated_at'], isA<DateTime>());
          expect(await users(2).using(db).find(user.id), isNull);
          expect(
            await users(2).using(db).update(user.id, {'name': 'Wrong'}),
            isFalse,
          );
          expect(await users(2).using(db).delete(user.id), isFalse);
          expect(await repo.forceDelete(user.id), isFalse);
          expect(await repo.update(user.id, {'name': 'Updated'}), isTrue);
          expect(await repo.delete(user.id), isTrue);
          expect(await repo.find(user.id), isNull);
          expect(
            (await repo.find(user.id, withTrashed: true))?.name,
            'Updated',
          );
          expect(await repo.update(user.id, {'name': 'Wrong'}), isFalse);
          expect(await users(2).using(db).restore(user.id), isFalse);
          expect(await repo.restore(user.id), isTrue);
          expect(await repo.delete(user.id), isTrue);
          expect(await repo.forceDelete(user.id), isTrue);
          expect(await repo.find(user.id, withTrashed: true), isNull);
        },
      );

      test('all four relation types, soft-deleted related rows, query counts and constraints', () async {
        final userRepo = users(1).using(db);
        final a = await userRepo.create({'name': 'Alice'});
        final b = await userRepo.create({'name': 'Bob'});
        final c = await userRepo.create({'name': 'No posts'});
        final p1 = await posts.using(db).create({
          'title': 'A1',
          'user_id': a.id,
        });
        final p2 = await posts.using(db).create({
          'title': 'A2',
          'user_id': a.id,
        });
        final p3 = await posts.using(db).create({
          'title': 'B1',
          'user_id': b.id,
        });
        await posts.using(db).delete(p2.id);
        await profiles.using(db).create({'user_id': a.id});
        final t1 = await tags.using(db).create({'name': 'first'});
        final t2 = await tags.using(db).create({'name': 'second'});
        final pivot = QueryBuilder(db, 'orm_post_tag');
        await pivot.insert({'post_id': p1.id, 'tag_id': t1.id});
        await pivot.insert({'post_id': p1.id, 'tag_id': t2.id});
        await pivot.insert({'post_id': p3.id, 'tag_id': t2.id});
        await expectLater(
          pivot.insert({'post_id': p1.id, 'tag_id': t1.id}),
          throwsA(anything),
        );
        await expectLater(
          posts.using(db).create({'title': 'orphan', 'user_id': 999999}),
          throwsA(anything),
        );

        final counted = CountedSession(db);
        final loaded = await users(1)
            .query(counted)
            .orderBy('id')
            .withRelation(
              counted,
              HasMany<User, Post>(
                posts,
                parentKey: (u) => u.id,
                foreignKey: 'user_id',
              ),
            );
        expect(loaded.map((r) => r.model.id), [a.id, b.id, c.id]);
        expect(loaded.map((r) => r.related.map((p) => p.title).toList()), [
          ['A1'],
          ['B1'],
          [],
        ]);
        expect(counted.calls, 2);

        counted.calls = 0;
        final one = await loadRelation(
          counted,
          [a, b],
          HasOne<User, Profile>(
            profiles,
            parentKey: (u) => u.id,
            foreignKey: 'user_id',
          ),
        );
        expect(one.first.related?.userId, a.id);
        expect(one.last.related, isNull);
        expect(counted.calls, 1);

        counted.calls = 0;
        final owners = await posts
            .query(counted)
            .orderBy('id')
            .withRelation(
              counted,
              BelongsTo<Post, User>(users(1), foreignKey: (p) => p.userId),
            );
        expect(owners.map((r) => r.related?.name), ['Alice', 'Bob']);
        expect(counted.calls, 2);
        final hidden = await loadRelation(counted, [
          p1,
        ], BelongsTo<Post, User>(users(2), foreignKey: (p) => p.userId));
        expect(hidden.single.related, isNull);

        counted.calls = 0;
        final many = await posts
            .query(counted)
            .orderBy('id')
            .withRelation(
              counted,
              BelongsToMany<Post, Tag>(
                tags,
                parentKey: (p) => p.id,
                pivotTable: 'orm_post_tag',
                foreignPivotKey: 'post_id',
                relatedPivotKey: 'tag_id',
              ),
            );
        expect(many.map((r) => r.related.map((tag) => tag.name).toList()), [
          ['first', 'second'],
          ['second'],
        ]);
        expect(counted.calls, 3);
      });

      test(
        'repository writes use supplied transaction and roll back',
        () async {
          await expectLater(
            db.transaction<void>((tx) async {
              await users(1).using(tx).create({'name': 'Rollback'});
              throw StateError('rollback');
            }),
            throwsStateError,
          );
          expect(await users(1).query(db).count(), 0);
        },
      );
    },
    skip: Platform.environment['RUN_POSTGRES_TESTS'] == '1'
        ? false
        : 'Requires a dedicated PostgreSQL test database.',
  );
}
