# Laravel Dart Flutter integration

`laravel_flutter` is an **optional** Flutter adapter for `laravel_client`. The backend, CLI, contracts and HTTP client remain usable without a Flutter SDK. This package is version `0.1.0-dev.1`; it is not affiliated with the Laravel or Flutter projects.

The package requires Dart 3.13 or later and Flutter 3.47 or later. The documented verification toolchain is Flutter 3.50.0.

## Responsibilities

- `FlutterSecureTokenStore` stores a bearer credential, UTC expiry and issuing API origin in the native OS secure store. Records are namespaced by origin and malformed or cross-origin records are discarded.
- `createPlatformTokenStore` selects that implementation for Android, iOS and macOS. On web it returns `MemoryTokenStore`, with no localStorage, sessionStorage or IndexedDB persistence. Linux, Windows and Fuchsia require an explicitly supplied `TokenStore`.
- `LaravelAuthCubit` exposes authenticated user/expiry state, restore/login/logout progress and safe failure categories. It never puts bearer credentials or passwords in Cubit state.
- `LaravelAuthLifecycle` rechecks expiry when an app resumes. Expiry work is tied to the captured session so that it cannot remove a newer sign-in.

The HTTP client owns transport, origin checks, response decoding, server 401 handling and credential write ordering. The Flutter layer owns presentation state and lifecycle timers. There is no token refresh protocol, OAuth implementation or offline database in this package.

## Composition root

Declare the sibling packages with local paths when working in this repository, or use the vendored packages produced by `laravel install:flutter`.

```dart
import 'package:flutter/widgets.dart';
import 'package:laravel_flutter/laravel_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final origin = Uri.parse('https://api.example.com');
  final client = LaravelClient(
    baseUrl: origin,
    tokenStore: createPlatformTokenStore(apiBaseUrl: origin),
  );
  final auth = LaravelAuthCubit(client);
  await auth.restore();
  // Inject auth into your widget tree; keep client in your composition root.
  // Wrap the application's root with LaravelAuthLifecycle(auth: auth, child: ...).
  // On final disposal: await auth.close(); await client.close();
}
```

The base URL is an **origin**, such as `https://api.example.com`, without `/api`, a query, fragment or credentials. The client supplies endpoint paths. HTTP development access requires explicit loopback configuration; the Android emulator address has a separate opt-in. See the [catalog example](../../examples/flutter_catalog/README.md).

`LaravelAuthGateway` is the small injectable boundary used for deterministic Cubit tests. Production code uses `ClientAuthGateway(client.auth)` automatically through `LaravelAuthCubit(client)`.

## State and failures

`LaravelAuthState.status` is `initial`, `restoring`, `anonymous`, `authenticating`, `authenticated` or `signingOut`. Read `state.user` only when authenticated. A `LaravelFailure` provides a category rather than raw server or plugin messages: unauthorized, forbidden, validation, conflict, notFound, rateLimited, network, storage or server. `retryAfterSeconds` is available for a rate limit.

An offline logout clears usable in-process credentials and reports that server revocation was not confirmed. A failure deleting a secure-store record has a different state: `sessionStorageUncertain` is true, because saved credentials may remain. Do not claim completed device sign-out in that case. The example supplies separate translated messages for both cases.

The client validates a restored credential with the server. Local expiry is a UI convenience and request guard; server authorization remains authoritative. A cached user role can hide a button but cannot authorize a write. The example discards its protected navigation stack when authentication ends.

## Native setup

The [catalog configuration script](../../examples/flutter_catalog/tool/configure_platforms.dart) applies these settings to a Flutter SDK-generated project; the optional CLI scaffold runs the same function.

| Platform | Configuration |
| --- | --- |
| Android | Internet permission in the main manifest; automatic app backup disabled; `flutter_secure_storage` requires Android API 23 or newer. The current Flutter template already meets that minimum. Development HTTP exceptions are limited to localhost, `127.0.0.1` and the emulator's `10.0.2.2`, in the debug source set only. |
| iOS | Keychain Sharing entitlement attached to all Runner build configurations. Select your own signing team and provisioning in Xcode. Use HTTPS for your deployed API. |
| macOS | Outbound network entitlement in debug/profile and release, plus Keychain Sharing. The default data-protection keychain requires a suitable signing/provisioning configuration. |
| Web | No native plugin calls for credential storage. A page reload creates a new, empty in-memory credential store. Configure the API's explicit CORS allowlist for the application's origin. |

Apple storage uses `KeychainAccessibility.unlocked_this_device` with synchronization disabled. The adapter retains `flutter_secure_storage`'s native encryption defaults and does not fall back silently to plaintext or browser persistence. Use a separate application identifier for each app that should have an isolated native store.

Memory-only browser storage reduces persistence; it does **not** protect a running page from XSS. Keep browser applications and their dependencies secure. Device secure storage does not replace server revocation, expiry or device security.

See the plugin's [official package documentation](https://pub.dev/packages/flutter_secure_storage) for signing, entitlement and device-specific requirements. No native Keychain/Keystore guarantee should be inferred from tests that inject `FakeSecureStorage` or `MemoryTokenStore`.

## Verification

From this package directory:

```sh
flutter pub get
flutter analyze
flutter test
```

The tests cover late restore/login completion, logout during login, expiry racing a new session, server invalidation, disposal, storage-origin isolation, corrupt records and redacted failures. The same web-only storage selection/refusal assertions run in the example's real browser integration suite. Native secure-store tests inject the plugin boundary and do not invoke a real Keychain or Keystore. The example has separate widget, catalog Cubit and real-backend integration tests.
