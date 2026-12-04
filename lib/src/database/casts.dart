/// Explicit storage casts for PostgreSQL, SQLite and MySQL.
/// Do not cast financial DECIMAL values to double.
abstract final class Casts {
  static int integer(Object? value) {
    if (value is int) return value;
    if (value is String && RegExp(r'^-?[0-9]+$').hasMatch(value)) {
      final parsed = int.tryParse(value);
      if (parsed != null) return parsed;
    }
    throw const FormatException('Invalid integer column.');
  }

  static bool boolean(Object? value) {
    if (value is bool) return value;
    if (value == 1 || value == '1') return true;
    if (value == 0 || value == '0') return false;
    throw const FormatException('Invalid boolean column.');
  }

  static String string(Object? value) {
    if (value is String) return value;
    throw const FormatException('Invalid text column.');
  }

  /// Naive SQL timestamps are interpreted as UTC by application convention.
  static DateTime utcDateTime(Object? value) {
    if (value is DateTime) return value.toUtc();
    if (value is String) {
      final normalized = value.replaceFirst(' ', 'T');
      final hasOffset = RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(normalized);
      final parsed = DateTime.tryParse(
        hasOffset ? normalized : normalized + 'Z',
      );
      if (parsed != null) return parsed.toUtc();
    }
    throw const FormatException('Invalid timestamp column.');
  }

  static String decimal(Object? value) {
    if (value is int) return value.toString();
    if (value is String && RegExp(r'^-?[0-9]+(\.[0-9]+)?$').hasMatch(value)) {
      return value;
    }
    throw const FormatException('Expected an exact decimal string or integer.');
  }

  static T? nullable<T>(Object? value, T Function(Object?) cast) =>
      value == null ? null : cast(value);
}
