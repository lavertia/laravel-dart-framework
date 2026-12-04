import 'package:laravel_dart_framework/auth.dart';
import 'package:laravel_dart_framework/database.dart';

Future<void> main() async {
  final password = PasswordHasher(maxConcurrent: 1);
  final hash = await password.hash('native smoke password');
  if (!await password.verify('native smoke password', hash)) {
    throw StateError('Native password verification failed.');
  }
  final db = SqliteConnection(SqliteConfig(path: ':memory:'));
  try {
    await Migrator(db, [const CreateAuthTokens()]).migrate();
    final tokens = TokenService(SqlTokenStore(db));
    final token = await tokens.issue('native-smoke', ['profile:read']);
    if ((await tokens.authenticate(
          token.plaintext,
          activeSubject: (_) => true,
        ))?.can('profile:read') !=
        true) {
      throw StateError('Native token verification failed.');
    }
    print('Native authentication smoke passed.');
  } finally {
    await db.close();
  }
}
