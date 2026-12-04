import 'dart:convert';
import 'dart:io';

import 'package:laravel_dart_framework/laravel.dart';
import 'package:test/test.dart';

void main() {
  test('container lifecycle and cycle protection', () {
    final container = Container();
    container.singleton<Object>((_) => Object());
    expect(
      identical(container.make<Object>(), container.make<Object>()),
      isTrue,
    );
    expect(() => container.bind<Object>((_) => Object()), throwsStateError);
    container.bind<List<int>>((_) => <int>[]);
    expect(
      identical(container.make<List<int>>(), container.make<List<int>>()),
      isFalse,
    );
    container.bind<String>((c) => c.make<String>());
    expect(() => container.make<String>(), throwsStateError);
  });

  test('duplicate route shapes are rejected', () {
    expect(
      () => Application.configure(
        routes: (router) {
          router.get('/users/{id}', (_) => Response.text('a'));
          router.get('/users/{name}', (_) => Response.text('b'));
        },
      ),
      throwsStateError,
    );
  });

  group('HTTP integration', () {
    late HttpServer server;
    late HttpClient client;
    setUp(() async {
      final app = Application.configure(
        maxJsonBodyBytes: 128,
        routes: (router) {
          router.get('/up', (_) => Response.json({'status': 'ok'}));
          router.get('/fail', (_) => throw StateError('private diagnostic'));
          router.group(
            '/api',
            (routes) {
              routes.get(
                '/users/{id}',
                (r) => Response.json({'id': r.params['id']}),
              );
              routes.get('/users/me', (_) => Response.json({'self': true}));
              routes.post('/users', (r) async {
                final input = Input(await r.json());
                final name = input.string('name', min: 2);
                final age = input.integer('age', min: 18);
                input.validate();
                return Response.json({'name': name, 'age': age}, status: 201);
              });
            },
            middleware: [
              (r, next) async => (await next(r)).withHeader('x-group', 'api'),
            ],
          );
        },
      );
      server = await app.serve(port: 0);
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });

    Future<({int status, String body, HttpHeaders headers})> send(
      String method,
      String path, {
      String? body,
      bool json = true,
    }) async {
      final request = await client.openUrl(
        method,
        Uri.http('127.0.0.1:' + server.port.toString(), path),
      );
      if (body != null) {
        if (json) request.headers.contentType = ContentType.json;
        request.write(body);
      }
      final response = await request.close();
      return (
        status: response.statusCode,
        body: await utf8.decoder.bind(response).join(),
        headers: response.headers,
      );
    }

    test('routing, middleware, precedence and method semantics', () async {
      expect((await send('GET', '/up')).status, 200);
      final user = await send('GET', '/api/users/7');
      expect(jsonDecode(user.body), {'id': '7'});
      expect(user.headers.value('x-group'), 'api');
      expect(jsonDecode((await send('GET', '/api/users/me')).body), {
        'self': true,
      });
      expect((await send('GET', '/missing')).status, 404);
      final invalidMethod = await send('PUT', '/up');
      expect(invalidMethod.status, 405);
      expect(invalidMethod.headers.value('allow'), 'GET, HEAD');
      final head = await send('HEAD', '/up');
      expect(head.status, 200);
      expect(head.body, isEmpty);
    });

    test('validation and body errors', () async {
      expect(
        (await send(
          'POST',
          '/api/users',
          body: '{"name":"Test","age":22}',
        )).status,
        201,
      );
      expect(
        (await send('POST', '/api/users', body: '{"name":"","age":5}')).status,
        422,
      );
      expect((await send('POST', '/api/users', body: '{')).status, 400);
      expect(
        (await send('POST', '/api/users', body: '{}', json: false)).status,
        415,
      );
      expect(
        (await send(
          'POST',
          '/api/users',
          body: jsonEncode({'name': List.filled(200, 'x').join()}),
        )).status,
        413,
      );
    });

    test('internal errors do not expose exception contents', () async {
      final response = await send('GET', '/fail');
      expect(response.status, 500);
      expect(response.body, isNot(contains('private diagnostic')));
    });
  });
}
