import 'dart:convert';
import 'dart:io';

import 'package:laravel_codegen/laravel_codegen.dart';
import 'package:test/test.dart';

Map<String, Object?> contract() => {
  'version': 1,
  'client': 'CatalogApi',
  'models': [
    {
      'name': 'ProductDto',
      'fields': [
        {'name': 'id', 'type': 'int'},
        {'name': 'name', 'type': 'string'},
        {
          'name': 'categoryId',
          'wire': 'category_id',
          'type': 'int',
          'required': false,
        },
        {'name': 'labels', 'type': 'list<string>', 'required': false},
      ],
    },
  ],
  'endpoints': [
    {
      'name': 'product',
      'method': 'GET',
      'path': '/api/products/{id}',
      'pathParameters': [
        {'name': 'id', 'type': 'int'},
      ],
      'queryParameters': [
        {'name': 'perPage', 'wire': 'per_page', 'type': 'int'},
      ],
      'response': 'ProductDto',
    },
  ],
};

void main() {
  final generator = DartClientGenerator();
  test(
    'deterministic typed output preserves wire keys and safe endpoint interpolation',
    () {
      final source = jsonEncode(contract());
      final first = generator.generate(source).files;
      expect(first, generator.generate(source).files);
      expect(first['models.dart'], contains("json['category_id']"));
      expect(
        first['api_client.dart'],
        contains("'per_page': perPage.toString()"),
      );
      expect(
        first['api_client.dart'],
        contains(r'${_contractSegment(id.toString())}'),
      );
      expect(first['api_client.dart'], contains('authenticated: true'));
      expect(first['models.dart'], isNot(contains('package:')));
    },
  );

  test(
    'rejects unsafe URLs, unbound parameters, reserved variables and unknown fields',
    () {
      for (final change in <Map<String, Object?>>[
        {'path': 'https://attacker.example/api'},
        {'path': '/api/../secret'},
        {'path': '/api/{other}'},
        {'method': 'TRACE'},
        {'name': 'client'},
        {'name': 'readContractInt'},
        {'dangerous': 'secret-value'},
        {
          'pathParameters': [
            {'name': 'id', 'type': 'string'},
            {'name': 'raw', 'type': 'string'},
          ],
        },
      ]) {
        final schema =
            jsonDecode(jsonEncode(contract())) as Map<String, dynamic>;
        (schema['endpoints'] as List)[0] = {
          ...(schema['endpoints'] as List).first as Map,
          ...change,
        };
        expect(
          () => generator.generate(jsonEncode(schema)),
          throwsA(isA<ContractFormatException>()),
        );
      }
    },
  );

  test(
    'rejects cyclic graphs, unknown models, excessive sizes and nesting',
    () {
      final schema = contract();
      schema['models'] = [
        {
          'name': 'ProductDto',
          'fields': [
            {'name': 'child', 'type': 'ProductDto'},
          ],
        },
      ];
      expect(
        () => generator.generate(jsonEncode(schema)),
        throwsA(isA<ContractFormatException>()),
      );
      schema['models'] = [
        {
          'name': 'ProductDto',
          'fields': [
            {'name': 'child', 'type': 'Missing'},
          ],
        },
      ];
      expect(
        () => generator.generate(jsonEncode(schema)),
        throwsA(isA<ContractFormatException>()),
      );
      expect(
        () => generator.generate(' ' * 262145),
        throwsA(isA<ContractFormatException>()),
      );
      expect(
        () => generator.generate('[' * 33 + ']' * 33),
        throwsA(isA<ContractFormatException>()),
      );
    },
  );

  test('generated DTOs execute and reject malformed wire data', () async {
    final directory = await Directory.systemTemp.createTemp(
      'laravel-codegen-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    await File('${directory.path}/models.dart').writeAsString(
      generator.generate(jsonEncode(contract())).files['models.dart']!,
    );
    await File('${directory.path}/verify.dart').writeAsString(r'''
import 'models.dart';
void main() {
  final product = ProductDto.fromJson({'id':1,'name':'Desk','category_id':4,'labels':['a']});
  if(product.categoryId != 4 || product.toJson()['category_id'] != 4) throw StateError('Wire field mapping failed.');
  if(ProductDto.fromJson({'id':2,'name':'Chair'}).toJson().containsKey('category_id')) throw StateError('Optional field should be omitted.');
  for(final value in [ {'id':'1','name':'Desk'}, {'id':9007199254740992,'name':'Desk'}, {'id':1,'name':null}, {'id':1,'name':'Desk','labels':[1]} ]) {
    var rejected = false;
    try { ProductDto.fromJson(value); } on FormatException { rejected = true; }
    if(!rejected) throw StateError('Malformed data accepted.');
  }
}
''');
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      '${directory.path}/verify.dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test(
    'generated endpoints execute against the actual optional HTTP client',
    () async {
      final schema = jsonDecode(jsonEncode(contract())) as Map<String, dynamic>;
      final first = (schema['endpoints'] as List).first as Map<String, dynamic>;
      first['pathParameters'] = [
        {'name': 'id', 'type': 'string'},
      ];
      (schema['endpoints'] as List).addAll([
        {
          'name': 'save',
          'method': 'POST',
          'path': '/api/products',
          'request': 'ProductDto',
          'response': 'ProductDto',
          'authenticated': false,
        },
        {
          'name': 'remove',
          'method': 'DELETE',
          'path': '/api/products/{id}',
          'pathParameters': [
            {'name': 'id', 'type': 'int'},
          ],
          'response': 'void',
        },
      ]);
      final directory = await Directory.systemTemp.createTemp(
        'laravel-codegen-api-',
      );
      addTearDown(() => directory.delete(recursive: true));
      for (final entry
          in generator.generate(jsonEncode(schema)).files.entries) {
        await File('${directory.path}/${entry.key}').writeAsString(entry.value);
      }
      await File('${directory.path}/verify.dart').writeAsString(r'''
import 'dart:convert';
import 'package:laravel_client/laravel_client.dart' as http;
import 'api_client.dart';

final class Transport implements http.ApiTransport {
  final requests = <http.TransportRequest>[];
  bool malformed = false;
  @override
  Future<http.TransportResponse> send(http.TransportRequest request) async {
    requests.add(request);
    return http.TransportResponse(
      statusCode: request.method == 'DELETE' ? 204 : 200,
      headers: {'content-type': 'application/json'},
      body: request.method == 'DELETE' ? [] : utf8.encode(jsonEncode({
        'id': malformed ? 'unsafe' : 7, 'name': 'Desk', 'category_id': 4,
      })),
    );
  }
  @override
  void close() {}
}
void verify(bool condition) {
  if (!condition) throw StateError('Generated endpoint contract mismatch.');
}
Future<void> main() async {
  final transport = Transport();
  final store = http.MemoryTokenStore();
  await store.write(http.StoredToken(
    value: 'ld_${'x' * 43}',
    expiresAt: DateTime.utc(2030),
    origin: 'https://catalog.example',
  ));
  final client = http.LaravelClient(
    baseUrl: Uri.parse('https://catalog.example'),
    tokenStore: store, transport: transport, clock: () => DateTime.utc(2026),
  );
  final api = CatalogApi(client);
  final product = await api.product(id: 'one+two', perPage: 2);
  verify(product.id == 7 && product.categoryId == 4);
  verify(transport.requests.last.uri.origin == 'https://catalog.example');
  verify(transport.requests.last.uri.pathSegments.last == 'one+two');
  verify(transport.requests.last.uri.queryParameters['per_page'] == '2');
  verify(transport.requests.last.headers.containsKey('authorization'));
  await api.save(body: const ProductDto(id: 8, name: 'Chair', categoryId: 3));
  verify(transport.requests.last.method == 'POST');
  verify(!transport.requests.last.headers.containsKey('authorization'));
  final body = jsonDecode(utf8.decode(transport.requests.last.body!)) as Map;
  verify(body['category_id'] == 3 && !body.containsKey('categoryId'));
  await api.remove(id: 7);
  final count = transport.requests.length;
  for (final id in ['..', 'a/b', r'a\b', 'with space']) {
    var rejected = false;
    try { await api.product(id: id); } on FormatException { rejected = true; }
    verify(rejected && transport.requests.length == count);
  }
  transport.malformed = true;
  var rejected = false;
  try { await api.product(id: '8'); } on FormatException { rejected = true; }
  verify(rejected);
  await client.close();
}
''');
      final result = await Process.run(Platform.resolvedExecutable, [
        '--packages=${Directory.current.path}/.dart_tool/package_config.json',
        '${directory.path}/verify.dart',
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    },
  );
}
