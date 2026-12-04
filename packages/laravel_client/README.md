# laravel_client

Optional pure Dart client for the Laravel Dart starter identity, catalog, and notification API. It does not depend on Flutter, the server framework, SQL drivers, or the ORM. Importing the server framework does not install this package.

Version: `0.1.0-dev.1`. Dart SDK: `>=3.13.0 <4.0.0`. This repository package is not published to pub.dev (`publish_to: none`). No separate code license grant is declared by this package; the documentation repository's license should not be assumed to cover framework code.

## Install

Inside the monorepo or a scaffold that vendors the optional packages:

```yaml
dependencies:
  laravel_client:
    path: ../laravel_client
```

From a Git consumer, set `ref` to the reviewed framework commit you intend to use:

```yaml
dependencies:
  laravel_client:
    git:
      url: https://github.com/lavertia/laravel-dart-framework.git
      ref: REVIEWED_COMMIT_SHA
      path: packages/laravel_client
```

Pub resolves the sibling `../laravel_contracts` dependency from that same Git revision. This packaging arrangement is checked by an isolated external Git consumer. A generated Flutter scaffold vendors contracts, client, and Flutter support together so it can use local path dependencies.

## Use the starter API

```dart
import 'package:laravel_client/laravel_client.dart';

final client = LaravelClient(
  baseUrl: Uri.parse('https://api.example.com'),
);

Future<PageDto<ProductDto>> signInAndLoad(
  String email,
  String password,
) async {
  await client.auth.login(email: email, password: password);
  return client.products.list(page: 1, perPage: 25);
}

Future<void> updateProduct(int id, String name) async {
  await client.products.update(id, name: name);
}
```

Pass the **API origin**, with no `/api` path, query, fragment, or embedded credentials. Endpoints add `/api` themselves. HTTPS is required except for explicitly enabled development targets:

```dart
final local = LaravelClient(
  baseUrl: Uri.parse('http://127.0.0.1:8080'),
  allowInsecureLoopback: true,
);
```

`allowInsecureLoopback` permits exactly `localhost`, `127.0.0.1`, and `::1`. Android's `10.0.2.2` emulator alias requires the separate `allowInsecureAndroidEmulator: true` flag. These flags are explicit development choices; the release application should use HTTPS. `adb reverse tcp:8080 tcp:8080` can keep Android development on a loopback URL instead.

Close the client when its owning application/service is disposed:

```dart
await client.close();
```

Close cancels active work and closes notification streams. It does not imply server logout or delete a persistent credential.

## Authentication and storage

The starter issues opaque bearer credentials and an expiry time. There is **no refresh-token endpoint**. `AuthSession` contains only `UserDto` and `expiresAt`; it never contains the bearer value. Roles are display data; server authorization remains authoritative.

- `auth.login(email:, password:)` stores the issued credential and publishes a session.
- `auth.restoreSession()` reads a matching-origin, unexpired credential and verifies it with `/api/identity/me`. A revoked credential is removed. A network failure throws and preserves the stored credential for a later retry.
- `auth.me()` verifies the current credential and returns the user.
- `auth.logout()` clears local state and attempts server revocation of the captured credential. Network failure remains an error even when local clearing succeeded. Storage failure remains `ApiStorageException` even if the best-effort server revoke succeeds; do not claim that persistent credentials were erased in that case.
- `auth.clearSession(expectedSession: snapshot)` clears only the specified current snapshot. It is useful for expiry callbacks that must not clear a later login.
- `auth.changePassword(currentPassword:, password:)` clears the revoked current credential after a successful change.
- `auth.register`, `resendVerification`, `forgotPassword`, `verifyEmail`, and `resetPassword` match the existing routes. Registration/recovery delivery routes require the starter's trusted mail configuration.

Listen to `auth.sessionChanges` for changes; read `auth.session` for the current snapshot. Concurrent operations use credential revisions and serialized storage writes. A late 401 or logout from an older session cannot erase a newer login. A successful response from an obsolete authenticated session throws `ApiSessionChangedException` rather than delivering the old account's data.

`MemoryTokenStore` is the default on native and web. For native persistence, use the optional Flutter adapter's OS secure store or implement this interface:

```dart
abstract interface class TokenStore {
  Future<StoredToken?> read();
  Future<void> write(StoredToken token);
  Future<void> clear();
}
```

`StoredToken` requires `value`, `expiresAt`, and `origin`. Persist all three, namespace storage by origin, and do not log them. Use one logical client/writer for each storage namespace. Browser memory storage avoids persisting bearer tokens in localStorage. The client rejects a credential from a different origin. Storage errors are sanitized; a timed-out or failed storage operation disables further authentication on that client. A Dart future cannot be forcibly stopped, so a late storage write is serialized and cleared when it completes, where the store remains responsive.

## Typed endpoints

| API | Operations | Actual starter limitation |
| --- | --- | --- |
| `products` | `list`, `find`, `create`, `update`, `delete` | PATCH updates `name` only. Product has no price/currency field. |
| `categories` | `list`, `create` | GET returns the first 100 categories; the backend does not expose category page selection. |
| `notifications` | `inbox`, `markRead`, native `watch` | Inbox is a bounded first page. Marking an absent/already-read notification returns 404. Native streaming is separately enabled on the server. |
| `auth` | Login, restore, profile, logout, password and recovery commands | Bearer tokens only; no automatic refresh or cookie login. |

IDs and pagination counters are exact JSON integers within the common native/browser safe range. Product listing accepts `page` 1–1,000,000 and `perPage` 1–100. `PageDto` exposes immutable items, total, currentPage, perPage, lastPage, and next/previous-page flags.

### Optional native notification stream

With the starter's `API_BEARER_BROADCAST=true` opt-in enabled:

```dart
final connection = await client.notifications.watch();
final subscription = connection.events.listen((event) {
  // event.event and immutable event.data contain the received notification.
}, onError: (Object error) {
  // Present a safe error or ask the user to reconnect explicitly.
});

// Cancellation closes the receive-only connection.
await subscription.cancel();
await connection.done;
```

The endpoint is fixed at `/api/broadcast/token/notifications`. The client derives `wss` from its HTTPS origin and sends the bearer only in an Authorization header. The native upgrade checks the server acceptance proof and never follows redirects. It limits a frame to 16 KiB, pending events to 32, and active/pending streams to one per client. The default handshake deadline is 10 seconds, configurable up to 30 seconds.

The stream closes when credentials change, expire, are cleared, or the client is disposed. An idle stream has its own expiry timer. Paused consumers cannot create an unbounded queue. A peer that ignores closure is forcibly disconnected after bounded cleanup. No reconnect or write retry happens automatically. A 401 handshake invalidates only its captured credential revision.

This stream is **native only**. Browser WebSocket APIs cannot set the required Authorization header; the browser adapter throws `UnsupportedError`. Browser applications use the authenticated HTTP inbox. Tokens are never placed into a WebSocket URL or subprotocol. Delivery uses the starter's current worker-local hub; the client does not add durable replay or cross-worker fan-out.

For generated or application-specific endpoints:

```dart
final json = await client.requestJson(
  'GET',
  '/api/custom',
  query: {'filter': 'active'},
);
```

`requestJson` accepts root-relative paths and JSON bodies; query values are encoded separately. Absolute URLs, dot segments, encoded separators, embedded queries, and fragments are rejected. `authenticated: false` explicitly opts a route out of bearer authentication. The extension point does not accept arbitrary headers. Decode custom responses with a typed contract; do not render unvalidated maps directly.

## Transport and failures

Native HTTP uses Dio 5.11.1 with redirects disabled. Browser HTTP uses a streaming Fetch adapter with `redirect: error`, `credentials: omit`, and an AbortController. Fetch is necessary here because an XHR adapter cannot guarantee that a 307/308 will not replay a password body. Browsers intentionally hide many network/CORS/redirect details, so these failures can share `ApiTransportFailure.network`.

Defaults are a **30-second absolute HTTP deadline**, **1 MiB response cap**, **64 KiB request cap**, and **8 simultaneous HTTP requests**. A continuously trickling response does not extend the deadline. The limits are configurable within bounded ranges. Storage operations have a separate 10-second default timeout. The default transports do not retry writes, follow redirects, send ambient cookies, or log requests.

Use typed errors in UI or application logic:

```dart
try {
  await client.products.create(name: name, sku: sku);
} on ApiValidationException catch (error) {
  final nameMessages = error.fields['name'] ?? const <String>[];
  // Show these bounded, sanitized form messages.
} on ApiUnauthorizedException {
  // Present the sign-in flow.
} on ApiConflictException {
  // The current catalog reports a duplicate SKU as 409.
} on ApiRateLimitException catch (error) {
  final seconds = error.retryAfterSeconds;
  // Offer a bounded user-initiated retry.
} on ApiStorageException {
  // Explain that secure credential storage needs attention.
} on ApiTransportException {
  // Display a generic connectivity/deadline error.
}
```

Other typed statuses include forbidden and not found. Error objects do not retain raw responses, transport exceptions, request bodies, passwords, bearer values, or URLs. A validated request ID can be used for correlation. Validation field messages are capped and redact the submitted authentication secrets; they are not included in `toString()`.

A custom `ApiTransport` can be injected for testing or platform integration. It necessarily receives bearer headers and must therefore be trusted. Honor request cancellation, byte limits, and deadlines; never log payloads or follow redirects. The client additionally bounds the returned body and total completion time.

## Verify

From `packages/laravel_client`:

```bash
dart pub get
dart format --output=none --set-exit-if-changed lib test
dart analyze
dart test
dart test --compiler exe test/http_transport_test.dart
dart build cli --target example/native_smoke.dart
# Run the generated bundle/bin/native_smoke executable for your host platform.
dart test -p chrome test/client_test.dart test/auth_races_test.dart test/web_transport_test.dart
```

Chrome/Chromium must be installed for the browser tests. Set `CHROME_EXECUTABLE` to its executable when it is not found automatically. The hybrid browser fixture starts an ephemeral loopback HTTP server and exercises real CORS preflight, bearer round-trip, cookie omission, redirect blocking, streamed byte caps, and absolute deadlines. The native fixture similarly checks real socket behavior; it is separate from the repository's full starter/database integration gate.
