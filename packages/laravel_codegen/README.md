# Laravel Dart code generation

Optional pure-Dart package, version `0.1.0-dev.1`. No Flutter, server framework,
network, or filesystem dependencies. This is an explicit bounded JSON contract
format, **not an OpenAPI importer**.

```dart
import 'package:laravel_codegen/laravel_codegen.dart';

final generated = DartClientGenerator().generate(schemaJson);
// generated.files: models.dart, api_client.dart, README.md
```

The CLI integrates the same generated engine snapshot:

```bash
laravel generate:client --schema contracts/catalog.json --output lib/generated
laravel generate:client --schema contracts/catalog.json --output lib/generated --dry-run
```

Generation is deterministic and offline. The CLI refuses to replace existing
output unless every existing generated file is byte-identical; choose a new
directory to review a changed contract. Target parent directories must already
exist and be ordinary directories. Formatting or editing generated files changes
their bytes; use a new output directory when regenerating them. No credentials
belong in a contract.

## Version 1 contract

See `example/catalog.contract.json`. Top-level properties are `version: 1`,
optional `client` (default `GeneratedApi`), `models`, and `endpoints`.

- Models: `name` and `fields`; each field has `name`, `type`, optional `required`
  (default true), and optional `wire` for a JSON key such as `category_id`. Optional fields are nullable and omitted on serialization
  when null. Model names are UpperCamelCase and members lowerCamelCase.
- Types: `string`, `int`, `double`, `bool`, a declared model name, or
  `list<T>` of one supported scalar/model type. Integers decode only within
  JavaScript's safe integer range; use strings for larger identifiers.
- Endpoints: `name`, uppercase `method`, root-relative `path`, `response`,
  optional model `request`, `pathParameters`, `queryParameters`, and
  `authenticated` (default true). `response` supports the same types plus `void`.
- Path parameters must exactly match `{name}` placeholders, be required, and
  use `string`/`int`. Query parameters use primitive types and default optional.
  Bodies are typed models and cannot be declared on GET.

Unknown properties, reserved names, unknown model references, recursive or
more-than-16-level model graphs, arbitrary URLs, unsafe path segments, unknown
HTTP methods, excessive counts, and schemas over 256 KiB fail closed. JSON
nesting is capped at 32; model/field/endpoint limits are 64/64/128. Decoded lists
are limited to 10,000 values. Error messages omit source payloads.

Generated DTOs use Dart core libraries. Generated API methods depend on the
optional `laravel_client` package and its `requestJson` contract. Configure the
client's trusted base URL and session/token store yourself. The generated code
does not provide authentication, server authorization, retries, or backend
routes. Its schema must match the server's actual JSON envelopes.

No nullable-required distinction, unions, enums, dynamic additional properties,
recursive models, files, multipart uploads, arbitrary schema imports, naming
transforms, or OpenAPI compatibility is claimed.
