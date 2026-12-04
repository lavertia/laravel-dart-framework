import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:laravel_dart_framework/auth.dart';
import 'package:laravel_dart_framework/broadcast.dart';
import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/generators.dart';
import 'package:laravel_dart_framework/inertia.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/mail.dart';
import 'package:laravel_dart_framework/storage.dart';
import 'package:laravel_dart_framework/testing.dart';
import 'package:test/test.dart';

DatabaseConnection connect(String driver) {
  final e = Platform.environment;
  if (driver == 'sqlite')
    return SqliteConnection(SqliteConfig(path: ':memory:'));
  if (driver == 'postgres') {
    final config = PostgresConfig.fromEnvironment(Environment.load(path: null));
    if (!config.database.endsWith('_test'))
      throw StateError('Dedicated test DB required.');
    return PostgresConnection(config);
  }
  final name = e['MYSQL_DATABASE']!;
  if (!name.endsWith('_test')) throw StateError('Dedicated test DB required.');
  return MysqlConnection(
    MysqlConfig(
      host: e['MYSQL_HOST']!,
      database: name,
      username: e['MYSQL_USERNAME']!,
      password: e['MYSQL_PASSWORD']!,
      port: int.parse(e['MYSQL_PORT']!),
      tls: true,
      caFile: e['MYSQL_SSL_CA']!,
    ),
  );
}

void main() {
  test('identity mail and channel routing use explicit recipient and never public response', () async {
    final mail = MemoryMailTransport();
    final delivery = IdentityMailer(mail, 'https://app.example.test/identity');
    await delivery.deliver(
      const IdentityNotice(
        'user@example.test',
        IdentityPurpose.reset,
        'test-proof',
      ),
    );
    expect(mail.messages.single.to, 'user@example.test');
    expect(mail.messages.single.subject, 'Reset your password');
    expect(mail.messages.single.text, contains('test-proof'));
    expect(
      () => IdentityMailer(mail, 'http://remote.example.test'),
      throwsArgumentError,
    );
    expect(
      () => MailMessage(
        to: 'user@example.test',
        subject: 'bad\r\nBcc: x',
        text: 'x',
      ),
      throwsArgumentError,
    );
    expect(
      () => SmtpConfig(
        host: 'remote.test',
        from: 'sender@example.test',
        allowInsecureLoopback: true,
      ),
      throwsFormatException,
    );
  });

  for (final driver in ['sqlite', 'postgres', 'mysql']) {
    test(
      driver + ' notification deduplication, recipient scope and read state',
      () async {
        final db = connect(driver);
        await db.execute('DROP TABLE IF EXISTS notifications');
        addTearDown(() async {
          try {
            await db.execute('DROP TABLE IF EXISTS notifications');
          } finally {
            await db.close();
          }
        });
        await const CreateNotifications().up(db);
        final database = DatabaseChannel(() => db);
        final mail = MemoryMailTransport();
        final notice = NotificationMessage(
          recipient: 'user:1',
          email: 'user@example.test',
          id: 'invoice-7',
          title: 'Invoice ready',
          body: 'مرحبا',
        );
        await NotificationService([database, MailChannel(mail)]).send(notice);
        await Future.wait([database.send(notice), database.send(notice)]);
        expect(mail.messages.single.subject, 'Invoice ready');
        expect(await database.unreadCount('user:1'), 1);
        expect(await database.inbox('user:2'), isEmpty);
        expect(await database.markRead('user:2', notice.id), isFalse);
        expect(await database.markRead('user:1', notice.id), isTrue);
        expect(await database.markRead('user:1', notice.id), isFalse);
        expect(await database.inbox('user:1', unreadOnly: true), isEmpty);
        expect((await database.inbox('user:1')).single['body'], 'مرحبا');
      },
      skip:
          driver == 'sqlite' ||
              Platform.environment[driver == 'postgres'
                      ? 'RUN_POSTGRES_TESTS'
                      : 'RUN_MYSQL_TESTS'] ==
                  '1'
          ? false
          : 'Dedicated integration database required.',
    );
  }

  test(
    'SMTP requires trusted STARTTLS; capture test-only delivery',
    () async {
      final e = Platform.environment;
      final transport = SmtpTransport(
        SmtpConfig(
          host: '127.0.0.1',
          port: int.parse(e['MAIL_TEST_PORT']!),
          from: 'sender@example.test',
        ),
      );
      final message = MailMessage(
        to: 'receiver@example.test',
        subject: 'Laravel Dart SMTP integration',
        text: 'Test delivery only.',
      );
      await expectLater(transport.send(message), throwsA(isA<MailFailure>()));
      SecurityContext.defaultContext.setTrustedCertificates(
        e['FULL_STACK_CA']!,
      );
      await transport.send(message);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(
        Uri.parse('http://127.0.0.1:8025/api/v1/messages'),
      )).close();
      final body = await utf8.decoder.bind(response).join();
      expect(response.statusCode, 200);
      expect(body, contains('Laravel Dart SMTP integration'));
    },
    skip: Platform.environment['RUN_MAIL_TESTS'] == '1'
        ? false
        : 'Requires isolated Mailpit TLS.',
  );

  test('Inertia HTML raw-text escaping, partial props, version negotiation, local redirect', () async {
    final inertia = Inertia(
      version: 'v1',
      asset: '/assets/app.js',
      title: '<Laravel>',
    );
    final app = Application.configure(
      routes: (router) {
        router.get(
          '/page',
          (request) => inertia.render(request, 'Dashboard', {
            'unsafe': '</script><script>alert(1)</script>',
            'count': 7,
          }),
        );
        router.post('/save', (_) => inertia.redirect('/page'));
      },
    );
    final client = await TestClient.start(app);
    addTearDown(client.close);
    final html = await client.request('GET', '/page');
    expect(html.status, 200);
    expect(html.headers['vary'], ['X-Inertia']);
    expect(html.body, contains('&lt;Laravel&gt;'));
    expect(html.body, isNot(contains('</script><script>alert(1)')));
    final json = await client.request(
      'GET',
      '/page',
      headers: {
        'x-inertia': 'true',
        'x-inertia-version': 'v1',
        'x-inertia-partial-component': 'Dashboard',
        'x-inertia-partial-data': 'count',
      },
    );
    expect(json.headers['x-inertia'], ['true']);
    expect((json.json() as Map)['props'], {'errors': {}, 'count': 7});
    final stale = await client.request(
      'GET',
      '/page',
      headers: {'x-inertia': 'true', 'x-inertia-version': 'old'},
    );
    expect(stale.status, 409);
    expect(stale.headers['x-inertia-location'], ['/page']);
    expect((await client.request('POST', '/save')).status, 303);
    expect(() => inertia.redirect('//evil.test'), throwsArgumentError);
    expect(() => inertia.redirect(r'/\evil.test'), throwsArgumentError);
  });

  test(
    'WebSocket origin, authorization, channel delivery and revalidation',
    () async {
      const origin = 'https://app.example.test';
      final hub = BroadcastHub(origin);
      var allowed = true;
      final app = Application.configure(
        providers: [BroadcastServiceProvider(hub)],
        routes: (router) {
          router.get(
            '/ws',
            (request) => hub.join(request, 'user:1', authorize: () => allowed),
          );
        },
      );
      final server = await app.serve(port: 0);
      addTearDown(() => app.shutdown(force: true));
      final url = 'ws://127.0.0.1:' + server.port.toString() + '/ws';
      await expectLater(
        WebSocket.connect(url, headers: {'origin': 'https://evil.test'}),
        throwsA(isA<WebSocketException>()),
      );
      final socket = await WebSocket.connect(url, headers: {'origin': origin});
      final message = Completer<Object?>(), closed = Completer<void>();
      final sub = socket.listen(
        (data) {
          if (!message.isCompleted) message.complete(data);
        },
        onDone: () {
          if (!closed.isCompleted) closed.complete();
        },
      );
      addTearDown(() async {
        await socket.close();
        await sub.cancel();
      });
      for (var i = 0; i < 50 && hub.connections == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(hub.connections, 1);
      expect(await hub.publish('user:2', 'invoice', {'id': 7}), 0);
      expect(await hub.publish('user:1', 'invoice', {'id': 7}), 1);
      expect(
        jsonDecode(
          (await message.future.timeout(const Duration(seconds: 2))) as String,
        ),
        {
          'event': 'invoice',
          'data': {'id': 7},
        },
      );
      allowed = false;
      expect(await hub.publish('user:1', 'invoice', {'id': 8}), 0);
      await closed.future.timeout(const Duration(seconds: 3));
      expect(hub.connections, 0);
      await expectLater(
        WebSocket.connect(url, headers: {'origin': origin}),
        throwsA(isA<WebSocketException>()),
      );
    },
  );

  test('S3 rejects unsafe endpoint and traversal', () async {
    expect(
      () => S3Config(
        endpoint: 'http://remote.example.test',
        bucket: 'private-test',
        region: 'us-east-1',
        accessKey: 'test',
        secretKey: 'test',
        allowInsecureLoopback: true,
      ),
      throwsFormatException,
    );
    final disk = S3Disk(
      S3Config(
        endpoint: 'http://127.0.0.1:9000',
        bucket: 'private-test',
        region: 'us-east-1',
        accessKey: 'test',
        secretKey: 'test',
        allowInsecureLoopback: true,
      ),
    );
    await expectLater(disk.get('../escape'), throwsArgumentError);
  });

  test(
    'real private S3-compatible TLS bucket: signed put/get/head/delete',
    () async {
      final e = Platform.environment;
      SecurityContext.defaultContext.setTrustedCertificates(
        e['FULL_STACK_CA']!,
      );
      final disk = S3Disk(
        S3Config.fromEnvironment(Environment.load(path: null)),
      );
      final key =
          'test/' + DateTime.now().microsecondsSinceEpoch.toString() + '.bin';
      expect(await disk.get(key), isNull);
      await disk.put(key, [0, 255, 12, 7]);
      expect(await disk.exists(key), isTrue);
      expect(await disk.get(key), [0, 255, 12, 7]);
      expect(await disk.delete(key), isTrue);
      expect(await disk.exists(key), isFalse);
      expect(await disk.delete(key), isFalse);
    },
    skip: Platform.environment['RUN_S3_TESTS'] == '1'
        ? false
        : 'Requires dedicated S3-compatible TLS bucket.',
  );

  test(
    'advanced code generators never overwrite or accept arbitrary paths',
    () async {
      final root = await Directory.systemTemp.createTemp('ld-generators-');
      addTearDown(() => root.delete(recursive: true));
      Future<int> run(List<String> args) => Console(
        Application.configure(routes: (_) {}),
        commands: GeneratorCommands(root: root).commands,
        write: (_) {},
        error: (_) {},
      ).run(args);
      for (final kind in [
        'controller',
        'middleware',
        'job',
        'listener',
        'provider',
      ]) {
        expect(await run(['make:' + kind, 'Example']), 0);
        expect(await run(['make:' + kind, 'Example']), 1);
        expect(await run(['make:' + kind, '../Escape']), 2);
      }
      final generated = await root
          .list(recursive: true)
          .where((e) => e is File)
          .toList();
      expect(generated.length, 5);
    },
  );
}
