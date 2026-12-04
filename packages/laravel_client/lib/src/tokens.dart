/// Secret bearer credential bound to its issuing origin. Never log its fields.
final class StoredToken {
  StoredToken({
    required this.value,
    required DateTime expiresAt,
    required this.origin,
  }) : expiresAt = expiresAt.toUtc() {
    if (!RegExp(r'^ld_[A-Za-z0-9_-]{43}$').hasMatch(value))
      throw ArgumentError('Invalid bearer credential.');
    final uri = Uri.tryParse(origin);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.origin != origin)
      throw ArgumentError('Invalid credential origin.');
  }
  final String value;
  final DateTime expiresAt;
  final String origin;
  @override
  String toString() => 'StoredToken(<redacted>)';
}

/// One logical writer per store; native persistence belongs in an OS secure store.
abstract interface class TokenStore {
  Future<StoredToken?> read();
  Future<void> write(StoredToken token);
  Future<void> clear();
}

final class MemoryTokenStore implements TokenStore {
  StoredToken? _token;
  @override
  Future<StoredToken?> read() async => _token;
  @override
  Future<void> write(StoredToken token) async {
    _token = token;
  }

  @override
  Future<void> clear() async {
    _token = null;
  }

  @override
  String toString() => 'MemoryTokenStore(<redacted>)';
}
