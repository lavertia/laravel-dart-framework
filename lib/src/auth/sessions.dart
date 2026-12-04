import 'dart:convert';

import '../http.dart';
import '../router.dart';
import 'identity.dart';
import 'password.dart';
import 'rate_limit.dart';
import 'tokens.dart';

final class SessionConfig {
  SessionConfig(String origin, {bool allowInsecureLoopback = false})
    : origin = Uri.parse(origin) {
    final u = this.origin;
    final loopback = ['127.0.0.1', '::1', 'localhost'].contains(u.host);
    if (!u.hasAuthority ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        u.path.isNotEmpty ||
        u.hasQuery ||
        u.hasFragment ||
        (u.scheme != 'https' &&
            !(allowInsecureLoopback && loopback && u.scheme == 'http'))) {
      throw ArgumentError(
        'Expected HTTPS origin or explicit loopback HTTP development.',
      );
    }
  }
  final Uri origin;
  bool get secure => origin.scheme == 'https';
  String get cookieName => secure ? '__Host-ld_session' : 'ld_session_dev';
  void requireOrigin(Request request) {
    if (request.header('origin') != origin.origin)
      throw const HttpFailure(403, 'Untrusted request origin.');
  }

  String? readCookie(Request request) {
    final header = request.header('cookie');
    if (header == null) return null;
    String? value;
    for (final part in header.split(';')) {
      final index = part.indexOf('=');
      if (index < 0 || part.substring(0, index).trim() != cookieName) continue;
      if (value != null)
        throw const HttpFailure(400, 'Ambiguous session cookie.');
      value = part.substring(index + 1).trim();
    }
    return value;
  }

  String cookie(String value, {required int maxAge}) =>
      cookieName +
      '=' +
      value +
      '; Path=/; HttpOnly; SameSite=Lax; Max-Age=' +
      maxAge.toString() +
      (secure ? '; Secure' : '');
  String clearCookie() => cookie('', maxAge: 0);
}

Future<String> csrfFor(String rawSession) =>
    sha256Hex('laravel-dart/session-csrf/v1:' + rawSession);

final class IdentityGuard {
  const IdentityGuard(this.identity, {this.sessions});
  final IdentityService identity;
  final SessionConfig? sessions;
  CredentialKind get kind =>
      sessions == null ? CredentialKind.bearer : CredentialKind.session;
  String? credential(Request request) {
    if (sessions != null) return sessions!.readCookie(request);
    final header = request.header('authorization');
    return header == null
        ? null
        : RegExp(
            r'^Bearer (ld_[A-Za-z0-9_-]{43})$',
            caseSensitive: false,
          ).firstMatch(header)?.group(1);
  }

  Middleware get middleware => (request, next) async {
    final raw = credential(request);
    final authenticated = raw == null
        ? null
        : await identity.authenticate(raw, kind);
    if (authenticated == null)
      return Response.json({'message': 'Unauthenticated.'}, status: 401)
          .withHeader('cache-control', 'no-store')
          .withHeader(
            'www-authenticate',
            sessions == null ? 'Bearer' : 'Session',
          );
    if (sessions != null &&
        !['GET', 'HEAD', 'OPTIONS'].contains(request.method)) {
      sessions!.requireOrigin(request);
      final csrf = request.header('x-csrf-token');
      if (csrf == null ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(csrf) ||
          !constantTimeEquals(
            utf8.encode(csrf),
            utf8.encode(await csrfFor(raw!)),
          )) {
        throw const HttpFailure(403, 'Invalid CSRF token.');
      }
    }
    request.setAttribute<AuthPrincipal>(authenticated.principal);
    request.setAttribute<UserAccount>(authenticated.account);
    return (await next(request)).withHeader('cache-control', 'no-store');
  };
}
