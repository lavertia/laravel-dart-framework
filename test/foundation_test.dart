import 'dart:io';

import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/testing.dart';
import 'package:test/test.dart';

final class RecordingProvider extends ServiceProvider {
  RecordingProvider(this.name, this.events, {this.fail = false});
  final String name;
  final List<String> events;
  final bool fail;

  @override
  void register(Container container, AppConfig config) {
    events.add('register:' + name);
  }

  @override
  Future<void> boot(Application app) async {
    events.add('boot:' + name);
    expect(app.container.make<AppConfig>(), same(app.config));
    if (fail) throw StateError('boot failed');
  }

  @override
  Future<void> shutdown(Application app) async {
    events.add('shutdown:' + name);
  }
}

void main() {
  test('environment parsing and precedence', () async {
    final folder = await Directory.systemTemp.createTemp('dart_config_');
    addTearDown(() => folder.delete(recursive: true));
    final file = File(folder.path + '/.env');
    await file.writeAsString(
      '# comment\nAPP_NAME="My App"\nPORT=3000\nSECRET=a=b\n',
    );
    final env = Environment.load(
      path: file.path,
      process: {'PORT': '4000'},
      overrides: {'PORT': '5000'},
    );
    final config = AppConfig.fromEnvironment(env);
    expect(config.name, 'My App');
    expect(config.port, 5000);
    expect(env.get('SECRET'), 'a=b');
    expect(() => Environment.parse('A=1\nA=2'), throwsFormatException);
    expect(() => Environment.parse('A="broken'), throwsFormatException);
    expect(
      () => AppConfig.fromEnvironment(Environment({'PORT': 'oops'})),
      throwsFormatException,
    );
    expect(() => AppConfig(host: 'example.com'), throwsFormatException);
  });

  test(
    'providers register before boot; concurrent boot and shutdown are once',
    () async {
      final events = <String>[];
      final app = Application.configure(
        providers: [
          RecordingProvider('first', events),
          RecordingProvider('second', events),
        ],
        routes: (router) {},
      );
      expect(events, ['register:first', 'register:second']);
      expect(() => app.container.bind<String>((_) => 'late'), throwsStateError);
      await Future.wait([app.boot(), app.boot()]);
      await Future.wait([app.shutdown(), app.shutdown()]);
      expect(events, [
        'register:first',
        'register:second',
        'boot:first',
        'boot:second',
        'shutdown:second',
        'shutdown:first',
      ]);
      await expectLater(app.boot(), throwsStateError);
    },
  );

  test('failed provider boot rolls back in reverse order', () async {
    final events = <String>[];
    final app = Application.configure(
      providers: [
        RecordingProvider('first', events),
        RecordingProvider('failed', events, fail: true),
      ],
      routes: (_) {},
    );
    await expectLater(app.boot(), throwsStateError);
    expect(events, [
      'register:first',
      'register:failed',
      'boot:first',
      'boot:failed',
      'shutdown:failed',
      'shutdown:first',
    ]);
    await app.shutdown();
    expect(events.length, 6);
  });

  test('CLI lists registered routes and handles invalid commands', () async {
    final output = <String>[];
    final errors = <String>[];
    final app = Application.configure(
      routes: (router) {
        router.group('/api', (group) {
          group.get('/users/{id}', (_) => Response.json({}));
        });
      },
    );
    final cli = Console(app, write: output.add, error: errors.add);
    expect(await cli.run(['route:list']), 0);
    expect(output.single, contains('/api/users/{id}'));
    expect(await cli.run(['about']), 0);
    expect(output, contains('Laravel Dart Framework ' + frameworkVersion));
    expect(await cli.run(['unknown']), 2);
    expect(errors.first, contains('Unknown command'));
    expect(await cli.run(['about', '--unexpected']), 2);
    await app.shutdown();
  });

  test('custom commands boot and shut down providers', () async {
    final events = <String>[];
    final app = Application.configure(
      providers: [RecordingProvider('cli', events)],
      routes: (_) {},
    );
    final cli = Console(
      app,
      commands: [
        ConsoleCommand('demo:echo', 'Echo an argument.', (ctx) {
          expect(ctx.arguments, ['hello']);
          expect(events.last, 'boot:cli');
          ctx.write(ctx.arguments.single);
          return 0;
        }),
      ],
      write: events.add,
    );
    expect(await cli.run(['demo:echo', 'hello']), 0);
    expect(events, ['register:cli', 'boot:cli', 'hello', 'shutdown:cli']);
  });

  test('test client uses HTTP and shuts down the app', () async {
    final app = Application.configure(
      config: AppConfig(maxJsonBodyBytes: 32),
      routes: (router) {
        router.post(
          '/echo',
          (request) async => Response.json(await request.json()),
        );
      },
    );
    final client = await TestClient.start(app);
    addTearDown(client.close);
    final response = await client.request('POST', '/echo', json: {'id': 7});
    expect(response.status, 200);
    expect(response.json(), {'id': 7});
    final large = await client.request(
      'POST',
      '/echo',
      json: {'message': List.filled(100, 'a').join()},
    );
    expect(large.status, 413);
  });
}
