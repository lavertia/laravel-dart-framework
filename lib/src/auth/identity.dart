import 'dart:convert';

import '../database/casts.dart';
import '../database/connection.dart';
import '../database/migrations.dart';
import '../database/query.dart';
import '../database/schema.dart';
import '../http.dart';
import 'password.dart';
import 'rate_limit.dart';
import 'tokens.dart';

final class CreateIdentity extends Migration {
  const CreateIdentity();
  @override
  String get name => '0004_create_identity';
  @override
  Future<void> up(DatabaseSession tx) async {
    final schema = Schema(tx);
    await schema.create('identity_users', (t) {
      t.id();
      t.string('email', length: 191, unique: true);
      t.string('password_hash', length: 160);
      t.string('role', length: 64);
      t.string('security_stamp', length: 32);
      t.boolean('enabled');
      t.bigInteger('verified_at_ms', nullable: true);
    });
    await schema.create('identity_challenges', (t) {
      t.id();
      t.string('digest', length: 64, unique: true);
      t.foreignId(
        'user_id',
        referencesTable: 'identity_users',
        onDelete: ReferentialAction.cascade,
      );
      t.string('purpose', length: 16);
      t.string('security_stamp', length: 32);
      t.bigInteger('expires_at_ms');
      t.bigInteger('used_at_ms', nullable: true);
    });
    await schema.index('identity_challenges_user_idx', 'identity_challenges', [
      'user_id',
      'purpose',
    ]);
    await schema.index(
      'identity_challenges_expiry_idx',
      'identity_challenges',
      ['expires_at_ms'],
    );
  }

  @override
  Future<void> down(DatabaseSession tx) async {
    await Schema(tx).drop('identity_challenges');
    await Schema(tx).drop('identity_users');
  }
}

final class Roles {
  Roles(Map<String, Iterable<String>> definitions, {required this.defaultRole})
    : _definitions = Map.unmodifiable(
        definitions.map((k, v) => MapEntry(k, Set<String>.unmodifiable(v))),
      ) {
    final rolePattern = RegExp(r'^[a-z][a-z0-9_-]{0,63}$');
    final abilityPattern = RegExp(r'^[a-z][a-z0-9:._-]{0,63}$');
    if (!_definitions.containsKey(defaultRole) ||
        _definitions.entries.any(
          (e) =>
              !rolePattern.hasMatch(e.key) ||
              e.value.length > 64 ||
              e.value.any((a) => !abilityPattern.hasMatch(a)),
        )) {
      throw ArgumentError('Invalid role definitions.');
    }
  }
  final String defaultRole;
  final Map<String, Set<String>> _definitions;
  bool contains(String role) => _definitions.containsKey(role);
  Set<String> abilities(String role) =>
      _definitions[role] ?? (throw StateError('Unknown role.'));
}

final class UserAccount {
  const UserAccount._(
    this.id,
    this.email,
    this.role,
    this.enabled,
    this.verified,
    this._stamp,
  );
  final int id;
  final String email, role;
  final bool enabled, verified;
  final String _stamp;
  String get subject => 'user:' + id.toString() + ':' + _stamp;
  Map<String, Object?> toJson() => {
    'id': id,
    'email': email,
    'role': role,
    'email_verified': verified,
  };
}

abstract interface class UserProvider {
  Future<UserAccount?> activeAccount(String subject);
}

enum IdentityPurpose { verify, reset }

/// Only trusted delivery adapters receive raw one-time credentials.
final class IdentityNotice {
  const IdentityNotice(this.email, this.purpose, this.token);
  final String email, token;
  final IdentityPurpose purpose;
}

typedef IdentityDelivery = Future<void> Function(IdentityNotice notice);

final class LoginGrant {
  const LoginGrant(this.account, this.token);
  final UserAccount account;
  final IssuedToken token;
}

final class AuthenticatedAccount {
  const AuthenticatedAccount(this.account, this.principal);
  final UserAccount account;
  final AuthPrincipal principal;
}

final class IdentityService implements UserProvider {
  IdentityService(
    this.connection, {
    required this.roles,
    PasswordHasher? hasher,
    this.delivery,
    this.onDeliveryFailure,
    DateTime Function()? clock,
  }) : hasher = hasher ?? PasswordHasher(),
       _clock = clock ?? DateTime.now,
       limiter = SqlRateLimiter(connection, clock: clock);

  final DatabaseConnection Function() connection;
  final Roles roles;
  final PasswordHasher hasher;
  final IdentityDelivery? delivery;
  final void Function()? onDeliveryFailure;
  final DateTime Function() _clock;
  final SqlRateLimiter limiter;
  static const _dummyHash =
      r'$argon2id$v=19$m=19456,t=2,p=1$AAAAAAAAAAAAAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
  static final _email = RegExp(
    r"^[A-Za-z0-9.!#$%&'*+/=?^_{}|~-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$",
  );
  static final _subject = RegExp(r'^user:([1-9][0-9]{0,18}):([a-f0-9]{32})$');
  static final _challenge = RegExp(r'^lc_[A-Za-z0-9_-]{43}$');
  int get _now => _clock().millisecondsSinceEpoch;
  static String _stamp() =>
      secureBytes(16).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  QueryBuilder _users(DatabaseSession tx) => QueryBuilder(tx, 'identity_users');
  QueryBuilder _challenges(DatabaseSession tx) =>
      QueryBuilder(tx, 'identity_challenges');
  String normalizeEmail(String email) {
    final value = email.trim().toLowerCase();
    if (value.length > 191 || !_email.hasMatch(value))
      throw const HttpFailure(422, 'Invalid email address.');
    return value;
  }

  void _newPassword(String password) {
    if (password.runes.length < 15 ||
        password.length > 1024 ||
        utf8.encode(password).length > 1024) {
      throw const HttpFailure(
        422,
        'Password requires at least 15 characters and at most 1024 UTF-8 bytes.',
      );
    }
  }

  UserAccount _account(Row row) => UserAccount._(
    Casts.integer(row['id']),
    Casts.string(row['email']),
    Casts.string(row['role']),
    Casts.boolean(row['enabled']),
    row['verified_at_ms'] != null,
    Casts.string(row['security_stamp']),
  );
  Future<Row?> _lock(QueryBuilder q) =>
      dialectOf(q.session) == SqlDialect.sqlite
      ? q.first()
      : q.firstForUpdate();
  Future<void> _limit(String action, String peer, {String? accountKey}) async {
    const w = Duration(minutes: 1);
    await limiter.require(
      'identity:' + action + ':global',
      limit: 300,
      window: w,
    );
    await limiter.require(
      'identity:' + action + ':peer:' + peer,
      limit: 30,
      window: w,
    );
    if (accountKey != null)
      await limiter.require(
        'identity:' + action + ':account:' + accountKey,
        limit: 5,
        window: w,
      );
  }

  Future<String> _hash(String password) async {
    try {
      return await hasher.hash(password);
    } on PasswordBusy {
      throw const HttpFailure(503, 'Authentication temporarily unavailable.');
    }
  }

  Future<bool> _verify(String password, String? encoded) async {
    try {
      final valid = await hasher.verify(password, encoded ?? _dummyHash);
      return encoded != null && valid;
    } on PasswordBusy {
      throw const HttpFailure(503, 'Authentication temporarily unavailable.');
    }
  }

  TokenService credentials(DatabaseSession tx, CredentialKind kind) =>
      TokenService(
        SqlTokenStore(tx, kind: kind),
        kind: kind,
        clock: _clock,
      );

  Future<Row?> _create(
    DatabaseSession tx,
    String email,
    String hash,
    String role, {
    required bool verified,
  }) async {
    final stamp = _stamp(), dialect = dialectOf(tx);
    final params = List.generate(6, (i) => dialect.parameter(i + 1)).join(', ');
    await tx.execute(
      'INSERT INTO identity_users (email, password_hash, role, security_stamp, enabled, verified_at_ms) VALUES (' +
          params +
          ')' +
          (dialect == SqlDialect.mysql
              ? ' ON DUPLICATE KEY UPDATE email = email'
              : ' ON CONFLICT (email) DO NOTHING'),
      parameters: [email, hash, role, stamp, true, verified ? _now : null],
    );
    final row = await _lock(_users(tx).where('email', email));
    return row != null && row['security_stamp'] == stamp ? row : null;
  }

  /// Trusted administrative provisioning; never expose as a public endpoint.
  Future<UserAccount> provision(
    String email,
    String password, {
    String? role,
  }) async {
    final normalized = normalizeEmail(email),
        assigned = role ?? roles.defaultRole;
    if (!roles.contains(assigned)) throw ArgumentError('Unknown role.');
    _newPassword(password);
    final hash = await _hash(password);
    return connection().transaction((tx) async {
      final row = await _create(tx, normalized, hash, assigned, verified: true);
      if (row == null) throw const HttpFailure(409, 'Account already exists.');
      return _account(row);
    });
  }

  Future<void> _send(IdentityNotice? notice) async {
    if (notice == null) return;
    final transport = delivery;
    if (transport == null)
      throw StateError('Identity delivery not configured.');
    try {
      await transport(notice);
    } catch (_) {
      onDeliveryFailure?.call();
    }
  }

  Future<IdentityNotice> _issue(
    DatabaseSession tx,
    UserAccount account,
    IdentityPurpose purpose,
  ) async {
    final now = _now;
    await _challenges(tx)
        .where('user_id', account.id)
        .where('purpose', purpose.name)
        .where('used_at_ms', null)
        .update({'used_at_ms': now});
    final raw = 'lc_' + base64Url.encode(secureBytes(32)).replaceAll('=', '');
    await _challenges(tx).insertOnly({
      'digest': await sha256Hex(raw),
      'user_id': account.id,
      'purpose': purpose.name,
      'security_stamp': account._stamp,
      'used_at_ms': null,
      'expires_at_ms':
          now +
          (purpose == IdentityPurpose.reset
                  ? const Duration(minutes: 15)
                  : const Duration(hours: 24))
              .inMilliseconds,
    });
    return IdentityNotice(account.email, purpose, raw);
  }

  Future<void> register(
    String email,
    String password, {
    required String peer,
  }) async {
    if (delivery == null)
      throw const HttpFailure(503, 'Registration unavailable.');
    final normalized = normalizeEmail(email);
    await _limit('register', peer, accountKey: normalized);
    _newPassword(password);
    final hash = await _hash(password);
    final notice = await connection().transaction<IdentityNotice?>((tx) async {
      final row = await _create(
        tx,
        normalized,
        hash,
        roles.defaultRole,
        verified: false,
      );
      if (row == null) return null;
      return _issue(tx, _account(row), IdentityPurpose.verify);
    });
    await _send(notice);
  }

  Future<void> requestChallenge(
    String email,
    IdentityPurpose purpose, {
    required String peer,
  }) async {
    if (delivery == null)
      throw const HttpFailure(503, 'Account recovery unavailable.');
    final normalized = normalizeEmail(email);
    await _limit(purpose.name + '-request', peer, accountKey: normalized);
    final notice = await connection().transaction<IdentityNotice?>((tx) async {
      final row = await _lock(_users(tx).where('email', normalized));
      if (row == null) return null;
      final account = _account(row);
      if (!account.enabled ||
          (purpose == IdentityPurpose.verify && account.verified) ||
          (purpose == IdentityPurpose.reset && !account.verified))
        return null;
      return _issue(tx, account, purpose);
    });
    await _send(notice);
  }

  Future<bool> _consume(
    String raw,
    IdentityPurpose purpose, {
    String? hash,
  }) async {
    if (!_challenge.hasMatch(raw)) return false;
    final digest = await sha256Hex(raw);
    return connection().transaction((tx) async {
      final query = _challenges(tx).where('digest', digest);
      final candidate = await query.first();
      if (candidate == null) return false;
      final id = Casts.integer(candidate['user_id']);
      // Lock account before proof, same order as issue().
      final row = await _lock(_users(tx).where('id', id));
      if (row == null) return false;
      final account = _account(row), proof = await _lock(query), now = _now;
      if (proof == null ||
          !account.enabled ||
          proof['purpose'] != purpose.name ||
          proof['used_at_ms'] != null ||
          proof['security_stamp'] != account._stamp ||
          Casts.integer(proof['expires_at_ms']) <= now ||
          (purpose == IdentityPurpose.verify && account.verified) ||
          (purpose == IdentityPurpose.reset &&
              (!account.verified || hash == null)))
        return false;
      await query.update({'used_at_ms': now});
      await _users(tx).where('id', id).update({
        'security_stamp': _stamp(),
        if (purpose == IdentityPurpose.verify) 'verified_at_ms': now,
        if (hash != null) 'password_hash': hash,
      });
      return true;
    });
  }

  Future<bool> verifyEmail(
    String token,
    String password, {
    required String peer,
  }) async {
    await _limit('verify-consume', peer);
    _newPassword(password);
    if (!_challenge.hasMatch(token)) return false;
    return _consume(token, IdentityPurpose.verify, hash: await _hash(password));
  }

  Future<bool> resetPassword(
    String token,
    String password, {
    required String peer,
  }) async {
    await _limit('reset-consume', peer);
    _newPassword(password);
    if (!_challenge.hasMatch(token)) return false;
    return _consume(token, IdentityPurpose.reset, hash: await _hash(password));
  }

  Future<LoginGrant> login(
    String email,
    String password, {
    required String peer,
    CredentialKind kind = CredentialKind.bearer,
  }) async {
    final normalized = normalizeEmail(email);
    await _limit('login', peer, accountKey: normalized);
    final row = await _users(connection()).where('email', normalized).first();
    if (!await _verify(
          password,
          row == null ? null : Casts.string(row['password_hash']),
        ) ||
        row == null) {
      throw const HttpFailure(401, 'Invalid credentials.');
    }
    final original = _account(row);
    return connection().transaction((tx) async {
      final locked = await _lock(_users(tx).where('id', original.id));
      if (locked == null) throw const HttpFailure(401, 'Invalid credentials.');
      final account = _account(locked);
      if (account._stamp != original._stamp ||
          !account.enabled ||
          !account.verified ||
          !roles.contains(account.role)) {
        throw const HttpFailure(401, 'Invalid credentials.');
      }
      final issued = await credentials(
        tx,
        kind,
      ).issue(account.subject, roles.abilities(account.role));
      return LoginGrant(account, issued);
    });
  }

  @override
  Future<UserAccount?> activeAccount(String subject) async {
    final match = _subject.firstMatch(subject);
    if (match == null) return null;
    final id = int.tryParse(match.group(1)!);
    if (id == null) return null;
    final row = await _users(connection()).where('id', id).first();
    if (row == null) return null;
    final account = _account(row);
    return account.enabled &&
            account.verified &&
            roles.contains(account.role) &&
            account._stamp == match.group(2)
        ? account
        : null;
  }

  Future<AuthenticatedAccount?> authenticate(
    String raw,
    CredentialKind kind,
  ) async {
    final principal = await credentials(
      connection(),
      kind,
    ).authenticate(raw, activeSubject: (_) => true);
    if (principal == null) return null;
    final account = await activeAccount(principal.subject);
    if (account == null ||
        !roles.abilities(account.role).containsAll(principal.abilities))
      return null;
    return AuthenticatedAccount(account, principal);
  }

  Future<bool> revoke(String raw, CredentialKind kind) =>
      credentials(connection(), kind).revoke(raw);
  Future<void> changePassword(
    String subject,
    String current,
    String replacement, {
    required String peer,
  }) async {
    final account = await activeAccount(subject);
    if (account == null) throw const HttpFailure(401, 'Unauthenticated.');
    await _limit('password-change', peer, accountKey: account.id.toString());
    _newPassword(replacement);
    final row = await _users(connection()).where('id', account.id).first();
    if (!await _verify(
      current,
      row == null ? null : Casts.string(row['password_hash']),
    )) {
      throw const HttpFailure(401, 'Invalid credentials.');
    }
    final hash = await _hash(replacement);
    await connection().transaction((tx) async {
      final locked = await _lock(_users(tx).where('id', account.id));
      if (locked == null || _account(locked).subject != subject)
        throw const HttpFailure(401, 'Unauthenticated.');
      await _users(tx)
          .where('id', account.id)
          .update({'password_hash': hash, 'security_stamp': _stamp()});
    });
  }

  /// Trusted administration; caller must enforce policy.
  Future<void> setRole(int id, String role) async {
    if (!roles.contains(role)) throw ArgumentError('Unknown role.');
    await _users(connection())
        .where('id', id)
        .update({'role': role, 'security_stamp': _stamp()});
  }

  Future<void> setEnabled(int id, bool enabled) async {
    await _users(connection())
        .where('id', id)
        .update({'enabled': enabled, 'security_stamp': _stamp()});
  }
}
