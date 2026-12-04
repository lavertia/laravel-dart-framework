import 'dart:convert';
import 'package:laravel_contracts/laravel_contracts.dart';
import 'package:test/test.dart';

const userJson = <String, Object?>{
  'id': 1,
  'email': 'member@example.test',
  'role': 'member',
  'email_verified': true,
};
const productJson = <String, Object?>{
  'id': 2,
  'name': 'Coffee',
  'sku': 'COF-1',
  'category_id': 3,
  'category': {'id': 3, 'name': 'Pantry'},
};

void main() {
  test('identity wire contract round-trips without hidden account fields', () {
    final user = UserDto.fromJson(jsonDecode(jsonEncode(userJson)));
    expect(user.emailVerified, isTrue);
    expect(user.toJson(), userJson);
    expect(user.toJson().keys, isNot(contains('token')));
    for (final invalid in [
      null,
      [],
      {...userJson, 'id': '1'},
      {...userJson, 'email_verified': 1},
      {...userJson, 'role': ''},
    ]) {
      expect(
        () => UserDto.fromJson(invalid),
        throwsA(isA<ContractException>()),
      );
    }
  });
  test('identifiers reject values that cannot round-trip exactly on web', () {
    expect(
      ContractJson.integer(ContractJson.maxSafeInteger),
      ContractJson.maxSafeInteger,
    );
    expect(
      () => ContractJson.integer(ContractJson.maxSafeInteger + 1),
      throwsA(isA<ContractException>()),
    );
    expect(
      () => UserDto.fromJson({...userJson, 'id': 0}),
      throwsA(isA<ContractException>()),
    );
    expect(
      () => UserDto.fromJson({...userJson, 'id': 1.5}),
      throwsA(isA<ContractException>()),
    );
  });
  test(
    'product includes optional nested category and preserves actual schema',
    () {
      final product = ProductDto.fromJson(productJson);
      expect(product.category!.name, 'Pantry');
      expect(product.toJson(), productJson);
      expect(product.toJson().keys, isNot(contains('price')));
      final minimal = ProductDto.fromJson({
        'id': 2,
        'name': 'Coffee',
        'sku': 'COF-1',
        'category_id': null,
      });
      expect(minimal.category, isNull);
      expect(minimal.categoryId, isNull);
      expect(
        () => ProductDto.fromJson({...productJson, 'category_id': 4}),
        throwsA(isA<ContractException>()),
      );
    },
  );
  test('page metadata and items are bounded and immutable', () {
    final page = PageDto<ProductDto>.fromJson({
      'data': [productJson],
      'total': 26,
      'current_page': 2,
      'per_page': 25,
      'last_page': 2,
    }, ProductDto.fromJson);
    expect(page.currentPage, 2);
    expect(page.hasPreviousPage, isTrue);
    expect(page.hasNextPage, isFalse);
    expect(() => page.items.clear(), throwsUnsupportedError);
    final empty = PageDto<ProductDto>.fromJson({
      'data': [],
      'total': 0,
      'current_page': 1,
      'per_page': 25,
      'last_page': 1,
    }, ProductDto.fromJson);
    expect(empty.items, isEmpty);
    expect(empty.hasNextPage, isFalse);
    for (final invalid in [
      {
        'data': [],
        'total': 0,
        'current_page': 1,
        'per_page': 25,
        'last_page': 0,
      },
      {
        'data': [],
        'total': 26,
        'current_page': 1,
        'per_page': 25,
        'last_page': 1,
      },
      {
        'data': [productJson],
        'total': 0,
        'current_page': 1,
        'per_page': 25,
        'last_page': 1,
      },
      {
        'data': [],
        'total': 0,
        'current_page': 0,
        'per_page': 25,
        'last_page': 1,
      },
    ]) {
      expect(
        () => PageDto<ProductDto>.fromJson(invalid, ProductDto.fromJson),
        throwsA(isA<ContractException>()),
      );
    }
  });
  test('page arithmetic remains exact at maximum supported integer', () {
    final page = PageDto<Object?>.fromJson({
      'data': [],
      'total': 9007199254740991,
      'current_page': 1,
      'per_page': 100,
      'last_page': 90071992547410,
    }, (value) => value);
    expect(page.hasNextPage, isTrue);
  });
  test(
    'notification time fields use epoch milliseconds and unread metadata',
    () {
      final inbox = NotificationInboxDto.fromJson({
        'data': [
          {
            'id': 'order:1.ready',
            'title': 'Ready',
            'body': '',
            'created_at_ms': 1700000000000,
            'read_at_ms': null,
          },
        ],
        'unread': 12,
      });
      expect(inbox.items.single.isRead, isFalse);
      expect(inbox.items.single.createdAt.isUtc, isTrue);
      expect(
        inbox.items.single.createdAt.millisecondsSinceEpoch,
        1700000000000,
      );
      expect(inbox.unread, 12);
      expect(() => inbox.items.clear(), throwsUnsupportedError);
      expect(
        () => NotificationDto.fromJson({
          'id': '../outside',
          'title': 'Ready',
          'body': '',
          'created_at_ms': 0,
        }),
        throwsA(isA<ContractException>()),
      );
      expect(
        () => NotificationDto.fromJson({
          'id': 'x',
          'title': 'Ready',
          'body': '',
          'created_at_ms': 8640000000000001,
        }),
        throwsA(isA<ContractException>()),
      );
    },
  );
  test('malformed wire exceptions do not echo confidential payloads', () {
    const secret = 'very-secret-value';
    try {
      UserDto.fromJson({'id': secret});
      fail('Expected invalid contract');
    } on ContractException catch (error) {
      expect(error.toString(), isNot(contains(secret)));
    }
  });
}
