import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../database/connection.dart';
import '../database/casts.dart';
import '../database/query.dart';
import '../database/schema.dart';
import '../database/migrations.dart';
import 'password.dart';

enum CredentialKind { bearer, session }

final class AuthPrincipal {
  AuthPrincipal(this.subject, Iterable<String> abilities)
    : abilities = Set.unmodifiable(abilities);
  final String subject;
  final Set<String> abilities;

  bool can(String ability) => abilities.contains(ability);
}

final class TokenGrant {
  TokenGrant({
    required this.digest,
    required this.subject,
    required Iterable<String> abilities,
    required this.expiresAtMs,
    required this.createdAtMs,
    this.revokedAtMs,
  }) : abilities = Set.unmodifiable(abilities);

  final String digest, subject;
  final Set<String> abilities;
  final int expiresAtMs, createdAtMs;
  final int? revokedAtMs;
}

/// Stores SHA-256 digests, never plaintext credentials.
abstract interface class TokenStore {
  Future<void> put(TokenGrant grant);
  Future<TokenGrant?> find(String digest);
  Future<bool> revoke(String digest, int nowMs);
  Future<int> revokeSubject(String subject, int nowMs);
}

final class CreateAuthTokens extends Migration {
  const CreateAuthTokens();
  @override
  String get name => '0003_create_auth_tokens';

  @override
  Future<void> up(DatabaseSession tx) async {
    await Schema(tx).create('auth_tokens', (t) {
      t.id();
      t.string('digest', length: 64, unique: true);
      t.string('subject', length: 191);
      t.text('abilities');
      t.bigInteger('created_at_ms');
      t.bigInteger('expires_at_ms');
      t.bigInteger('revoked_at_ms', nullable: true);
    });
    await Schema(tx)
        .index('auth_tokens_subject_idx', 'auth_tokens', ['subject']);
    await Schema(tx)
        .index('auth_tokens_expiry_idx', 'auth_tokens', ['expires_at_ms']);
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('auth_tokens');
}

final class SqlTokenStore implements TokenStore {
  const SqlTokenStore(this.session, {this.kind = CredentialKind.bearer});
  final CredentialKind kind;
  final DatabaseSession session;
  QueryBuilder get _tokens => QueryBuilder(
    session,
    kind == CredentialKind.bearer ? 'auth_tokens' : 'auth_sessions',
  );

  @override
  Future<void> put(TokenGrant grant) async {
    await _tokens.insertOnly({
      'digest': grant.digest,
      'subject': grant.subject,
      'abilities': jsonEncode(grant.abilities.toList()..sort()),
      'created_at_ms': grant.createdAtMs,
      'expires_at_ms': grant.expiresAtMs,
      'revoked_at_ms': grant.revokedAtMs,
    });
  }

  @override
  Future<TokenGrant?> find(String digest) async {
    final row = await _tokens.where('digest', digest).first();
    if (row == null) return null;
    final stored = jsonDecode(Casts.string(row['abilities']));
    if (stored is! List || stored.any((value) => value is! String)) {
      throw StateError('Invalid token store entry.');
    }
    return TokenGrant(
      digest: Casts.string(row['digest']),
      subject: Casts.string(row['subject']),
      abilities: stored.cast<String>(),
      createdAtMs: Casts.integer(row['created_at_ms']),
      expiresAtMs: Casts.integer(row['expires_at_ms']),
      revokedAtMs: Casts.nullable(row['revoked_at_ms'], Casts.integer),
    );
  }

  @override
  Future<bool> revoke(String digest, int nowMs) async =>
      await _tokens.where('digest', digest).where('revoked_at_ms', null).update(
        {'revoked_at_ms': nowMs},
      ) ==
      1;

  @override
  Future<int> revokeSubject(String subject, int nowMs) => _tokens
      .where('subject', subject)
      .where('revoked_at_ms', null)
      .update({'revoked_at_ms': nowMs});
}

final class IssuedToken {
  const IssuedToken(this.plaintext, this.expiresAt);

  /// Return once to the authenticated caller. Never log, persist or include
  /// in diagnostic toString output.
  final String plaintext;
  final DateTime expiresAt;
}

typedef SubjectValidator = FutureOr<bool> Function(String subject);

final class TokenService {
  TokenService(
    this.store, {
    this.kind = CredentialKind.bearer,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final TokenStore store;
  final CredentialKind kind;
  final DateTime Function() _clock;

  String get _prefix => kind == CredentialKind.bearer ? 'ld_' : 'ls_';
  RegExp get _tokenPattern => RegExp('^' + _prefix + r'[A-Za-z0-9_-]{43}$');
  static final _subjectPattern = RegExp(r'^[A-Za-z0-9:_-]{1,191}$');
  static final _abilityPattern = RegExp(r'^[a-z][a-z0-9:._-]{0,63}$');

  /// Caller MUST authenticate and authorize issuance first.
  Future<IssuedToken> issue(
    String subject,
    Iterable<String> abilities, {
    Duration ttl = const Duration(hours: 8),
  }) async {
    if (!_subjectPattern.hasMatch(subject))
      throw ArgumentError('Invalid subject ID.');
    final set = abilities.toSet();
    if (set.length > 64 ||
        set.any((value) => !_abilityPattern.hasMatch(value))) {
      throw ArgumentError('Invalid token abilities.');
    }
    if (ttl < const Duration(seconds: 1) || ttl > const Duration(days: 90)) {
      throw ArgumentError(
        'Token lifetime must be between one second and 90 days.',
      );
    }
    final raw = _prefix + base64Url.encode(secureBytes(32)).replaceAll('=', '');
    final now = _clock().toUtc();
    final expires = now.add(ttl);
    await store.put(
      TokenGrant(
        digest: await _digest(raw),
        subject: subject,
        abilities: set,
        createdAtMs: now.millisecondsSinceEpoch,
        expiresAtMs: expires.millisecondsSinceEpoch,
      ),
    );
    return IssuedToken(raw, expires);
  }

  Future<AuthPrincipal?> authenticate(
    String raw, {
    required SubjectValidator activeSubject,
  }) async {
    if (!_tokenPattern.hasMatch(raw)) return null;
    final digest = await _digest(raw);
    final token = await store.find(digest);
    final now = _clock().millisecondsSinceEpoch;
    if (token == null ||
        token.revokedAtMs != null ||
        token.expiresAtMs <= now ||
        token.createdAtMs > now ||
        token.digest != digest)
      return null;
    if (!_subjectPattern.hasMatch(token.subject) ||
        token.abilities.length > 64 ||
        token.abilities.any((ability) => !_abilityPattern.hasMatch(ability)))
      return null;
    if (!await activeSubject(token.subject)) return null;
    return AuthPrincipal(token.subject, token.abilities);
  }

  Future<bool> revoke(String raw) async {
    if (!_tokenPattern.hasMatch(raw)) return false;
    return store.revoke(await _digest(raw), _clock().millisecondsSinceEpoch);
  }

  Future<int> revokeSubject(String subject) {
    if (!_subjectPattern.hasMatch(subject))
      throw ArgumentError('Invalid subject ID.');
    return store.revokeSubject(subject, _clock().millisecondsSinceEpoch);
  }
}

Future<String> _digest(String token) async {
  final hash = await Sha256().hash(utf8.encode(token));
  return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

final class CreateAuthSessions extends Migration {
  const CreateAuthSessions();
  @override
  String get name => '0005_create_auth_sessions';

  @override
  Future<void> up(DatabaseSession tx) async {
    await Schema(tx).create('auth_sessions', (t) {
      t.id();
      t.string('digest', length: 64, unique: true);
      t.string('subject', length: 191);
      t.text('abilities');
      t.bigInteger('created_at_ms');
      t.bigInteger('expires_at_ms');
      t.bigInteger('revoked_at_ms', nullable: true);
    });
    await Schema(tx)
        .index('auth_sessions_subject_idx', 'auth_sessions', ['subject']);
    await Schema(tx)
        .index('auth_sessions_expiry_idx', 'auth_sessions', ['expires_at_ms']);
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('auth_sessions');
}
