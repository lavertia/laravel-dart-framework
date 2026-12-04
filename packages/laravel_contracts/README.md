# laravel_contracts

Optional pure Dart wire contracts for the Laravel Dart starter. This package has no runtime dependencies and does not import Flutter, the server framework, database drivers, or the ORM.

Version: `0.1.0-dev.1`. Dart SDK: `>=3.10.0 <4.0.0`. It is not published to pub.dev (`publish_to: none`). No separate code license grant is declared by this package; a license for the documentation repository should not be assumed to cover framework code.

The current contracts describe the actual starter API:

- `UserDto`: id, email, role, emailVerified.
- `ProductDto`: id, name, sku, optional categoryId and nested category. The starter has no money, price, or currency field.
- `CategoryDto`: id and name.
- `PageDto<T>`: immutable items and validated pagination metadata.
- `NotificationDto`: id, title, body, created/read epoch-millisecond timestamps.
- `NotificationInboxDto`: bounded items and unread count; no invented cursor interface.

```dart
import 'package:laravel_contracts/laravel_contracts.dart';

final product = ProductDto.fromJson({
  'id': 1,
  'name': 'Coffee',
  'sku': 'COF',
  'category_id': null,
});

final wire = product.toJson();
```

Use `fromJson` at untrusted wire boundaries. Parsing rejects wrong types, missing required fields, excessive string/array lengths, inconsistent pagination/category relationships, and integers above `2^53 - 1`, preserving exact values across native Dart and JavaScript. Constructors are convenient trusted-code value constructors; they do not replace wire validation. `ContractException` diagnostics do not include rejected values.

`ContractJson` provides the same strict object, array, string, integer, and boolean parsers to generated contracts. Additional application fields belong in explicit application DTOs. Unknown server fields are ignored for forward compatibility; existing fields keep their checked types.

The optional `laravel_client` reexports these contracts. In an application using that client, import `package:laravel_client/laravel_client.dart` once. To consume contracts independently from Git, point a Git dependency at `packages/laravel_contracts` and pin the reviewed framework commit.

## Verify

```bash
dart pub get
dart format --output=none --set-exit-if-changed lib test
dart analyze
dart test
dart test -p chrome
```

The browser run checks that safe-integer and pagination arithmetic behaves consistently under Dart's JavaScript compiler. Chrome/Chromium is required for that command.
