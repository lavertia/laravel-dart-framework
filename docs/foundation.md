# Foundation and console

The framework does not read environment files implicitly. Call Environment.load explicitly, then AppConfig.fromEnvironment.

Precedence: explicit overrides > process environment > optional .env > typed defaults. The parser accepts KEY=value, literal single/double quoted values, blank lines and whole-line comments. No shell execution, interpolation, escapes, multiline values or inline-comment interpretation. Malformed or duplicate keys fail without echoing values.

APP_NAME, APP_ENV, HOST (numeric IP), PORT (1–65535), MAX_JSON_BODY_BYTES are supported. APP_ENV is informational, not a debug switch. Never commit .env.

Application.configure registers AppConfig, then service providers, then application services. It freezes the container and route registrations before serving. Providers register synchronously without opening resources; boot asynchronously once, in declared order; shutdown in reverse order, including cleanup after partial boot failures. Do not call lifecycle methods recursively from a provider. A closed/failed app is not reusable. Call app.shutdown rather than closing its raw HttpServer if using providers. The legacy maxJsonBodyBytes override is still accepted.

Console: help, about, route:list, serve (default) and explicitly registered ConsoleCommand callbacks. Built-ins accept no additional arguments; settings come from config. Custom commands boot and shut down the application; use a fresh instance per execution. CLI serve listens for SIGINT and, on Unix, SIGTERM. It drains accepted requests and closes providers within a bounded deadline. The supervised server supports several isolates, private metrics and process-level failure handling; see [runtime](runtime.md). Dart Futures are not forcibly cancelled.

Import package:laravel_dart_framework/testing.dart for TestClient, which starts an ephemeral loopback server and exposes HTTP response status, body, headers and JSON decoding. Always close the client in tearDown.
