# Optional Flutter catalog

This is a small, complete client example for the Laravel Dart starter API: sign in, browse a paginated product catalog, create a product, rename it, delete it with confirmation, then sign out. It uses constructor injection, Bloc/Cubit, Material 3, native forms and generated English/Arabic translations. It is separate from the Dart backend and the Inertia React application.

The API's product model has `id`, `name`, `sku`, nullable `category_id` and an optional category object. **It has no price field.** Product editing changes the name only; SKU and category stay unchanged. Admin users can write and member users can read. The server enforces those abilities on every request.

## Toolchain

Use Flutter **3.50.0** for the documented setup. The example requires Dart 3.13 or later and Flutter 3.47 or later because current Flutter Material UI is distributed as the official `material_ui` package. The optional integration package also declares Dart 3.13 or later and Flutter 3.47 or later to match the typed client dependency. Dependencies are kept in the example's own `pubspec.yaml` and lockfile.

The new Flutter CLI command scaffolds SDK platform files and vendors the optional packages. When using this example directly from a framework checkout, generate platform files first:

```sh
cd examples/flutter_catalog
catalog_lock_backup="$(mktemp)"
cp pubspec.lock "$catalog_lock_backup"
flutter create --no-pub --platforms=android,ios,macos,web --project-name=laravel_flutter_catalog .
mv "$catalog_lock_backup" pubspec.lock
unset catalog_lock_backup
dart tool/configure_platforms.dart
flutter pub get
dart tool/generate_translations.dart
flutter analyze
flutter test
```

Flutter 3.50 platform generation replaces the lockfile even with `--no-pub`, so these commands preserve the checked-in dependency lock. The configuration script adds the required native permissions and entitlements. It validates expected SDK template structure before writing and is safe to rerun on its output. Review an error instead of forcing it over customized platform files.

## Run on a Mac

Start your Laravel Dart starter API in its own terminal and use an account created there. Do not place credentials in Dart source or `--dart-define` values for ordinary app builds. `API_BASE_URL` is public configuration and must contain only the API origin, without `/api`.

For web development, set this explicit backend environment value before starting the server:

```dotenv
API_CORS_ORIGINS=http://127.0.0.1:7357
```

Then run the web app:

```sh
flutter run -d chrome \
  --no-web-resources-cdn \
  --web-hostname=127.0.0.1 \
  --web-port=7357 \
  --dart-define=API_BASE_URL=http://127.0.0.1:8080
```

Web credentials are held in memory only, so refreshing the browser requires a new sign-in. CORS is disabled by default on the backend. Its configured origin must match the browser's scheme, hostname and port exactly; `localhost` and `127.0.0.1` are different origins.

For macOS, first open `macos/Runner.xcworkspace` in Xcode and select your own signing team and app identifier. The native secure store uses the data-protection keychain; its Keychain Sharing capability requires appropriate signing/provisioning. Then:

```sh
flutter run -d macos \
  --dart-define=API_BASE_URL=http://127.0.0.1:8080
```

For a deployed build use your HTTPS API origin:

```sh
flutter build web --release --no-web-resources-cdn \
  --dart-define=API_BASE_URL=https://api.example.com
```

Use your real host in place of `api.example.com`. A release build with no `API_BASE_URL` fails configuration. Insecure loopback is allowed automatically in debug builds only; a release fixture must explicitly set `ALLOW_INSECURE_LOOPBACK=true`. That opt-in permits literal loopback addresses only, not arbitrary cleartext hosts.

## Android and iOS addresses

| Target | Development API address |
| --- | --- |
| Chrome or macOS on the same Mac as the server | `http://127.0.0.1:8080` |
| Android emulator or USB-connected Android device with `adb reverse tcp:8080 tcp:8080` | `http://127.0.0.1:8080` |
| Android emulator using its host bridge | `http://10.0.2.2:8080`, with the separate debug-only opt-in below |
| iOS Simulator | The host Mac is reachable through loopback; use a trusted HTTPS development endpoint when platform network policy requires it. |
| Physical iOS device | Use an HTTPS API reachable by the device; its loopback address refers to the device itself. |

```sh
adb reverse tcp:8080 tcp:8080
flutter run -d YOUR_ANDROID_DEVICE_ID \
  --dart-define=API_BASE_URL=http://127.0.0.1:8080
```

Or, for the Android emulator bridge:

```sh
flutter run -d YOUR_ANDROID_EMULATOR_ID \
  --dart-define=API_BASE_URL=http://10.0.2.2:8080 \
  --dart-define=ALLOW_ANDROID_EMULATOR_HTTP=true
```

The bridge flag is ignored in release builds. The generated Android main manifest has Internet permission and disables backup of app data. Debug network policy permits only the documented development hosts. No broad release cleartext or TLS-certificate bypass is installed. iOS requires normal Xcode signing and Keychain Sharing setup; platform generation is not evidence of an iOS device run.

## Application structure

| Directory | Responsibility |
| --- | --- |
| `lib/core/config` | Public API origin and explicit development flags |
| `lib/core/di` | Creates the client, token store and injected boundaries; owns disposal |
| `lib/core/i18n` | English/Arabic JSON source, Slang-generated translations and safe failure messages |
| `lib/features/startup/application` | Non-sensitive language preference |
| `lib/features/auth/presentation` | Native sign-in form and recoverable authentication feedback |
| `lib/features/catalog/application` | Session-scoped pagination and write state; no automatic write retries |
| `lib/features/catalog/presentation` | Responsive product list/table and create/rename form |

Widgets receive Cubits or gateway interfaces. They do not own HTTP clients, secure-storage plugins or bearer credentials. Session end removes protected routes, including an open editor. The catalog distinguishes loading, empty, failed and read-only states. A failed list refresh retains the last page; a successful mutation remains successful even if its subsequent refresh fails. Products are ordered by the API's ascending ID, so a newly created row can appear on a later page.

Use the language button to switch between English and Arabic. The Material localizations set RTL direction for Arabic. Bundled Roboto and Noto Naskh Arabic fonts render both languages without a third-party font request; their original licenses and provenance are in `assets/fonts/NOTICE.md`. Forms support Tab navigation and keyboard submission. Smaller viewports use a list; wider ones use a horizontally scrollable table. Error summaries are live regions and actions have tooltips. These are implemented accessibility features, not a claim of a complete assistive-technology audit.

## Tests

```sh
flutter test
```

Widget and Cubit tests inject deterministic gateways. They cover local validation, keyboard submission, password clearing, duplicate submission, CRUD, pagination, authorization feedback, session invalidation while editing, narrow Arabic layout, stale page results and ambiguous write failures.

The real-backend integration test uses the isolated starter fixture. Start the fixture from the **starter repository** in another terminal:

```sh
dart run tool/flutter_fixture.dart \
  --port 18090 \
  --output /tmp/laravel-flutter-fixture.json \
  --origin http://127.0.0.1:7357
```

The generated temporary JSON contains test-only credentials and public API configuration. Do not commit it, publish a test build containing it or reuse it with a production account. The fixture must be new and isolated; the test seeds twelve products and deletes only its own rows.

With ChromeDriver available on port 4444, run from the Flutter app directory:

```sh
flutter drive \
  --no-web-resources-cdn \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/api_flow_test.dart \
  -d web-server \
  --browser-name=chrome \
  --web-hostname=127.0.0.1 \
  --web-port=7357 \
  --dart-define-from-file=/tmp/laravel-flutter-fixture.json
```

The browser suite also verifies that the default token store is transient memory and that persistent bearer storage is refused on web. The flow performs real HTTP authentication and product CRUD, checks pagination, server validation, SKU conflicts, logout and a forbidden member write. It injects `MemoryTokenStore` so the fixture cannot leave credentials in a developer's native keychain. It does not prove native Keychain/Keystore behavior, distribution signing, push notifications or physical-device compatibility. Test those on the intended signed platforms before distributing a native application.

The integration package's tests are separate:

```sh
cd ../../packages/laravel_flutter
flutter pub get
flutter test
```

Regenerate translations after editing either JSON file:

```sh
dart tool/generate_translations.dart
```

Generated output is committed for ordinary consumers. Do not edit it by hand. The helper temporarily removes only the three known generated translation files before running Slang; this handles a fresh build_runner graph, and restores the previous files if generation fails. The removed `--delete-conflicting-outputs` option is not a substitute on current build_runner versions.
