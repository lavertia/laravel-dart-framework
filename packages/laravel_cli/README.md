# Laravel Dart CLI

Version `0.2.0`, Dart >=3.10. The globally installed launcher is a self-contained
AOT executable with no framework or Flutter runtime dependency. Backend commands
work without a Flutter SDK. The supplied optional Flutter catalog currently
requires Dart >=3.13 / Flutter >=3.47; Flutter 3.50 is the verified toolchain.

## Install from a trusted checkout

From the framework repository root:

```bash
dart install "laravel_dart_cli@{path: '$PWD/packages/laravel_cli'}"
laravel --cli-version
laravel --cli-help
```

To install a reviewed Git revision, substitute its full immutable commit SHA:

```bash
dart install 'laravel_dart_cli@{git: {url: https://github.com/lavertia/laravel-dart-framework.git, path: packages/laravel_cli, ref: VERIFIED_FRAMEWORK_SHA}}'
```

The local descriptor uses an absolute path: Dart resolves a relative descriptor
from its temporary installer package. Use the installation output to put Dart's
installation bin directory on `PATH`.
Do not overwrite an unrelated `laravel` executable, including the PHP Laravel
installer. Use a separately managed `PATH` or the project's
`dart run bin/artisan.dart` if names conflict. No `--overwrite` is needed here.

The launcher executes a project's own code with your permissions. Run project
commands only in a repository you trust. Git template downloads use a fixed
repository URL and immutable revision compiled into the launcher; the CLI never
silently updates its template to a branch head.

## Create a backend

Run from a user-owned parent directory. The destination must not exist.

```bash
laravel new shop --dry-run
laravel new shop
cd shop
dart pub get --enforce-lockfile
laravel serve
```

`--api` explicitly selects the default backend configuration. The starter's
normal API routes are available; identity/database-backed routes require the
starter's documented database and key setup. The CLI copies `.env.example` to a
new `.env`, removes the downloaded template's Git metadata, and does not install
Dart or Node dependencies. The directory name does not rename application types.

Optional modes combine:

```bash
laravel new storefront --api --inertia
laravel new mobile_shop --api --flutter
laravel new connected_shop --inertia --flutter
```

`--inertia` enables the starter's **local loopback demonstration** in the new
`.env`. In that project's root, run `npm ci`, `npm run build`, then `laravel serve`
and open `/inertia`. This is not a deployed authentication/session scaffold.
`--flutter` creates the optional `flutter_app` client and requires the Flutter
SDK on `PATH`; it does not change API authorization or enable public origins.

`new --dry-run` makes no filesystem changes and runs no process or network call.
It prints the exact pinned starter revision and requested optional modes.
The built-in revision is the `starterTemplateRef` constant in `lib/src/cli.dart`.

## Add Flutter to an existing backend

Inside a trusted starter or one of its subdirectories:

```bash
laravel install:flutter --dry-run
laravel install:flutter
cd flutter_app
flutter pub get --enforce-lockfile
flutter test
flutter run -d macos \
  --dart-define=API_BASE_URL=http://127.0.0.1:8080 \
  --dart-define=ALLOW_INSECURE_LOOPBACK=true
```

A backend must already be running and configured for the catalog API. Native
signing and secure-storage entitlements must be configured as described in the
client's README. Flutter web additionally needs explicit trusted-origin CORS on
the backend; the CLI does not enable CORS automatically. Release API origins
must use HTTPS. The example's browser token store is memory-only.

Use a new custom relative directory when needed:

```bash
laravel install:flutter --directory clients/mobile_app
```

Every parent directory, such as `clients`, must already exist and be an ordinary
directory. The directory basename becomes the Dart package name (hyphens become
underscores). The CLI stages `flutter create --no-pub` output outside the backend
root, overlays the reviewed catalog sources, and moves only the completed client
into its new destination. Android, iOS, macOS and web platform scaffolds are
created. No existing backend file is edited. If a custom client directory is not
excluded by the backend's analyzer configuration, analyze the backend's explicit
source directories or add that exclusion yourself.

Optional `laravel_contracts`, `laravel_client`, and `laravel_flutter` package
sources are vendored under the client's `packages/` directory. The verified app
lockfile is embedded too, with only those local package paths adjusted. Relative sibling
package references stay local, so the installed CLI needs neither its source
checkout nor runtime template downloads. These are a reviewed snapshot; updating
the CLI does not alter existing generated clients. Flutter/pub package downloads
are requested explicitly by `flutter pub get --enforce-lockfile`, after scaffolding.

The template contains only two approved binary font assets: the reviewed
Roboto and Noto Naskh Arabic TrueType files used by the example. They are bounded
to 1 MiB each, embedded as base64, and decoded as bytes inside private staging.
Original license text and provenance accompany them. Other binary font paths are
not accepted. This supplies the sample Latin/Arabic glyphs locally; it does not
provide offline API behavior or universal Unicode coverage.

Regenerate translations after editing the app's JSON files with
`dart tool/generate_translations.dart`; the template helper preserves the prior
generated files if generation fails.

For CI, the official Flutter flags `CI=true FLUTTER_SUPPRESS_ANALYTICS=true`
prevent interactive telemetry behavior and disable analytics; for example:

```bash
CI=true FLUTTER_SUPPRESS_ANALYTICS=true laravel install:flutter
```

## Generate typed DTOs and endpoints

This accepts the explicit bounded version 1 JSON contract documented in
`packages/laravel_codegen/README.md` in the framework repository. It is not a
generic OpenAPI importer and does not infer routes or authorization from code.

```bash
laravel generate:client --schema contracts/catalog.json --output lib/generated --dry-run
laravel generate:client --schema contracts/catalog.json --output lib/generated
```

Paths are relative to the backend project root, including when invoked from a
subdirectory. The schema must be a regular UTF-8 JSON file no larger than 256 KiB.
Output contains `models.dart`, `api_client.dart` and a usage README. The generated
DTOs use Dart core libraries; endpoint methods require the optional
`laravel_client` package in the consuming app. No Flutter SDK, network, source
checkout or server runtime is required to generate code.

Generation is deterministic. Repeating the same command against byte-identical
output is a no-op. Existing output with any different content is never replaced;
use a new directory when reviewing a changed contract. Formatting generated code
changes its bytes, so regenerated output should be reviewed in a new directory.
No `make:dto`, arbitrary schema import, unions, recursive models, files,
multipart upload or full OpenAPI support is claimed.

## Forward normal project commands

```bash
laravel migrate
laravel make:model Product products
laravel serve
```

The nearest `.laravel-dart` marker must contain `laravel-dart-v1`. The marker,
`pubspec.yaml`, and `bin/artisan.dart` must be regular files; the entrypoint's
parent must be an ordinary directory. Core commands run `dart run
bin/artisan.dart` with the original argument vector, project root as working
directory, inherited standard input/output, and propagated exit status. Arguments
are not interpreted by a shell. Core commands do not inspect Flutter or the
optional code-generation template.

Global installation compiles the launcher; delegated project commands still use
Dart JIT. Use the starter's compiled Artisan bundle for a native backend runtime.
Windows and interactive terminal signal behavior require platform verification;
the scoped test suite covers exact forwarding and child exit status.

## Filesystem and failure behavior

All generation destinations are new, user-owned paths. Relative paths reject
absolute forms, empty segments, traversal, hidden segments, and symlink parents.
Scaffolding is staged, bounded and cleaned up on failure. A destination that
appears before the final commit is rejected. Existing files and directories are
never intentionally overwritten, and child-process error output is not dumped
into CLI errors.

Portable Dart path checks and directory rename do **not** provide race-proof
protection from a hostile local process that can replace parent paths between
checks. Run in a directory controlled by the current user, not an attacker-writable
shared directory. This is not an arbitrary-template installer.

## Contributor verification

From this package directory, after changing the canonical optional packages or
`examples/flutter_catalog`:

```bash
dart pub get
dart run tool/sync_embedded.dart
dart run tool/sync_embedded.dart --check
dart format --output=none --set-exit-if-changed bin lib test tool
dart analyze
dart test
dart build cli --target=bin/laravel.dart --output=build/laravel
./build/laravel/bundle/bin/laravel --cli-version
dart tool/native_smoke.dart build/laravel/bundle/bin/laravel
```

`sync_embedded.dart` is a build-time tool. It embeds only selected source,
configuration, test and license files, never credentials, dependency caches or
build output. It also copies the standalone code-generation engine into the CLI;
CI checks this snapshot against the pure-Dart package to prevent divergence.
Tests use fake subprocesses for staging and failure races and real generated
client execution in the codegen package. SDK/platform integration is a separate
verification gate.
