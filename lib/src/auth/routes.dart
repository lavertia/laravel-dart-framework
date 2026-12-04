import '../http.dart';
import '../router.dart';
import 'authorization.dart';
import 'identity.dart';
import 'sessions.dart';
import 'tokens.dart';

final class IdentityRoutes {
  const IdentityRoutes(this.identity, {this.sessions});
  final IdentityService identity;
  final SessionConfig? sessions;
  String _field(Map<String, Object?> body, String name, {int max = 1024}) {
    final value = body[name];
    if (value is! String || value.isEmpty || value.length > max)
      throw HttpFailure(422, 'Invalid ' + name + '.');
    return value;
  }

  Response _response(Object? data, {int status = 200}) => Response.json(
    data,
    status: status,
  ).withHeader('cache-control', 'no-store');
  Response _accepted() => _response({
    'message': 'If eligible, instructions will be sent.',
  }, status: 202);

  void register(Router router) {
    if (identity.delivery != null) {
      router.post('/register', (req) async {
        final b = await req.json();
        await identity.register(
          _field(b, 'email', max: 191),
          _field(b, 'password'),
          peer: req.peerAddress,
        );
        return _accepted();
      });
      for (final entry in {
        '/verification/resend': IdentityPurpose.verify,
        '/password/forgot': IdentityPurpose.reset,
      }.entries) {
        router.post(entry.key, (req) async {
          final b = await req.json();
          await identity.requestChallenge(
            _field(b, 'email', max: 191),
            entry.value,
            peer: req.peerAddress,
          );
          return _accepted();
        });
      }
    }
    router.post('/verify', (req) async {
      final b = await req.json();
      if (!await identity.verifyEmail(
        _field(b, 'token', max: 64),
        _field(b, 'password'),
        peer: req.peerAddress,
      ))
        throw const HttpFailure(422, 'Invalid or expired proof.');
      return _response(null, status: 204);
    });
    router.post('/password/reset', (req) async {
      final b = await req.json();
      if (!await identity.resetPassword(
        _field(b, 'token', max: 64),
        _field(b, 'password'),
        peer: req.peerAddress,
      ))
        throw const HttpFailure(422, 'Invalid or expired proof.');
      return _response(null, status: 204);
    });
    router.post('/login', (req) async {
      final b = await req.json();
      final grant = await identity.login(
        _field(b, 'email', max: 191),
        _field(b, 'password'),
        peer: req.peerAddress,
      );
      return _response({
        'user': grant.account.toJson(),
        'token': grant.token.plaintext,
        'expires_at': grant.token.expiresAt.toIso8601String(),
      });
    });
    _protected(router, IdentityGuard(identity));
    final config = sessions;
    if (config != null) {
      final guard = IdentityGuard(identity, sessions: config);
      router.group('/session', (r) {
        r.post('/login', (req) async {
          config.requireOrigin(req);
          final b = await req.json();
          final grant = await identity.login(
            _field(b, 'email', max: 191),
            _field(b, 'password'),
            peer: req.peerAddress,
            kind: CredentialKind.session,
          );
          final previous = guard.credential(req);
          if (previous != null)
            await identity.revoke(previous, CredentialKind.session);
          return _response({
            'user': grant.account.toJson(),
            'csrf_token': await csrfFor(grant.token.plaintext),
          }).withHeader(
            'set-cookie',
            config.cookie(grant.token.plaintext, maxAge: 28800),
          );
        });
        _protected(r, guard);
      });
    }
  }

  void _protected(Router router, IdentityGuard guard) {
    final config = guard.sessions;
    router.get(
      '/me',
      (req) async => _response({
        'user': req.attribute<UserAccount>()!.toJson(),
        if (config != null) 'csrf_token': await csrfFor(guard.credential(req)!),
      }),
      middleware: [guard.middleware],
    );
    router.post('/logout', (req) async {
      await identity.revoke(guard.credential(req)!, guard.kind);
      final response = _response(null, status: 204);
      return config == null
          ? response
          : response.withHeader('set-cookie', config.clearCookie());
    }, middleware: [guard.middleware]);
    router.post('/password/change', (req) async {
      final b = await req.json();
      await identity.changePassword(
        Gate.principal(req).subject,
        _field(b, 'current_password'),
        _field(b, 'password'),
        peer: req.peerAddress,
      );
      final response = _response(null, status: 204);
      return config == null
          ? response
          : response.withHeader('set-cookie', config.clearCookie());
    }, middleware: [guard.middleware]);
  }
}
