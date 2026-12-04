import 'http.dart';

final class ValidationFailure extends HttpFailure {
  ValidationFailure(Map<String, List<String>> errors)
      : super(422, 'The supplied data is invalid.', details: errors);
}

final class Input {
  Input(this._data);
  final Map<String, Object?> _data;
  final Map<String, List<String>> _errors = {};

  String? string(String key, {int min = 1, int? max}) {
    final value = _data[key];
    if (value is! String ||
        value.trim().length < min ||
        (max != null && value.length > max)) {
      _errors[key] = ['Must be a string with a valid length.'];
      return null;
    }
    return value;
  }

  int? integer(String key, {int? min, int? max}) {
    final value = _data[key];
    if (value is! int ||
        (min != null && value < min) ||
        (max != null && value > max)) {
      _errors[key] = ['Must be an integer within the allowed range.'];
      return null;
    }
    return value;
  }

  void validate() {
    if (_errors.isNotEmpty) {
      throw ValidationFailure(Map.unmodifiable(_errors));
    }
  }
}
