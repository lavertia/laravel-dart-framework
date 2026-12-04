import 'dart:async';

import 'package:laravel_client/laravel_client.dart';
import 'package:test/test.dart';

import 'support.dart';

Future<void> loginFirst(
  LaravelClient client,
  ControlledTransport transport,
) async {
  final login = client.auth.login(email: 'a@example.test', password: 'secret');
  await transport.waitFor(1);
  transport.responses[0].complete(loginResponse());
  await login;
}

void main() {
  test(
    'an old request 401 cannot remove a newer login or stored token',
    () async {
      final transport = ControlledTransport();
      final store = MemoryTokenStore();
      final client = fakeClient(transport, store: store);
      addTearDown(client.close);
      await loginFirst(client, transport);
      final oldRequest = client.products.find(1);
      final oldChecked = expectLater(
        oldRequest,
        throwsA(isA<ApiUnauthorizedException>()),
      );
      await transport.waitFor(2);
      final nextLogin = client.auth.login(
        email: 'b@example.test',
        password: 'new-secret',
      );
      await transport.waitFor(3);
      transport.responses[2].complete(loginResponse(second: true));
      await nextLogin;
      transport.responses[1].complete(jsonResponse({}, status: 401));
      await oldChecked;
      expect(client.auth.session!.user.id, 2);
      expect((await store.read())!.value, tokenB);
    },
  );
  test(
    'stale success cannot expose data from an earlier authenticated session',
    () async {
      final transport = ControlledTransport();
      final client = fakeClient(transport);
      addTearDown(client.close);
      await loginFirst(client, transport);
      final old = expectLater(
        client.products.find(1),
        throwsA(isA<ApiSessionChangedException>()),
      );
      await transport.waitFor(2);
      final next = client.auth.login(
        email: 'b@example.test',
        password: 'new-secret',
      );
      await transport.waitFor(3);
      transport.responses[2].complete(loginResponse(second: true));
      await next;
      transport.responses[1].complete(jsonResponse(product));
      await old;
      expect(client.auth.session!.user.id, 2);
    },
  );
  test(
    'overlapping logins commit only the latest requested identity',
    () async {
      final transport = ControlledTransport();
      final store = MemoryTokenStore();
      final client = fakeClient(transport, store: store);
      addTearDown(client.close);
      final first = expectLater(
        client.auth.login(email: 'a@example.test', password: 'first'),
        throwsA(isA<ApiSessionChangedException>()),
      );
      final second = client.auth.login(
        email: 'b@example.test',
        password: 'second',
      );
      await transport.waitFor(2);
      transport.responses[1].complete(loginResponse(second: true));
      await second;
      transport.responses[0].complete(loginResponse());
      await first;
      expect(client.auth.session!.user.id, 2);
      expect((await store.read())!.value, tokenB);
    },
  );
  test(
    'clearing a session invalidates a pending login before persistence',
    () async {
      final transport = ControlledTransport();
      final store = MemoryTokenStore();
      final client = fakeClient(transport, store: store);
      addTearDown(client.close);
      final pending = expectLater(
        client.auth.login(email: 'a@example.test', password: 'secret'),
        throwsA(isA<ApiSessionChangedException>()),
      );
      await transport.waitFor(1);
      await client.auth.clearSession();
      transport.responses[0].complete(loginResponse());
      await pending;
      expect(client.auth.session, isNull);
      expect(await store.read(), isNull);
    },
  );
  test(
    'logout revokes the captured credential and preserves a racing new login',
    () async {
      final transport = ControlledTransport();
      final store = MemoryTokenStore();
      final client = fakeClient(transport, store: store);
      addTearDown(client.close);
      await loginFirst(client, transport);
      final logout = client.auth.logout();
      await transport.waitFor(2);
      expect(client.auth.session, isNull);
      expect(transport.requests[1].headers['authorization'], 'Bearer $tokenA');
      final next = client.auth.login(
        email: 'b@example.test',
        password: 'new-secret',
      );
      await transport.waitFor(3);
      transport.responses[2].complete(loginResponse(second: true));
      await next;
      transport.responses[1].complete(jsonResponse({}, status: 401));
      await logout;
      expect(client.auth.session!.user.id, 2);
      expect((await store.read())!.value, tokenB);
    },
  );
  test('stale expiry callback cannot clear the current session', () async {
    var second = false;
    final transport = FakeTransport((_) => loginResponse(second: second));
    final client = fakeClient(transport);
    addTearDown(client.close);
    final old = await client.auth.login(
      email: 'a@example.test',
      password: 'secret',
    );
    second = true;
    final next = await client.auth.login(
      email: 'b@example.test',
      password: 'new-secret',
    );
    await client.auth.clearSession(expectedSession: old);
    expect(identical(client.auth.session, next), isTrue);
    await client.auth.clearSession(expectedSession: next);
    expect(client.auth.session, isNull);
  });
  test('successful password change clears the revoked credential', () async {
    final transport = FakeTransport(
      (request) => request.uri.path.endsWith('/login')
          ? loginResponse()
          : jsonResponse(null, status: 204),
    );
    final store = MemoryTokenStore();
    final client = fakeClient(transport, store: store);
    addTearDown(client.close);
    await client.auth.login(email: 'a@example.test', password: 'secret');
    await client.auth.changePassword(
      currentPassword: 'secret',
      password: 'new-secret',
    );
    expect(client.auth.session, isNull);
    expect(await store.read(), isNull);
  });
  test('storage read/write failures are sanitized and fail closed', () async {
    for (final store in [
      FailingStore(failRead: true),
      FailingStore(failWrite: true),
    ]) {
      final client = fakeClient(
        FakeTransport((_) => loginResponse()),
        store: store,
      );
      try {
        if (store.failRead) {
          await client.auth.restoreSession();
        } else {
          await client.auth.login(email: 'a@example.test', password: 'secret');
        }
        fail('Expected storage failure');
      } on ApiStorageException catch (error) {
        expect(error.toString(), isNot(contains(tokenA)));
      }
      expect(client.auth.session, isNull);
      await expectLater(client.auth.me(), throwsA(isA<ApiStorageException>()));
      await expectLater(
        client.auth.login(email: 'a@example.test', password: 'secret'),
        throwsA(isA<ApiStorageException>()),
      );
      await client.close();
    }
  });
  test('storage deletion failure still attempts revoke and remains a storage failure', () async {
    final store = FailingStore(failClear: true);
    final transport = FakeTransport(
      (request) => request.uri.path.endsWith('/login')
          ? loginResponse()
          : jsonResponse(null, status: 204),
    );
    final client = fakeClient(transport, store: store);
    addTearDown(client.close);
    await client.auth.login(email: 'a@example.test', password: 'secret');
    await expectLater(
      client.auth.logout(),
      throwsA(isA<ApiStorageException>()),
    );
    expect(client.auth.session, isNull);
    expect(store.value, isNotNull);
    expect(transport.requests.last.uri.path, '/api/identity/logout');
    expect(transport.requests.last.headers['authorization'], 'Bearer $tokenA');
  });
  test(
    'storage timeout cannot allow its late write to restore authentication',
    () async {
      final store = SlowStore();
      final client = fakeClient(
        FakeTransport((_) => loginResponse()),
        store: store,
        storageTimeout: const Duration(milliseconds: 50),
      );
      addTearDown(client.close);
      await expectLater(
        client.auth.login(email: 'a@example.test', password: 'secret'),
        throwsA(isA<ApiStorageException>()),
      );
      expect(client.auth.session, isNull);
      store.resume.complete();
      await store.cleared.future.timeout(const Duration(seconds: 1));
      expect(store.value, isNull);
      expect(client.auth.session, isNull);
      await expectLater(client.auth.me(), throwsA(isA<ApiStorageException>()));
    },
  );
  test('storage serialization clears an invalidated write before a later login commits', () async {
    final store = SlowStore();
    var calls = 0;
    final client = fakeClient(
      FakeTransport((_) => loginResponse(second: calls++ > 0)),
      store: store,
    );
    addTearDown(client.close);
    final first = expectLater(
      client.auth.login(email: 'a@example.test', password: 'first'),
      throwsA(isA<ApiSessionChangedException>()),
    );
    await store.started.future;
    final next = client.auth.login(email: 'b@example.test', password: 'second');
    await Future<void>.delayed(Duration.zero);
    store.resume.complete();
    await first;
    final session = await next;
    expect(session.user.id, 2);
    expect(store.value!.value, tokenB);
    expect(client.auth.session!.user.id, 2);
  });
  test(
    'client disposal during storage write cannot repopulate the session',
    () async {
      final store = SlowStore();
      final client = fakeClient(
        FakeTransport((_) => loginResponse()),
        store: store,
      );
      final pending = expectLater(
        client.auth.login(email: 'a@example.test', password: 'secret'),
        throwsA(isA<ApiSessionChangedException>()),
      );
      await store.started.future;
      await client.close();
      store.resume.complete();
      await pending;
      expect(store.value, isNull);
      expect(client.auth.session, isNull);
    },
  );
}

class SlowStore implements TokenStore {
  final started = Completer<void>();
  final resume = Completer<void>();
  final cleared = Completer<void>();
  StoredToken? value;
  @override
  Future<StoredToken?> read() async => value;
  @override
  Future<void> write(StoredToken token) async {
    if (!started.isCompleted) started.complete();
    await resume.future;
    value = token;
  }

  @override
  Future<void> clear() async {
    value = null;
    if (!cleared.isCompleted) cleared.complete();
  }
}
