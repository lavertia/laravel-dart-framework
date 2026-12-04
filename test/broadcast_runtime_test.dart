import 'dart:async';
import 'dart:io';

import 'package:laravel_dart_framework/broadcast.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:test/test.dart';

void main() {
  test(
    'overlapping broadcast closes busy peer with a valid private code',
    () async {
      const origin = 'https://app.example.test';
      final hub = BroadcastHub(origin);
      final authorizing = Completer<void>(), release = Completer<void>();
      var calls = 0;
      Future<bool> authorize() async {
        calls++;
        if (calls > 1) {
          authorizing.complete();
          await release.future;
        }
        return true;
      }

      final app = Application.configure(
        providers: [BroadcastServiceProvider(hub)],
        routes: (router) {
          router.get(
            '/ws',
            (request) => hub.join(request, 'user:1', authorize: authorize),
          );
        },
      );
      final server = await app.serve(port: 0);
      addTearDown(app.shutdown);
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${server.port}/ws',
        headers: {'origin': origin},
      );
      final closed = socket.drain<void>();
      final first = hub.publish('user:1', 'message', {'id': 1});
      await authorizing.future;
      expect(await hub.publish('user:1', 'message', {'id': 2}), 0);
      await closed.timeout(const Duration(seconds: 3));
      expect(socket.closeCode, 4001);
      expect(hub.connections, 0);
      release.complete();
      expect(await first, 0);
    },
  );
}
