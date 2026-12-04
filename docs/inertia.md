# Inertia v3 and React

The Dart adapter speaks the Inertia v3 HTTP protocol. It works with the pinned
`@inertiajs/react` client in the application starter. It is an independent
adapter; it does not claim full feature parity with the PHP adapter.

## Render a page

```dart
import 'package:laravel_dart_framework/inertia.dart';

final inertia = Inertia(
  version: 'asset-build-hash',
  asset: '/assets/app.js',
  stylesheets: ['/assets/app.css'],
  shared: {'app': {'name': 'Example'}},
);

router.get('/dashboard', (request) => inertia.render(
  request,
  'Dashboard',
  {'projects': Inertia.lazy((request) async => loadAuthorizedProjects(request))},
));
```

`render` returns `Future<Response>`. The route handler must return or await it.
The initial visit returns an HTML document with safely escaped JSON in a
`<script type="application/json" data-page="app">` element, an `#app` root,
and explicit same-origin CSS/JavaScript assets. Later visits return the page
object with `X-Inertia: true`. Both responses include `Vary: X-Inertia` and
`Cache-Control: no-store`.

The application serves the asset paths; the adapter does not read arbitrary
filesystem paths. Change `version` whenever the deployed assets change.
A stale `X-Inertia-Version` on an Inertia GET/HEAD receives 409 with
`X-Inertia-Location` and the current `X-Inertia-Version`, without `X-Inertia`.
This happens before any prop resolver is evaluated.

## Props and partial reloads

All callbacks receive the current `Request`. Do not capture a request, user or
tenant in a singleton callback or in a shared mutable object. Authenticate and
authorize the route before evaluating props. Partial selection is a performance
feature, never an authorization boundary.

| API | Full visit | Partial visit to the same component |
| --- | --- | --- |
| Plain JSON value | Included | Included when selected |
| `Inertia.lazy((request) async => value)` | Resolved | Resolved only when selected |
| `Inertia.optional((request) async => value)` | Omitted | Resolved when `only` or `except` selects it |
| `Inertia.always(value)` | Included | Included despite filters |
| `Inertia.defer((request) async => value, group: 'reports')` | Omitted and announced in `deferredProps` | Resolved when selected |
| `Inertia.once(value, key: 'plans-v1')` | Resolved unless remembered | Explicit selected partial reload resolves it |
| `Inertia.merge(value, matchOn: 'id')` | Included and labeled | Client appends; `X-Inertia-Reset` replaces |

Compose wrappers, for example
`Inertia.merge(Inertia.defer((request) async => loadRows(request)), matchOn: 'id')`.
`always` and optional/deferred categories are alternatives; making a deferred
prop always includes it immediately. Use always props at the top level.

`merge` also accepts `mode: InertiaMerge.prepend` or `InertiaMerge.deep`.
`once` accepts an absolute `expiresAt: DateTime` and `refresh: true`. Use stable,
unique `key` values; the default is the full prop path. Do not use once props for
authorization decisions or values that need immediate invalidation.

The adapter supports `X-Inertia-Partial-Data` and `X-Inertia-Partial-Except`,
including except-only requests. Except takes precedence. Dot paths filter
nested plain maps. A callback's resolved object is returned whole after its
parent prop has been selected; select a callback's top-level prop to avoid
ambiguity. Component mismatches receive a full page. Empty error objects are
always returned, clearing previous errors.

Prop selectors are bounded to 8 KiB and 256 paths. Prop names must use ASCII
letters, digits, underscore or hyphen; prototype-manipulation names are rejected.
Values must be explicit JSON-compatible data, with a configurable default
8 MiB page limit. Serialize model/resource fields deliberately; do not send
password hashes, session credentials, reset tokens or hidden database columns.

## Forms, errors and flash

Send JSON with React's `useForm` or `router.post`. After processing a mutation,
return `inertia.redirect('/destination')`, which uses 303 so the next request is
GET. Redirect destinations must be same-origin absolute paths. For an external
full browser visit, use `inertia.location(request, trustedHttpsUrl)` with a
server-controlled destination or a strict application allowlist. Never forward
an unchecked `next` query parameter.

```dart
// In the POST handler: validate, authorize, persist, then put errors/flash in
// your authenticated session and redirect to the GET page.
return inertia.redirect('/profile');

// In the GET handler: read and consume that session's errors/flash.
return inertia.render(request, 'Profile/Edit', profileProps,
  errors: {'name': 'A name is required.'},
  flash: {'notice': 'Profile saved.'},
);
```

`errors` accepts a field-to-first-message `Map<String, String>`. The adapter
scopes nonempty errors under `X-Inertia-Error-Bag` when present. The v3 `flash`
field is at the page root, so the client excludes it from saved history.
Neither map is persisted by the framework: an application must implement the
session lifecycle, error consumption and reflash policy. Do not put sensitive
errors or submitted values in URL query parameters. The local starter demo uses
fixed, non-sensitive status flags solely to demonstrate redirect behavior.

Browser mutations must enforce authentication, authorization, CSRF tied to the
session, and an exact trusted Origin. The adapter does not replace
`IdentityGuard`. The starter's loopback form checks its configured Origin, and
validates a name without storing or authenticating anyone. This demo is not an
authenticated application form.

`clearHistory: true` and `encryptHistory: true` emit the v3 client flags.
History encryption is client-side and requires the client browser's secure
context; it does not replace authorization, server session invalidation or
sanitization. `preserveBigIntegers: true` encodes integers outside JavaScript's
safe range using the v3 `$bigint` marker; otherwise send those identifiers as
strings. Large integers without either treatment are rejected.

## Starter commands

```bash
npm ci
npm run build
INERTIA_DEMO=true dart run bin/server.dart serve
# Open http://127.0.0.1:8080/inertia
```

`npm run dev` watches JavaScript/CSS and rebuilds assets. Restart the Dart server
after rebuilding because the demo loads bounded asset bytes at startup. This is
an esbuild watch workflow, not Vite HMR.

The demo provides `/inertia`, `/inertia/about`, `/inertia/form`, and fixed
`/assets/app.js` / `/assets/app.css` routes. It requires local/testing and a
loopback host. Production applications register their own authorized page
routes and asset delivery rather than enabling the demo.

## Verify

Framework protocol tests:

```bash
dart test test/inertia_test.dart
```

From the starter, run real Chromium tests against the Dart server:

```bash
npm ci
npm run build
npx playwright install chromium
npm run test:e2e
```

The suite exercises initial hydration, same-document links, back/refresh,
deferred props, partial reloads, failed/successful JSON form submissions with
303 redirects, and a forced asset-version reload. Set
`INERTIA_E2E_SERVER_COMMAND=./build/server/bundle/bin/server` to test a native
bundle. `PLAYWRIGHT_CHROMIUM_EXECUTABLE=/path/to/chromium` selects an existing
local Chromium when a browser download is unavailable.

## Deliberate limits

No SSR process manager, multipart upload parser, automatic session flash store,
rescued deferred props, live/scroll metadata, Precognition, or client adapter
parity guarantee is supplied. This is a practical HTTP adapter with the
features above. The React client handles navigation, history and rendering;
application authorization and session behavior remain explicit.

Protocol references:

- <https://inertiajs.com/docs/v3/core-concepts/the-protocol>
- <https://inertiajs.com/docs/v3/data-props/partial-reloads>
- <https://inertiajs.com/docs/v3/the-basics/validation>
