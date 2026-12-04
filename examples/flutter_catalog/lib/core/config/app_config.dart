import 'package:flutter/foundation.dart';

/// Public client configuration only. Never put passwords or API secrets here.
final class AppConfig {
  const AppConfig({
    required this.apiBaseUrl,
    this.allowInsecureLoopback = false,
    this.allowInsecureAndroidEmulator = false,
  });
  final Uri apiBaseUrl;
  final bool allowInsecureLoopback;
  final bool allowInsecureAndroidEmulator;

  factory AppConfig.fromEnvironment() {
    const configured = String.fromEnvironment('API_BASE_URL');
    if (configured.isEmpty && kReleaseMode) {
      throw StateError(
        'Set API_BASE_URL to your HTTPS API for a release build.',
      );
    }
    final value = configured.isNotEmpty ? configured : 'http://127.0.0.1:8080';
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw StateError('Invalid API_BASE_URL.');
    }
    // A public flag is an explicit developer opt-in, never a secret or TLS bypass.
    const allowDevelopment = bool.fromEnvironment('ALLOW_INSECURE_LOOPBACK');
    return AppConfig(
      apiBaseUrl: uri,
      allowInsecureLoopback: !kReleaseMode || allowDevelopment,
      allowInsecureAndroidEmulator:
          !kReleaseMode &&
          const bool.fromEnvironment('ALLOW_ANDROID_EMULATOR_HTTP'),
    );
  }
}
