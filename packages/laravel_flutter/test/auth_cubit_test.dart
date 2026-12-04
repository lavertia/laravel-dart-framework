import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:laravel_flutter/laravel_flutter.dart';

AuthSession session(int id, DateTime expiresAt) => AuthSession(
  user: UserDto(
    id: id,
    email: 'user$id@example.test',
    role: 'admin',
    emailVerified: true,
  ),
  expiresAt: expiresAt,
);

final class FakeAuthGateway implements LaravelAuthGateway {
  final _changes = StreamController<AuthSession?>.broadcast(sync: true);
  AuthSession? _session;
  Future<AuthSession?>? restoreResult;
  Future<AuthSession>? loginResult;
  Future<void>? clearBarrier;
  Object? logoutError;
  int loginCalls = 0;
  int _epoch = 0;
  AuthSession? expectedClearSession;
  @override
  AuthSession? get session => _session;
  @override
  Stream<AuthSession?> get sessionChanges => _changes.stream;
  void setSession(AuthSession? value) {
    _session = value;
    _changes.add(value);
  }

  @override
  Future<AuthSession?> restoreSession() =>
      restoreResult ?? Future.value(_session);
  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    loginCalls++;
    final epoch = ++_epoch;
    final result = await loginResult!;
    if (epoch == _epoch) setSession(result);
    return result;
  }

  @override
  Future<void> logout() async {
    ++_epoch;
    setSession(null);
    if (logoutError case final error?) throw error;
  }

  @override
  Future<void> clearSession({AuthSession? expectedSession}) async {
    expectedClearSession = expectedSession;
    await clearBarrier;
    if (expectedSession == null || identical(expectedSession, _session))
      setSession(null);
  }

  Future<void> close() => _changes.close();
}

void main() {
  test('a late restore cannot replace a newer successful login', () async {
    final gateway = FakeAuthGateway();
    final restore = Completer<AuthSession?>();
    gateway.restoreResult = restore.future;
    final current = session(2, DateTime.now().add(const Duration(hours: 1)));
    gateway.loginResult = Future.value(current);
    final cubit = LaravelAuthCubit.withGateway(gateway);
    addTearDown(() async {
      await cubit.close();
      await gateway.close();
    });
    final pending = cubit.restore();
    await cubit.login(email: 'new@example.test', password: 'never-in-state');
    restore.complete(null);
    await pending;
    expect(cubit.state.status, LaravelAuthStatus.authenticated);
    expect(cubit.state.user?.id, 2);
    expect(cubit.state.toString(), isNot(contains('never-in-state')));
  });

  test(
    'duplicate login is disabled and logout wins over pending login',
    () async {
      final gateway = FakeAuthGateway();
      final login = Completer<AuthSession>();
      gateway.loginResult = login.future;
      final cubit = LaravelAuthCubit.withGateway(gateway);
      addTearDown(() async {
        await cubit.close();
        await gateway.close();
      });
      final pending = cubit.login(
        email: 'user@example.test',
        password: 'password',
      );
      await cubit.login(email: 'user@example.test', password: 'password');
      expect(gateway.loginCalls, 1);
      await cubit.logout();
      login.complete(session(1, DateTime.now().add(const Duration(hours: 1))));
      await pending;
      expect(cubit.state.status, LaravelAuthStatus.anonymous);
      expect(cubit.state.session, isNull);
    },
  );

  test('server session invalidation removes user state immediately', () async {
    final gateway = FakeAuthGateway();
    final cubit = LaravelAuthCubit.withGateway(gateway);
    addTearDown(() async {
      await cubit.close();
      await gateway.close();
    });
    gateway.setSession(
      session(1, DateTime.now().add(const Duration(hours: 1))),
    );
    expect(cubit.state.status, LaravelAuthStatus.authenticated);
    gateway.setSession(null);
    expect(cubit.state.status, LaravelAuthStatus.anonymous);
    expect(cubit.state.user, isNull);
  });

  test(
    'expiry clears only its captured session and cannot erase a new login',
    () async {
      var now = DateTime.utc(2030);
      final gateway = FakeAuthGateway();
      final expired = session(1, now.add(const Duration(seconds: 1)));
      final cubit = LaravelAuthCubit.withGateway(gateway, clock: () => now);
      addTearDown(() async {
        await cubit.close();
        await gateway.close();
      });
      gateway.setSession(expired);
      now = now.add(const Duration(seconds: 2));
      final clear = Completer<void>();
      gateway.clearBarrier = clear.future;
      final pending = cubit.checkExpiry();
      final fresh = session(2, now.add(const Duration(hours: 1)));
      gateway.loginResult = Future.value(fresh);
      await cubit.login(email: 'new@example.test', password: 'password');
      clear.complete();
      await pending;
      expect(identical(gateway.expectedClearSession, expired), isTrue);
      expect(cubit.state.user?.id, 2);
      expect(identical(gateway.session, fresh), isTrue);
    },
  );

  test(
    'resume expiry signs out with a recoverable unauthorized state',
    () async {
      var now = DateTime.utc(2030);
      final gateway = FakeAuthGateway();
      final cubit = LaravelAuthCubit.withGateway(gateway, clock: () => now);
      addTearDown(() async {
        await cubit.close();
        await gateway.close();
      });
      gateway.setSession(session(1, now.add(const Duration(seconds: 1))));
      now = now.add(const Duration(minutes: 1));
      await cubit.checkExpiry();
      expect(cubit.state.status, LaravelAuthStatus.anonymous);
      expect(cubit.state.failure?.kind, LaravelFailureKind.unauthorized);
    },
  );

  test(
    'logout reports unconfirmed remote revocation without restoring user data',
    () async {
      final gateway = FakeAuthGateway()
        ..logoutError = const ApiTransportException(
          ApiTransportFailure.timeout,
        );
      final cubit = LaravelAuthCubit.withGateway(gateway);
      addTearDown(() async {
        await cubit.close();
        await gateway.close();
      });
      gateway.setSession(
        session(1, DateTime.now().add(const Duration(hours: 1))),
      );
      await cubit.logout();
      expect(cubit.state.session, isNull);
      expect(cubit.state.failure?.localLogoutOnly, isTrue);
    },
  );

  test(
    'failed storage deletion never claims device sign-out is complete',
    () async {
      final gateway = FakeAuthGateway()
        ..logoutError = const ApiStorageException();
      final cubit = LaravelAuthCubit.withGateway(gateway);
      addTearDown(() async {
        await cubit.close();
        await gateway.close();
      });
      gateway.setSession(
        session(1, DateTime.now().add(const Duration(hours: 1))),
      );
      await cubit.logout();
      expect(cubit.state.session, isNull);
      expect(cubit.state.failure?.localLogoutOnly, isFalse);
      expect(cubit.state.failure?.sessionStorageUncertain, isTrue);
    },
  );

  test(
    'storage failures are typed and late completion after disposal is ignored',
    () async {
      final gateway = FakeAuthGateway()
        ..restoreResult = Future.error(const ApiStorageException());
      final cubit = LaravelAuthCubit.withGateway(gateway);
      await cubit.restore();
      expect(cubit.state.failure?.kind, LaravelFailureKind.storage);
      final login = Completer<AuthSession>();
      gateway.loginResult = login.future;
      final pending = cubit.login(
        email: 'user@example.test',
        password: 'not-logged',
      );
      await cubit.close();
      login.complete(session(1, DateTime.now().add(const Duration(hours: 1))));
      await pending;
      await gateway.close();
    },
  );
}
