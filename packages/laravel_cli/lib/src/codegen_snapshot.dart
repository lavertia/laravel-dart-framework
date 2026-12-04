// GENERATED from packages/laravel_codegen/lib/src/generator.dart.
// Run tool/sync_embedded.dart; do not maintain a separate implementation.
import 'dart:convert';

/// A contract problem. The message never includes raw field values or payloads.
final class ContractFormatException implements Exception {
  const ContractFormatException(this.message);
  final String message;
  @override
  String toString() => 'ContractFormatException: $message';
}

final class GeneratedClient {
  GeneratedClient(Map<String, String> files) : files = Map.unmodifiable(files);
  final Map<String, String> files;
}

/// Deterministic, offline generation. No filesystem or network side effects.
/// The intentionally small JSON grammar is not a generic OpenAPI importer.
final class DartClientGenerator {
  static const maxSchemaBytes = 262144;

  GeneratedClient generate(String source) {
    if (utf8.encode(source).length > maxSchemaBytes) {
      throw const ContractFormatException('Contract exceeds 256 KiB.');
    }
    _boundNesting(source);
    Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const ContractFormatException('Contract must contain valid JSON.');
    }
    final schema = _map(decoded, 'Contract must be a JSON object.');
    _keys(schema, const {'version', 'client', 'models', 'endpoints'});
    if (schema['version'] != 1) {
      throw const ContractFormatException(
        'Only contract version 1 is supported.',
      );
    }
    final client = _typeName(schema['client'] ?? 'GeneratedApi');
    final models = _list(
      schema['models'],
      64,
      'Contract requires 1–64 models.',
    ).map(_model).toList(growable: false);
    final names = models.map((model) => model.name).toSet();
    if (models.isEmpty ||
        names.length != models.length ||
        names.contains(client)) {
      throw const ContractFormatException(
        'Model and client names must be distinct.',
      );
    }
    for (final model in models) {
      for (final field in model.fields) _checkType(field.type, names);
    }
    _validateGraph(models);
    final endpoints = _list(
      schema['endpoints'],
      128,
      'Contract requires an endpoints array (maximum 128).',
    ).map((value) => _endpoint(value, names)).toList(growable: false);
    if (endpoints.map((value) => value.name).toSet().length !=
        endpoints.length) {
      throw const ContractFormatException('Endpoint names must be distinct.');
    }
    final files = {
      'models.dart': _models(models),
      'api_client.dart': _client(client, endpoints),
      'README.md':
          '# Generated Dart client\n\n'
          'Generated deterministically from the explicit version 1 Laravel Dart JSON contract. '
          'Do not edit generated files. This is not a generic OpenAPI import.\n\n'
          'Import `api_client.dart`, construct `$client` with an explicitly configured '
          '`LaravelClient`, and use its typed endpoint methods. Add the optional '
          '`laravel_client` package to the consuming application. The DTO module itself '
          'uses only Dart core libraries. No Flutter or backend framework dependency is generated.\n\n'
          'Integer fields must be safe JavaScript integers; represent larger identifiers as strings. '
          'Optional fields are nullable and omitted from serialized JSON when null. '
          'Lists are bounded to 10,000 entries when decoded. Authentication defaults to true '
          'per endpoint; tokens are supplied by the client/session layer, never this contract.\n',
    };
    if (files.values.fold<int>(
          0,
          (sum, value) => sum + utf8.encode(value).length,
        ) >
        2097152) {
      throw const ContractFormatException('Generated output exceeds 2 MiB.');
    }
    return GeneratedClient(files);
  }

  static void _boundNesting(String source) {
    var depth = 0, quoted = false, escaped = false;
    for (final code in source.codeUnits) {
      if (quoted) {
        if (escaped) {
          escaped = false;
          continue;
        }
        if (code == 92) {
          escaped = true;
          continue;
        }
        if (code == 34) quoted = false;
      } else if (code == 34) {
        quoted = true;
      } else if (code == 123 || code == 91) {
        if (++depth > 32)
          throw const ContractFormatException(
            'Contract nesting exceeds 32 levels.',
          );
      } else if (code == 125 || code == 93) {
        depth--;
      }
    }
  }

  static Map<String, Object?> _map(Object? value, String message) {
    if (value is! Map<String, Object?>) throw ContractFormatException(message);
    return value;
  }

  static List<Object?> _list(Object? value, int max, String message) {
    if (value is! List<Object?> || value.length > max)
      throw ContractFormatException(message);
    return value;
  }

  static void _keys(Map<String, Object?> value, Set<String> allowed) {
    if (value.keys.any((key) => !allowed.contains(key))) {
      throw const ContractFormatException('Unknown contract property.');
    }
  }

  static const _reserved = {
    'abstract',
    'as',
    'assert',
    'async',
    'await',
    'base',
    'break',
    'case',
    'catch',
    'class',
    'const',
    'continue',
    'covariant',
    'default',
    'deferred',
    'do',
    'dynamic',
    'else',
    'enum',
    'export',
    'extends',
    'extension',
    'external',
    'factory',
    'false',
    'final',
    'finally',
    'for',
    'Function',
    'get',
    'hide',
    'if',
    'implements',
    'import',
    'in',
    'interface',
    'is',
    'late',
    'library',
    'mixin',
    'new',
    'null',
    'of',
    'on',
    'operator',
    'part',
    'required',
    'rethrow',
    'return',
    'sealed',
    'set',
    'show',
    'static',
    'super',
    'switch',
    'sync',
    'this',
    'throw',
    'true',
    'try',
    'typedef',
    'var',
    'void',
    'when',
    'while',
    'with',
    'yield',
    'fromJson',
    'toJson',
    'hashCode',
    'runtimeType',
    'noSuchMethod',
    'toString',
    'readContractObject',
    'readContractString',
    'readContractInt',
    'readContractDouble',
    'readContractBool',
    'readContractList',
  };
  static String _name(Object? value) {
    if (value is! String ||
        !RegExp(r'^[a-z][A-Za-z0-9]{0,63}$').hasMatch(value) ||
        _reserved.contains(value)) {
      throw const ContractFormatException(
        'Use a nonreserved lowerCamelCase member name.',
      );
    }
    return value;
  }

  static String _typeName(Object? value) {
    if (value is! String ||
        !RegExp(r'^[A-Z][A-Za-z0-9]{0,63}$').hasMatch(value) ||
        {
          'Object',
          'String',
          'List',
          'Map',
          'Set',
          'DateTime',
          'Future',
          'Type',
          'Function',
          'Never',
          'Null',
          'LaravelClient',
          'FormatException',
          'GeneratedClient',
          'Uri',
        }.contains(value)) {
      throw const ContractFormatException(
        'Use a nonreserved UpperCamelCase type name.',
      );
    }
    return value;
  }

  static bool _bool(Object? value, bool fallback) {
    if (value == null) return fallback;
    if (value is! bool)
      throw const ContractFormatException(
        'Expected a boolean contract option.',
      );
    return value;
  }

  static _Field _field(Object? value, {bool requiredDefault = true}) {
    final map = _map(value, 'A field must be an object.');
    _keys(map, const {'name', 'type', 'required', 'wire'});
    final type = map['type'];
    if (type is! String ||
        type.length > 80 ||
        !RegExp(
          r'^(?:string|int|double|bool|[A-Z][A-Za-z0-9]{0,63}|list<(?:string|int|double|bool|[A-Z][A-Za-z0-9]{0,63})>)$',
        ).hasMatch(type)) {
      throw const ContractFormatException('Unsupported field type.');
    }
    final name = _name(map['name']);
    final wire = map['wire'] ?? name;
    if (wire is! String ||
        !RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$').hasMatch(wire) ||
        {'__proto__', 'prototype', 'constructor'}.contains(wire)) {
      throw const ContractFormatException('Invalid JSON field name.');
    }
    return _Field(name, type, _bool(map['required'], requiredDefault), wire);
  }

  static _Model _model(Object? value) {
    final map = _map(value, 'A model must be an object.');
    _keys(map, const {'name', 'fields'});
    final fields = _list(
      map['fields'],
      64,
      'A model requires 1–64 fields.',
    ).map(_field).toList(growable: false);
    if (fields.isEmpty ||
        fields.map((field) => field.name).toSet().length != fields.length ||
        fields.map((field) => field.wire).toSet().length != fields.length) {
      throw const ContractFormatException(
        'Model fields must be nonempty and distinct.',
      );
    }
    return _Model(_typeName(map['name']), fields);
  }

  static void _checkType(String type, Set<String> models) {
    if (type.startsWith('list<')) type = type.substring(5, type.length - 1);
    if (!{'string', 'int', 'double', 'bool'}.contains(type) &&
        !models.contains(type)) {
      throw const ContractFormatException('A referenced model is not defined.');
    }
  }

  static void _validateGraph(List<_Model> models) {
    final byName = {for (final model in models) model.name: model};
    final depths = <String, int>{};
    int depth(String name, Set<String> ancestors) {
      if (ancestors.contains(name)) {
        throw const ContractFormatException(
          'Model graphs must be acyclic and at most 16 levels deep.',
        );
      }
      final cached = depths[name];
      if (cached != null) return cached;
      var result = 1;
      for (final field in byName[name]!.fields) {
        final next = field.type.startsWith('list<')
            ? field.type.substring(5, field.type.length - 1)
            : field.type;
        if (byName.containsKey(next)) {
          final child = 1 + depth(next, {...ancestors, name});
          if (child > result) result = child;
        }
      }
      if (result > 16)
        throw const ContractFormatException(
          'Model graphs must be acyclic and at most 16 levels deep.',
        );
      depths[name] = result;
      return result;
    }

    for (final model in models) depth(model.name, {});
  }

  static _Endpoint _endpoint(Object? value, Set<String> models) {
    final map = _map(value, 'An endpoint must be an object.');
    _keys(map, const {
      'name',
      'method',
      'path',
      'response',
      'request',
      'pathParameters',
      'queryParameters',
      'authenticated',
    });
    final method = map['method'],
        path = map['path'],
        response = map['response'],
        request = map['request'];
    if (method is! String ||
        !{'GET', 'POST', 'PUT', 'PATCH', 'DELETE'}.contains(method)) {
      throw const ContractFormatException('Unsupported HTTP method.');
    }
    if (path is! String ||
        path.length > 240 ||
        !path.startsWith('/') ||
        path.startsWith('//') ||
        !RegExp(
          r'^/(?:[A-Za-z0-9._~-]+|\{[a-z][A-Za-z0-9]{0,63}\})(?:/(?:[A-Za-z0-9._~-]+|\{[a-z][A-Za-z0-9]{0,63}\}))*$',
        ).hasMatch(path) ||
        path.split('/').any((segment) => segment == '.' || segment == '..')) {
      throw const ContractFormatException(
        'Endpoint path must be a bounded same-origin template.',
      );
    }
    if (response is! String)
      throw const ContractFormatException(
        'Endpoint response type is required.',
      );
    if (response != 'void') {
      if (!RegExp(
        r'^(?:string|int|double|bool|[A-Z][A-Za-z0-9]{0,63}|list<(?:string|int|double|bool|[A-Z][A-Za-z0-9]{0,63})>)$',
      ).hasMatch(response)) {
        throw const ContractFormatException('Unsupported response type.');
      }
      _checkType(response, models);
    }
    if (request != null &&
        (request is! String || !models.contains(request) || method == 'GET')) {
      throw const ContractFormatException(
        'Request must name a model on a mutation endpoint.',
      );
    }
    final parameters = _list(
      map['pathParameters'] ?? [],
      16,
      'Too many path parameters.',
    ).map(_field).toList(growable: false);
    final queries =
        _list(map['queryParameters'] ?? [], 32, 'Too many query parameters.')
            .map((field) => _field(field, requiredDefault: false))
            .toList(growable: false);
    final placeholders = RegExp(
      r'\{([a-z][A-Za-z0-9]*)\}',
    ).allMatches(path).map((match) => match.group(1)!).toList();
    final parameterNames = parameters.map((field) => field.name).toSet();
    if (parameters.any(
          (field) =>
              !field.required ||
              field.wire != field.name ||
              !{'string', 'int'}.contains(field.type),
        ) ||
        parameterNames.length != parameters.length ||
        placeholders.toSet().length != placeholders.length ||
        placeholders.length != parameterNames.length ||
        !parameterNames.containsAll(placeholders)) {
      throw const ContractFormatException(
        'Path parameters must match placeholders with required string/int types.',
      );
    }
    if ([...parameters, ...queries].any(
          (field) => {
            'body',
            'raw',
            'query',
            'authenticated',
            'client',
          }.contains(field.name),
        ) ||
        queries.map((field) => field.wire).toSet().length != queries.length ||
        queries.any(
          (field) => !{'string', 'int', 'double', 'bool'}.contains(field.type),
        ) ||
        {...parameterNames, ...queries.map((field) => field.name)}.length !=
            parameters.length + queries.length) {
      throw const ContractFormatException(
        'Query parameters must be distinct primitive fields.',
      );
    }
    final name = _name(map['name']);
    if (name == 'client')
      throw const ContractFormatException('Reserved endpoint member name.');
    return _Endpoint(
      name,
      method,
      path,
      response,
      request as String?,
      parameters,
      queries,
      _bool(map['authenticated'], true),
    );
  }

  static String _dart(String type) {
    if (type.startsWith('list<'))
      return 'List<${_dart(type.substring(5, type.length - 1))}>';
    return type == 'string' ? 'String' : type;
  }

  static String _read(String type, String value, String label) {
    if (type.startsWith('list<')) {
      final child = type.substring(5, type.length - 1);
      return 'readContractList<${_dart(child)}>($value, (item) => ${_read(child, 'item', label)}, \'$label\')';
    }
    return switch (type) {
      'string' => 'readContractString($value, \'$label\')',
      'int' => 'readContractInt($value, \'$label\')',
      'double' => 'readContractDouble($value, \'$label\')',
      'bool' => 'readContractBool($value, \'$label\')',
      _ => '$type.fromJson($value)',
    };
  }

  static String _encode(String type, String value) {
    if (type.startsWith('list<')) {
      final child = type.substring(5, type.length - 1);
      return '$value.map((item) => ${_encode(child, 'item')}).toList(growable: false)';
    }
    return {'string', 'int', 'double', 'bool'}.contains(type)
        ? value
        : '$value.toJson()';
  }

  static const _header =
      '// GENERATED by laravel_codegen contract v1. Do not edit.\n\n';
  static String _models(List<_Model> models) {
    final out = StringBuffer(_header);
    for (final model in models) {
      out.writeln('final class ${model.name} {');
      out.writeln(
        '  const ${model.name}({${model.fields.map((field) => '${field.required ? 'required ' : ''}this.${field.name}').join(', ')}});',
      );
      for (final field in model.fields)
        out.writeln(
          '  final ${_dart(field.type)}${field.required ? '' : '?'} ${field.name};',
        );
      out.writeln('  factory ${model.name}.fromJson(Object? value) {');
      out.writeln(
        '    final json = readContractObject(value, \'${model.name}\');',
      );
      out.writeln('    return ${model.name}(');
      for (final field in model.fields) {
        final source = "json['${field.wire}']",
            read = _read(
              field.type,
              "json['${field.wire}']",
              '${model.name}.${field.name}',
            );
        out.writeln(
          '      ${field.name}: ${field.required ? read : '$source == null ? null : $read'},',
        );
      }
      out.writeln('    );\n  }');
      out.writeln('  Map<String, Object?> toJson() => {');
      for (final field in model.fields) {
        out.writeln(
          "    ${field.required ? '' : 'if (${field.name} != null) '}'${field.wire}': ${_encode(field.type, '${field.name}${field.required || {'string', 'int', 'double', 'bool'}.contains(field.type) ? '' : '!'}')},",
        );
      }
      out.writeln('  };\n}\n');
    }
    out.write(_readers);
    return out.toString();
  }

  static String _client(String name, List<_Endpoint> endpoints) {
    final out = StringBuffer(_header);
    out.writeln(
      "import 'package:laravel_client/laravel_client.dart' show LaravelClient;",
    );
    if (endpoints.any(
      (endpoint) => endpoint.response != 'void' || endpoint.request != null,
    )) {
      out.writeln("import 'models.dart';");
    }
    out.writeln("export 'models.dart';\n");
    out.writeln(
      'final class $name {\n  const $name(this.client);\n  final LaravelClient client;',
    );
    for (final endpoint in endpoints) {
      final args = <String>[
        for (final field in endpoint.parameters)
          'required ${_dart(field.type)} ${field.name}',
        if (endpoint.request != null) 'required ${endpoint.request} body',
        for (final field in endpoint.query)
          '${field.required ? 'required ' : ''}${_dart(field.type)}${field.required ? '' : '?'} ${field.name}',
      ];
      final path = endpoint.path.replaceAllMapped(
        RegExp(r'\{([a-z][A-Za-z0-9]*)\}'),
        (match) => '\${_contractSegment(${match.group(1)}.toString())}',
      );
      out.writeln(
        '  Future<${_dart(endpoint.response)}> ${endpoint.name}(${args.isEmpty ? '' : '{${args.join(', ')}}'}) async {',
      );
      out.writeln(
        "    final raw = await client.requestJson('${endpoint.method}', '$path',",
      );
      if (endpoint.request != null) out.writeln('      body: body.toJson(),');
      if (endpoint.query.isNotEmpty) {
        out.writeln('      query: {');
        for (final field in endpoint.query)
          out.writeln(
            "        ${field.required ? '' : 'if (${field.name} != null) '}'${field.wire}': ${field.name}.toString(),",
          );
        out.writeln('      },');
      }
      out.writeln('      authenticated: ${endpoint.authenticated},\n    );');
      if (endpoint.response == 'void') {
        out.writeln(
          "    if (raw != null) throw const FormatException('Expected an empty response.');",
        );
      } else {
        out.writeln(
          '    return ${_read(endpoint.response, 'raw', endpoint.name)};',
        );
      }
      out.writeln('  }');
    }
    out.writeln('}\n');
    if (endpoints.any((endpoint) => endpoint.parameters.isNotEmpty)) {
      out.write(r'''String _contractSegment(String value) {
  if (value.isEmpty || value.length > 512 || value == '.' || value == '..' ||
      value.contains('/') || value.contains('\\') || value.contains(RegExp(r'[\x00-\x20\x7f]'))) {
    throw const FormatException('Invalid endpoint path parameter.');
  }
  return Uri.encodeComponent(value);
}
''');
    }
    return out.toString();
  }

  static const _readers = r'''
Map<String, Object?> readContractObject(Object? value, String field) {
  if (value is! Map<String, Object?>) throw FormatException('Expected an object: $field.');
  return value;
}
String readContractString(Object? value, String field) {
  if (value is! String) throw FormatException('Expected a string: $field.');
  return value;
}
int readContractInt(Object? value, String field) {
  if (value is! int || value < -9007199254740991 || value > 9007199254740991) {
    throw FormatException('Expected a safe integer: $field.');
  }
  return value;
}
double readContractDouble(Object? value, String field) {
  if (value is! num || !value.isFinite) throw FormatException('Expected a finite number: $field.');
  return value.toDouble();
}
bool readContractBool(Object? value, String field) {
  if (value is! bool) throw FormatException('Expected a boolean: $field.');
  return value;
}
List<T> readContractList<T>(Object? value, T Function(Object?) decode, String field) {
  if (value is! List || value.length > 10000) throw FormatException('Expected a bounded list: $field.');
  return List<T>.unmodifiable(value.map(decode));
}
''';
}

final class _Field {
  const _Field(this.name, this.type, this.required, this.wire);
  final String name, type, wire;
  final bool required;
}

final class _Model {
  const _Model(this.name, this.fields);
  final String name;
  final List<_Field> fields;
}

final class _Endpoint {
  const _Endpoint(
    this.name,
    this.method,
    this.path,
    this.response,
    this.request,
    this.parameters,
    this.query,
    this.authenticated,
  );
  final String name, method, path, response;
  final String? request;
  final List<_Field> parameters, query;
  final bool authenticated;
}
