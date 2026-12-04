/// Invalid wire data; never includes raw values in diagnostics.
final class ContractException implements Exception {
  const ContractException(this.message);
  final String message;
  @override
  String toString() => 'ContractException: $message';
}

abstract final class ContractJson {
  static const maxSafeInteger = 9007199254740991;
  static Map<String, Object?> object(Object? value) {
    if (value is! Map<String, Object?>)
      throw const ContractException('Expected a JSON object.');
    return value;
  }

  static int integer(Object? value, {int minimum = 0}) {
    if (value is! int || value < minimum || value > maxSafeInteger) {
      throw const ContractException('Expected an exact JSON integer in range.');
    }
    return value;
  }

  static String string(
    Object? value, {
    int maximum = 16384,
    bool empty = false,
  }) {
    if (value is! String ||
        value.length > maximum ||
        (!empty && value.isEmpty)) {
      throw const ContractException('Expected a bounded JSON string.');
    }
    return value;
  }

  static bool boolean(Object? value) {
    if (value is! bool)
      throw const ContractException('Expected a JSON boolean.');
    return value;
  }

  static List<Object?> list(Object? value, {int maximum = 1000}) {
    if (value is! List || value.length > maximum)
      throw const ContractException('Expected a bounded JSON array.');
    return List<Object?>.of(value);
  }
}

final class UserDto {
  const UserDto({
    required this.id,
    required this.email,
    required this.role,
    required this.emailVerified,
  });
  final int id;
  final String email, role;
  final bool emailVerified;
  factory UserDto.fromJson(Object? value) {
    final j = ContractJson.object(value);
    return UserDto(
      id: ContractJson.integer(j['id'], minimum: 1),
      email: ContractJson.string(j['email'], maximum: 191),
      role: ContractJson.string(j['role'], maximum: 64),
      emailVerified: ContractJson.boolean(j['email_verified']),
    );
  }
  Map<String, Object?> toJson() => {
    'id': id,
    'email': email,
    'role': role,
    'email_verified': emailVerified,
  };
}

final class CategoryDto {
  const CategoryDto({required this.id, required this.name});
  final int id;
  final String name;
  factory CategoryDto.fromJson(Object? value) {
    final j = ContractJson.object(value);
    return CategoryDto(
      id: ContractJson.integer(j['id'], minimum: 1),
      name: ContractJson.string(j['name'], maximum: 200),
    );
  }
  Map<String, Object?> toJson() => {'id': id, 'name': name};
}

/// The current catalog has no money/price field; PATCH changes name only.
final class ProductDto {
  const ProductDto({
    required this.id,
    required this.name,
    required this.sku,
    this.categoryId,
    this.category,
  });
  final int id;
  final String name, sku;
  final int? categoryId;
  final CategoryDto? category;
  factory ProductDto.fromJson(Object? value) {
    final j = ContractJson.object(value);
    final categoryId = j['category_id'] == null
        ? null
        : ContractJson.integer(j['category_id'], minimum: 1);
    final category = j['category'] == null
        ? null
        : CategoryDto.fromJson(j['category']);
    if (category != null && category.id != categoryId)
      throw const ContractException('Inconsistent product category.');
    return ProductDto(
      id: ContractJson.integer(j['id'], minimum: 1),
      name: ContractJson.string(j['name'], maximum: 200),
      sku: ContractJson.string(j['sku'], maximum: 64),
      categoryId: categoryId,
      category: category,
    );
  }
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'sku': sku,
    'category_id': categoryId,
    if (category != null) 'category': category!.toJson(),
  };
}

final class PageDto<T> {
  PageDto({
    required Iterable<T> items,
    required this.total,
    required this.currentPage,
    required this.perPage,
    required this.lastPage,
  }) : items = List.unmodifiable(items);
  final List<T> items;
  final int total, currentPage, perPage, lastPage;
  bool get hasNextPage => currentPage < lastPage;
  bool get hasPreviousPage => currentPage > 1;
  factory PageDto.fromJson(Object? value, T Function(Object?) decode) {
    final j = ContractJson.object(value);
    final total = ContractJson.integer(j['total']);
    final page = ContractJson.integer(j['current_page'], minimum: 1);
    final perPage = ContractJson.integer(j['per_page'], minimum: 1);
    final last = ContractJson.integer(j['last_page'], minimum: 1);
    final expectedLast = total == 0
        ? 1
        : total ~/ perPage + (total % perPage == 0 ? 0 : 1);
    if (perPage > 1000 || page > 1000000 || last != expectedLast) {
      throw const ContractException('Invalid pagination metadata.');
    }
    final items = ContractJson.list(j['data'], maximum: perPage);
    if (items.length > total)
      throw const ContractException('Invalid page item count.');
    return PageDto(
      items: items.map(decode),
      total: total,
      currentPage: page,
      perPage: perPage,
      lastPage: last,
    );
  }
  Map<String, Object?> toJson(Object? Function(T) encode) => {
    'data': items.map(encode).toList(),
    'total': total,
    'current_page': currentPage,
    'per_page': perPage,
    'last_page': lastPage,
  };
}

final class NotificationDto {
  const NotificationDto({
    required this.id,
    required this.title,
    required this.body,
    required this.createdAtMs,
    this.readAtMs,
  });
  final String id, title, body;
  final int createdAtMs;
  final int? readAtMs;
  bool get isRead => readAtMs != null;
  DateTime get createdAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAtMs, isUtc: true);
  DateTime? get readAt => readAtMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(readAtMs!, isUtc: true);
  factory NotificationDto.fromJson(Object? value) {
    final j = ContractJson.object(value);
    final id = ContractJson.string(j['id'], maximum: 128);
    if (!RegExp(r'^[A-Za-z0-9:._-]{1,128}$').hasMatch(id))
      throw const ContractException('Invalid notification identifier.');
    final created = ContractJson.integer(j['created_at_ms']);
    final read = j['read_at_ms'] == null
        ? null
        : ContractJson.integer(j['read_at_ms']);
    if (created > 8640000000000000 || (read != null && read > 8640000000000000))
      throw const ContractException('Invalid notification timestamp.');
    return NotificationDto(
      id: id,
      title: ContractJson.string(j['title'], maximum: 200),
      body: ContractJson.string(j['body'], empty: true),
      createdAtMs: created,
      readAtMs: read,
    );
  }
  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'body': body,
    'created_at_ms': createdAtMs,
    'read_at_ms': readAtMs,
  };
}

/// Current inbox is a bounded first page, not a cursor/pagination API.
final class NotificationInboxDto {
  NotificationInboxDto({
    required Iterable<NotificationDto> items,
    required this.unread,
  }) : items = List.unmodifiable(items);
  final List<NotificationDto> items;
  final int unread;
  factory NotificationInboxDto.fromJson(Object? value) {
    final j = ContractJson.object(value);
    return NotificationInboxDto(
      items: ContractJson.list(
        j['data'],
        maximum: 100,
      ).map(NotificationDto.fromJson),
      unread: ContractJson.integer(j['unread']),
    );
  }
  Map<String, Object?> toJson() => {
    'data': items.map((item) => item.toJson()).toList(),
    'unread': unread,
  };
}
