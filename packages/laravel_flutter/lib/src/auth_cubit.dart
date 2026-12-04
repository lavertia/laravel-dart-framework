import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:laravel_client/laravel_client.dart';

import 'token_storage.dart';

enum LaravelAuthStatus {
  initial,
  restoring,
  anonymous,
  authenticating,
  authenticated,
  signingOut,
}

enum LaravelFailureKind {
  unauthorized,
  forbidden,
  validation,
  conflict,
  notFound,
  rateLimited,
  network,
  storage,
  server,
}

/// UI-safe failure categories. Raw responses, passwords and tokens never enter state.
final class LaravelFailure {
  const LaravelFailure(
    this.kind, {
    this.retryAfterSeconds,
    this.localLogoutOnly = false,
    this.sessionStorageUncertain = false,
  });
  final LaravelFailureKind kind;
  final int? retryAfterSeconds;
  final bool localLogoutOnly;
  final bool sessionStorageUncertain;

  factory LaravelFailure.from(Object error, {bool localLogoutOnly = false}) {
    final kind = switch (error) {
      ApiUnauthorizedException() => LaravelFailureKind.unauthorized,
      ApiForbiddenException() => LaravelFailureKind.forbidden,
      ApiValidationException() => LaravelFailureKind.validation,
      ApiConflictException() => LaravelFailureKind.conflict,
      ApiNotFoundException() => LaravelFailureKind.notFound,
      ApiRateLimitException() => LaravelFailureKind.rateLimited,
      ApiTransportException() => LaravelFailureKind.network,
      FlutterTokenStorageException() ||
      ApiStorageException() => LaravelFailureKind.storage,
      ApiSessionChangedException() => LaravelFailureKind.unauthorized,
      _ => LaravelFailureKind.server,
    };
    return LaravelFailure(
      kind,
      retryAfterSeconds: error is ApiRateLimitException
          ? error.retryAfterSeconds
          : null,
      localLogoutOnly: localLogoutOnly && kind != LaravelFailureKind.storage,
      sessionStorageUncertain:
          localLogoutOnly && kind == LaravelFailureKind.storage,
    );
  }

  @override
  String toString() => 'LaravelFailure($kind)';
}

final class LaravelAuthState {
  const LaravelAuthState({
    required this.status,
    this.session,
    this.failure,
    this.isLoginFailure = false,
  });
  final LaravelAuthStatus status;
  final AuthSession? session;
  final LaravelFailure? failure;
  final bool isLoginFailure;
  UserDto? get user => session?.user;
  bool get isBusy =>
      status == LaravelAuthStatus.restoring ||
      status == LaravelAuthStatus.authenticating ||
      status == LaravelAuthStatus.signingOut;
  @override
  String toString() => 'LaravelAuthState($status)';
}

/// Constructor-injected boundary for deterministic Flutter state tests.
abstract interface class LaravelAuthGateway {
  AuthSession? get session;
  Stream<AuthSession?> get sessionChanges;
  Future<AuthSession> login({required String email, required String password});
  Future<AuthSession?> restoreSession();
  Future<void> logout();
  Future<void> clearSession({AuthSession? expectedSession});
}

final class ClientAuthGateway implements LaravelAuthGateway {
  const ClientAuthGateway(this.auth);
  final AuthApi auth;
  @override
  AuthSession? get session => auth.session;
  @override
  Stream<AuthSession?> get sessionChanges => auth.sessionChanges;
  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) => auth.login(email: email, password: password);
  @override
  Future<AuthSession?> restoreSession() => auth.restoreSession();
  @override
  Future<void> logout() => auth.logout();
  @override
  Future<void> clearSession({AuthSession? expectedSession}) =>
      auth.clearSession(expectedSession: expectedSession);
}

/// Flutter auth lifecycle. The client owns bearer credentials and HTTP races.
///
/// The state exposes only the validated user and expiry. No credentials are
/// hydrated, logged, passed to widgets or persisted by the Cubit.
final class LaravelAuthCubit extends Cubit<LaravelAuthState> {
  LaravelAuthCubit(LaravelClient client, {DateTime Function()? clock})
    : this.withGateway(ClientAuthGateway(client.auth), clock: clock);

  LaravelAuthCubit.withGateway(this._auth, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      super(const LaravelAuthState(status: LaravelAuthStatus.initial)) {
    _subscription = _auth.sessionChanges.listen(_sessionChanged);
  }

  final LaravelAuthGateway _auth;
  final DateTime Function() _clock;
  late final StreamSubscription<AuthSession?> _subscription;
  Timer? _expiryTimer;
  int _operation = 0;

  Future<void> restore() async {
    if (isClosed || state.isBusy) return;
    final operation = ++_operation;
    _expiryTimer?.cancel();
    emit(const LaravelAuthState(status: LaravelAuthStatus.restoring));
    try {
      final session = await _auth.restoreSession();
      if (_current(operation)) _sessionChanged(session);
    } catch (error) {
      if (_current(operation))
        emit(
          LaravelAuthState(
            status: LaravelAuthStatus.anonymous,
            failure: LaravelFailure.from(error),
          ),
        );
    }
  }

  Future<void> login({required String email, required String password}) async {
    if (isClosed ||
        state.status == LaravelAuthStatus.authenticating ||
        state.status == LaravelAuthStatus.signingOut)
      return;
    final operation = ++_operation;
    _expiryTimer?.cancel();
    emit(const LaravelAuthState(status: LaravelAuthStatus.authenticating));
    try {
      final session = await _auth.login(
        email: email.trim(),
        password: password,
      );
      if (_current(operation)) _sessionChanged(session);
    } catch (error) {
      if (_current(operation))
        emit(
          LaravelAuthState(
            status: LaravelAuthStatus.anonymous,
            failure: LaravelFailure.from(error),
            isLoginFailure: true,
          ),
        );
    }
  }

  Future<void> logout() async {
    if (isClosed || state.status == LaravelAuthStatus.signingOut) return;
    final operation = ++_operation;
    _expiryTimer?.cancel();
    emit(const LaravelAuthState(status: LaravelAuthStatus.signingOut));
    try {
      await _auth.logout();
      if (_current(operation))
        emit(const LaravelAuthState(status: LaravelAuthStatus.anonymous));
    } catch (error) {
      if (_current(operation))
        emit(
          LaravelAuthState(
            status: LaravelAuthStatus.anonymous,
            failure: LaravelFailure.from(error, localLogoutOnly: true),
          ),
        );
    }
  }

  /// Call when an app resumes: background timers may have been suspended.
  Future<void> checkExpiry() async {
    final session = _auth.session;
    if (session == null || session.expiresAt.isAfter(_clock())) return;
    await _expire(session);
  }

  bool _current(int operation) => !isClosed && operation == _operation;

  void _sessionChanged(AuthSession? session) {
    if (isClosed) return;
    _expiryTimer?.cancel();
    if (session == null) {
      emit(const LaravelAuthState(status: LaravelAuthStatus.anonymous));
      return;
    }
    if (!session.expiresAt.isAfter(_clock())) {
      unawaited(_expire(session));
      return;
    }
    emit(
      LaravelAuthState(
        status: LaravelAuthStatus.authenticated,
        session: session,
      ),
    );
    _scheduleExpiry(session);
  }

  void _scheduleExpiry(AuthSession session) {
    if (isClosed || !identical(_auth.session, session)) return;
    final remaining = session.expiresAt.difference(_clock());
    final delay = remaining > const Duration(days: 1)
        ? const Duration(days: 1)
        : remaining;
    _expiryTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      if (isClosed || !identical(_auth.session, session)) return;
      if (session.expiresAt.isAfter(_clock())) {
        _scheduleExpiry(session);
      } else {
        unawaited(_expire(session));
      }
    });
  }

  Future<void> _expire(AuthSession session) async {
    if (isClosed || !identical(_auth.session, session)) return;
    final operation = ++_operation;
    _expiryTimer?.cancel();
    try {
      await _auth.clearSession(expectedSession: session);
      if (_current(operation) && _auth.session == null) {
        emit(
          const LaravelAuthState(
            status: LaravelAuthStatus.anonymous,
            failure: LaravelFailure(LaravelFailureKind.unauthorized),
          ),
        );
      }
    } catch (error) {
      if (_current(operation))
        emit(
          LaravelAuthState(
            status: LaravelAuthStatus.anonymous,
            failure: LaravelFailure.from(error),
          ),
        );
    }
  }

  @override
  Future<void> close() async {
    ++_operation;
    _expiryTimer?.cancel();
    await _subscription.cancel();
    return super.close();
  }
}

/// Attach lifecycle expiry checks without placing networking inside page widgets.
final class LaravelAuthLifecycle extends StatefulWidget {
  const LaravelAuthLifecycle({
    required this.auth,
    required this.child,
    super.key,
  });
  final LaravelAuthCubit auth;
  final Widget child;
  @override
  State<LaravelAuthLifecycle> createState() => _LaravelAuthLifecycleState();
}

final class _LaravelAuthLifecycleState extends State<LaravelAuthLifecycle>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed)
      unawaited(widget.auth.checkExpiry());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
