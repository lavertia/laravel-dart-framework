import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'HTTP admission cap, request IDs, status metrics and sanitized log events',
    () async {
      final events = <RequestEvent>[];
      final runtime = HttpRuntime(
        maxConcurrentRequests: 1,
        onRequest: events.add,
      );
      final entered = Completer<void>(), release = Completer<void>();
      final app = Application.configure(
        runtime: runtime,
        routes: (r) {
          r.get('/hold', (request) async {
            entered.complete();
            await release.future;
            return Response.json({'id': request.attribute<RequestId>()!.value});
          });
          r.get('/failure', (_) => throw const HttpFailure(403, 'Forbidden.'));
        },
      );
      final client = await TestClient.start(app);
      addTearDown(client.close);
      final hold = client.request(
        'GET',
        '/hold?secret=never-log-this',
        headers: {'x-request-id': 'spoofed'},
      );
      await entered.future;
      final denied = await client.request('GET', '/hold');
      expect(denied.status, 503);
      expect(denied.headers['retry-after'], ['1']);
      release.complete();
      final ok = await hold;
      final id = (ok.json() as Map)['id'];
      expect(id, matches(RegExp(r'^[a-f0-9]{32}$')));
      expect(ok.headers['x-request-id'], [id]);
      expect(id, isNot('spoofed'));
      final forbidden = await client.request('GET', '/failure');
      expect(forbidden.status, 403);
      expect(forbidden.headers['x-request-id'], isNotEmpty);
      for (var i = 0; i < 50 && runtime.snapshot()['active'] != 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(runtime.snapshot()['requests'], 3);
      expect(runtime.snapshot()['active'], 0);
      expect(runtime.snapshot()['overloaded'], 1);
      expect(runtime.snapshot()['statuses'], {
        'aborted': 0,
        '1xx': 0,
        '2xx': 1,
        '3xx': 0,
        '4xx': 1,
        '5xx': 1,
      });
      expect(
        jsonEncode(events.map((e) => e.toJson()).toList()),
        isNot(contains('never-log-this')),
      );
    },
  );

  test('absolute JSON body read deadline closes slow partial request', () async {
    final deadline = Completer<int>();
    final runtime = HttpRuntime(bodyTimeout: const Duration(milliseconds: 100));
    final app = Application.configure(
      runtime: runtime,
      routes: (r) {
        r.post('/json', (request) async {
          try {
            return Response.json(await request.json());
          } on HttpFailure catch (error) {
            deadline.complete(error.status);
            rethrow;
          }
        });
      },
    );
    final server = await app.serve(port: 0);
    addTearDown(() => app.shutdown(force: true));
    final socket = await Socket.connect('127.0.0.1', server.port);
    addTearDown(socket.destroy);
    final response = utf8.decoder.bind(socket).join();
    socket.write(
      'POST /json HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: 100\r\n\r\n{',
    );
    await socket.flush();
    expect(await deadline.future.timeout(const Duration(seconds: 4)), 408);
    final wire = await response.timeout(const Duration(seconds: 4));
    // dart:io may close an incomplete request before writing an HTTP response.
    expect(wire.isEmpty || wire.contains('408'), isTrue);
    for (var i = 0; i < 50 && runtime.snapshot()['active'] != 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(runtime.snapshot()['active'], 0);
  });
}
