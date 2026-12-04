import 'dart:io';

/// Immutable configuration inputs. Process variables override .env values.
final class Environment {
  Environment(Map<String, String> values)
      : _values = Map.unmodifiable(values);

  final Map<String, String> _values;

  factory Environment.load({
    String? path = '.env',
    Map<String, String>? process,
    Map<String, String> overrides = const {},
  }) {
    final file = path == null ? null : File(path);
    final local = file != null && file.existsSync()
        ? parse(file.readAsStringSync())
        : const <String, String>{};
    return Environment({
      ...local,
      ...(process ?? Platform.environment),
      ...overrides,
    });
  }

  /// Strict subset: NAME=value, whole-line comments and literal quoted values.
  /// No interpolation, escapes, shell execution or multiline values.
  static Map<String, String> parse(String source) {
    final values = <String, String>{};
    final lines = source.split('\n');
    final keyPattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final equals = line.indexOf('=');
      if (equals <= 0) {
        throw FormatException('Invalid environment line ' + (i + 1).toString());
      }
      final key = line.substring(0, equals).trim();
      if (!keyPattern.hasMatch(key) || values.containsKey(key)) {
        throw FormatException('Invalid or duplicate environment key on line ' +
            (i + 1).toString());
      }
      var value = line.substring(equals + 1).trim();
      if (value.startsWith('"') || value.startsWith("'")) {
        final quote = value[0];
        if (value.length < 2 ||
            !value.endsWith(quote) ||
            value.substring(1, value.length - 1).contains(quote)) {
          throw FormatException('Invalid quoted value on line ' +
              (i + 1).toString());
        }
        value = value.substring(1, value.length - 1);
      }
      values[key] = value;
    }
    return Map.unmodifiable(values);
  }

  String? get(String key) => _values[key];

  String string(String key, {required String fallback}) =>
      _values[key] ?? fallback;

  int integer(String key, {required int fallback}) {
    final raw = _values[key];
    if (raw == null) return fallback;
    final value = RegExp(r'^[0-9]+$').hasMatch(raw) ? int.tryParse(raw) : null;
    if (value == null) throw FormatException('Invalid integer: $key');
    return value;
  }
}

/// Validated settings, separate from process globals for testing and AOT.
final class AppConfig {
  AppConfig({
    this.name = 'Laravel Dart',
    this.environment = 'local',
    this.host = '127.0.0.1',
    this.port = 8080,
    this.maxJsonBodyBytes = 1048576,
  }) {
    if (name.trim().isEmpty || environment.trim().isEmpty) {
      throw const FormatException('APP_NAME and APP_ENV must not be empty.');
    }
    if (InternetAddress.tryParse(host) == null) {
      throw const FormatException('HOST must be a numeric IP address.');
    }
    if (port < 1 || port > 65535) {
      throw const FormatException('PORT must be between 1 and 65535.');
    }
    if (maxJsonBodyBytes <= 0) {
      throw const FormatException('MAX_JSON_BODY_BYTES must be positive.');
    }
  }

  factory AppConfig.fromEnvironment(Environment env) => AppConfig(
        name: env.string('APP_NAME', fallback: 'Laravel Dart'),
        environment: env.string('APP_ENV', fallback: 'local'),
        host: env.string('HOST', fallback: '127.0.0.1'),
        port: env.integer('PORT', fallback: 8080),
        maxJsonBodyBytes:
            env.integer('MAX_JSON_BODY_BYTES', fallback: 1048576),
      );

  final String name;
  final String environment;
  final String host;
  final int port;
  final int maxJsonBodyBytes;

  InternetAddress get address => InternetAddress(host);
}
