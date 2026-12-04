import 'dart:async';

import '../http.dart';
import '../router.dart';
import 'tokens.dart';

/// Request-scoped, opaque bearer guard. Multiple Authorization headers and
/// malformed credentials fail closed. No global current-user singleton.
final class BearerAuth {
  const BearerAuth(this.tokens, {required this.activeSubject});
  final TokenService tokens;
  final SubjectValidator activeSubject;

  Middleware get middleware => (request, next) async {
    final header = request.header('authorization');
    final match = header == null
        ? null
        : RegExp(
            r'^Bearer (ld_[A-Za-z0-9_-]{43})$',
            caseSensitive: false,
          ).firstMatch(header);
    final principal = match == null
        ? null
        : await tokens.authenticate(
            match.group(1)!,
            activeSubject: activeSubject,
          );
    if (principal == null) {
      return Response.json({'message': 'Unauthenticated.'}, status: 401)
          .withHeader('www-authenticate', 'Bearer')
          .withHeader('cache-control', 'no-store');
    }
    request.setAttribute<AuthPrincipal>(principal);
    return (await next(request)).withHeader('cache-control', 'no-store');
  };
}

typedef Policy<T> = FutureOr<bool> Function(
  AuthPrincipal principal,
  T resource,
);

abstract final class Gate {
  static AuthPrincipal principal(Request request) {
    final principal = request.attribute<AuthPrincipal>();
    if (principal == null) throw const HttpFailure(401, 'Unauthenticated.');
    return principal;
  }

  /// Token abilities are an upper bound, not a substitute for ownership/RBAC.
  static AuthPrincipal requireAbility(Request request, String ability) {
    final user = principal(request);
    if (!user.can(ability)) throw const HttpFailure(403, 'Forbidden.');
    return user;
  }

  static Future<void> authorize<T>(
    Request request,
    String ability,
    T resource,
    Policy<T> policy,
  ) async {
    final user = requireAbility(request, ability);
    if (!await policy(user, resource))
      throw const HttpFailure(403, 'Forbidden.');
  }

  static Middleware ability(String ability) => (request, next) {
    requireAbility(request, ability);
    return next(request);
  };
}
