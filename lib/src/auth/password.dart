import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Per-instance saturation signal. Map to a generic 503/429 at a login
/// boundary; this is not distributed rate limiting.
final class PasswordBusy implements Exception {
  const PasswordBusy();
}

/// Fixed Argon2id v19 policy: OWASP minimum (19 MiB, 2 iterations, 1 lane).
/// Never accepts attacker-controlled cost settings from stored strings.
/// CPU/memory work runs outside the HTTP isolate, with bounded concurrency.
final class PasswordHasher {
  PasswordHasher({this.maxConcurrent = 2}) {
    if (maxConcurrent < 1 || maxConcurrent > 8) {
      throw ArgumentError('Password hashing concurrency must be 1–8.');
    }
  }

  final int maxConcurrent;
  int _active = 0;
  static const _policy = r'$argon2id$v=19$m=19456,t=2,p=1$';

  bool _validPassword(String value) =>
      value.isNotEmpty &&
      value.length <= 1024 &&
      utf8.encode(value).length <= 1024;

  Future<String> hash(String password) async {
    if (!_validPassword(password))
      throw ArgumentError('Invalid password length.');
    final salt = secureBytes(16);
    final derived = await _derive(password, salt);
    return _policy + _encode(salt) + r'$' + _encode(derived);
  }

  Future<bool> verify(String password, String encoded) async {
    if (!_validPassword(password) ||
        encoded.length > 160 ||
        !encoded.startsWith(_policy))
      return false;
    final parts = encoded.substring(_policy.length).split(r'$');
    if (parts.length != 2 || parts[0].length != 22 || parts[1].length != 43)
      return false;
    List<int> salt, expected;
    try {
      salt = _decode(parts[0]);
      expected = _decode(parts[1]);
    } on FormatException {
      return false;
    }
    if (salt.length != 16 ||
        expected.length != 32 ||
        _encode(salt) != parts[0] ||
        _encode(expected) != parts[1])
      return false;
    final actual = await _derive(password, salt);
    return constantTimeEquals(actual, expected);
  }

  Future<List<int>> _derive(String password, List<int> salt) async {
    if (_active >= maxConcurrent) throw const PasswordBusy();
    _active++;
    try {
      return await _hashIsolated(password, salt);
    } finally {
      _active--;
    }
  }
}

/// Only password and salt are captured by this worker, not the service/app.
Future<List<int>> _hashIsolated(String password, List<int> salt) =>
    Isolate.run(() async {
      final key = await Argon2id(
        memory: 19456,
        iterations: 2,
        parallelism: 1,
        hashLength: 32,
      ).deriveKeyFromPassword(password: password, nonce: salt);
      return key.extractBytes();
    });

String _encode(List<int> bytes) => base64.encode(bytes).replaceAll('=', '');
List<int> _decode(String value) => base64.decode(base64.normalize(value));

List<int> secureBytes(int length) {
  final random = Random.secure();
  return List.generate(length, (_) => random.nextInt(256), growable: false);
}

/// Lengths are public and fixed for the compared hashes.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var mismatch = 0;
  for (var i = 0; i < a.length; i++) {
    mismatch |= a[i] ^ b[i];
  }
  return mismatch == 0;
}
