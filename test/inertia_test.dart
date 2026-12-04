import 'dart:convert';

import 'package:laravel_dart_framework/inertia.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/testing.dart';
import 'package:test/test.dart';

const _inertia = {'x-inertia': 'true', 'x-inertia-version': 'v1'};
Map<String, String> _partial({String? only, String? except}) => {
  ..._inertia,
  'x-inertia-partial-component': 'Example',
  if (only != null) 'x-inertia-partial-data': only,
  if (except != null) 'x-inertia-partial-except': except,
};

Future<TestClient> _client(
  Map<String, Object?> props, {
  Map<String, Object?> shared = const {},
}) async {
  final inertia = Inertia(
    version: 'v1',
    asset: '/assets/app.js',
    shared: shared,
  );
  final client = await TestClient.start(
    Application.configure(
      routes: (router) {
        router.get(
          '/page',
          (request) => inertia.render(request, 'Example', props),
        );
      },
    ),
  );
  addTearDown(client.close);
  return client;
}

Map<String, dynamic> _page(TestResponse response) =>
    response.json()! as Map<String, dynamic>;

void main() {
  test(
    'lazy props are asynchronous and evaluated only after selection',
    () async {
      var reads = 0;
      final client = await _client({
        'count': Inertia.lazy((request) async {
          reads++;
          return request.uri.queryParameters['count'] ?? '1';
        }),
        'other': 7,
      });
      final selected = await client.request(
        'GET',
        '/page',
        headers: _partial(only: 'other'),
      );
      expect(_page(selected)['props'], {'other': 7, 'errors': {}});
      expect(reads, 0);
      final full = await client.request(
        'GET',
        '/page?count=3',
        headers: _inertia,
      );
      expect((_page(full)['props'] as Map)['count'], '3');
      expect(reads, 1);
    },
  );

  test(
    'optional and deferred props are selected on partial visits only',
    () async {
      var optionalReads = 0;
      var deferredReads = 0;
      final client = await _client({
        'visible': 'yes',
        'details': Inertia.optional((_) {
          optionalReads++;
          return 'optional';
        }),
        'report': Inertia.defer((_) async {
          deferredReads++;
          return [1, 2];
        }, group: 'reports'),
      });
      final full = _page(
        await client.request('GET', '/page', headers: _inertia),
      );
      expect(full['props'], {'visible': 'yes', 'errors': {}});
      expect(full['deferredProps'], {
        'reports': ['report'],
      });
      expect(optionalReads, 0);
      expect(deferredReads, 0);
      final selected = _page(
        await client.request(
          'GET',
          '/page',
          headers: _partial(only: 'report,details'),
        ),
      );
      expect(selected['props'], {
        'details': 'optional',
        'report': [1, 2],
        'errors': {},
      });
      expect(selected.containsKey('deferredProps'), isFalse);
      expect(optionalReads, 1);
      expect(deferredReads, 1);
      final except = _page(
        await client.request(
          'GET',
          '/page',
          headers: _partial(except: 'visible'),
        ),
      );
      expect(
        (except['props'] as Map).keys,
        containsAll(['report', 'details', 'errors']),
      );
    },
  );

  test(
    'always props survive both filters and shared callbacks are request local',
    () async {
      final client = await _client(
        {
          'keep': Inertia.always(
            Inertia.lazy((request) => request.uri.queryParameters['viewer']),
          ),
          'remove': 2,
        },
        shared: {'app': 'Demo'},
      );
      final page = _page(
        await client.request(
          'GET',
          '/page?viewer=A',
          headers: _partial(only: 'remove', except: 'keep,errors,remove'),
        ),
      );
      expect(page['props'], {'keep': 'A', 'errors': {}});
      expect(page['sharedProps'], ['app']);
      final another = _page(
        await client.request('GET', '/page?viewer=B', headers: _inertia),
      );
      expect((another['props'] as Map)['keep'], 'B');
    },
  );

  test('partial filters honor component match and nested plain maps', () async {
    final client = await _client({
      'user': {'name': 'Ada', 'email': 'ada@example.test'},
      'organization': {'name': 'Lab'},
      'resolved': Inertia.lazy((_) => {'name': 'whole', 'email': 'kept'}),
    });
    final page = _page(
      await client.request(
        'GET',
        '/page',
        headers: _partial(only: 'user.name,resolved.name'),
      ),
    );
    expect(page['props'], {
      'user': {'name': 'Ada'},
      'resolved': {'name': 'whole', 'email': 'kept'},
      'errors': {},
    });
    final except = _page(
      await client.request(
        'GET',
        '/page',
        headers: _partial(except: 'user.email'),
      ),
    );
    expect((except['props'] as Map)['user'], {'name': 'Ada'});
    final wrongComponent = _page(
      await client.request(
        'GET',
        '/page',
        headers: {
          ..._partial(only: 'missing'),
          'x-inertia-partial-component': 'Another',
        },
      ),
    );
    expect((wrongComponent['props'] as Map).keys, contains('organization'));
  });

  test(
    'merge metadata composes with deferred props and respects resets',
    () async {
      final client = await _client({
        'items': Inertia.merge(
          Inertia.lazy(
            (_) => [
              {'id': 1},
            ],
          ),
          matchOn: 'id',
        ),
        'older': Inertia.merge([1], mode: InertiaMerge.prepend),
        'nested': Inertia.merge({
          'data': [1],
        }, mode: InertiaMerge.deep),
        'later': Inertia.merge(Inertia.defer((_) => [2])),
      });
      final full = _page(
        await client.request('GET', '/page', headers: _inertia),
      );
      expect(full['mergeProps'], ['items']);
      expect(full['prependProps'], ['older']);
      expect(full['deepMergeProps'], ['nested']);
      expect(full['matchPropsOn'], ['items.id']);
      expect(full['deferredProps'], {
        'default': ['later'],
      });
      final partial = _page(
        await client.request(
          'GET',
          '/page',
          headers: {
            ..._partial(only: 'items,later'),
            'x-inertia-reset': 'items',
          },
        ),
      );
      expect(partial['mergeProps'], ['later']);
      expect(partial.containsKey('matchPropsOn'), isFalse);
    },
  );

  test(
    'once props honor remembered keys, explicit partial reload and refresh',
    () async {
      var reads = 0;
      final client = await _client({
        'countries': Inertia.once(
          Inertia.lazy((_) {
            reads++;
            return ['LB'];
          }),
          key: 'countries-v1',
        ),
        'fresh': Inertia.once(3, refresh: true),
      });
      final full = _page(
        await client.request('GET', '/page', headers: _inertia),
      );
      expect(full['onceProps'], {
        'countries-v1': {'prop': 'countries', 'expiresAt': null},
        'fresh': {'prop': 'fresh', 'expiresAt': null},
      });
      final remembered = _page(
        await client.request(
          'GET',
          '/page',
          headers: {
            ..._inertia,
            'x-inertia-except-once-props': 'countries-v1,fresh',
          },
        ),
      );
      expect(remembered['props'], {'fresh': 3, 'errors': {}});
      expect(reads, 1);
      final explicit = _page(
        await client.request(
          'GET',
          '/page',
          headers: {
            ..._partial(only: 'countries'),
            'x-inertia-except-once-props': 'countries-v1',
          },
        ),
      );
      expect((explicit['props'] as Map)['countries'], ['LB']);
      expect(reads, 2);
    },
  );

  test(
    'expired once props resolve even if client claims to remember them',
    () async {
      final client = await _client({
        'value': Inertia.once(9, expiresAt: DateTime.utc(2000)),
      });
      final page = _page(
        await client.request(
          'GET',
          '/page',
          headers: {..._inertia, 'x-inertia-except-once-props': 'value'},
        ),
      );
      expect((page['props'] as Map)['value'], 9);
    },
  );

  test(
    'version mismatch never evaluates props and returns a navigation response',
    () async {
      var reads = 0;
      final client = await _client({
        'value': Inertia.lazy((_) {
          reads++;
          return 3;
        }),
      });
      for (final async in ['false', 'true']) {
        final response = await client.request(
          'GET',
          '/page?query=1',
          headers: {
            ..._inertia,
            'x-inertia-version': 'old',
            'x-inertia-async': async,
          },
        );
        expect(response.status, 409);
        expect(response.headers['x-inertia-location'], ['/page?query=1']);
        expect(response.headers['x-inertia-version'], ['v1']);
        expect(response.headers.containsKey('x-inertia'), isFalse);
      }
      expect(reads, 0);
    },
  );

  test(
    'validation bags, v3 flash and history flags are request scoped',
    () async {
      final inertia = Inertia(version: 'v1', asset: '/assets/app.js');
      final client = await TestClient.start(
        Application.configure(
          routes: (router) {
            router.get(
              '/page',
              (request) => inertia.render(
                request,
                'Example',
                {},
                errors: request.query.containsKey('invalid')
                    ? {'name': 'Required'}
                    : {},
                flash: {'notice': 'Saved'},
                clearHistory: true,
                encryptHistory: true,
              ),
            );
          },
        ),
      );
      addTearDown(client.close);
      final invalid = _page(
        await client.request(
          'GET',
          '/page?invalid=1',
          headers: {
            ..._partial(only: 'missing'),
            'x-inertia-error-bag': 'profile',
          },
        ),
      );
      expect(invalid['props'], {
        'errors': {
          'profile': {'name': 'Required'},
        },
      });
      expect(invalid['flash'], {'notice': 'Saved'});
      expect(invalid['clearHistory'], isTrue);
      expect(invalid['encryptHistory'], isTrue);
      final valid = _page(
        await client.request('GET', '/page', headers: _inertia),
      );
      expect(valid['props'], {'errors': {}});
    },
  );

  test('malformed selections and prototype keys fail closed', () async {
    final client = await _client({'value': 3});
    for (final value in [
      '__proto__',
      'value..name',
      'constructor.name',
      'value/name',
    ]) {
      final response = await client.request(
        'GET',
        '/page',
        headers: _partial(only: value),
      );
      expect(response.status, 400);
    }
    final invalidBag = await client.request(
      'GET',
      '/page',
      headers: {..._inertia, 'x-inertia-error-bag': '__proto__'},
    );
    expect(invalidBag.status, 400);
  });

  test(
    'HTML raw text is safe and CSS assets are explicit same-origin paths',
    () async {
      final inertia = Inertia(
        version: 'v1',
        asset: '/assets/app.js',
        stylesheets: ['/assets/app.css'],
        title: '<Example>',
      );
      final client = await TestClient.start(
        Application.configure(
          routes: (router) {
            router.get(
              '/page',
              (request) => inertia.render(request, 'Example', {
                'text': '</script><img src=x onerror=alert(1)>&\u2028',
              }),
            );
          },
        ),
      );
      addTearDown(client.close);
      final response = await client.request('GET', '/page');
      expect(response.body, contains('&lt;Example&gt;'));
      expect(
        response.body,
        contains('<link rel="stylesheet" href="/assets/app.css">'),
      );
      expect(response.body, isNot(contains('<img')));
      final data = RegExp(
        r'<script data-page="app" type="application/json">(.*?)</script>',
        dotAll: true,
      ).firstMatch(response.body)!.group(1)!;
      expect(
        ((jsonDecode(data) as Map)['props'] as Map)['text'],
        '</script><img src=x onerror=alert(1)>&\u2028',
      );
      expect(
        () => Inertia(version: 'v1', asset: '//evil.test/app.js'),
        throwsArgumentError,
      );
      expect(
        () => Inertia(
          version: 'v1',
          asset: '/assets/app.js',
          stylesheets: ['https://evil.test/style.css'],
        ),
        throwsArgumentError,
      );
    },
  );

  test('large integers are explicitly encoded for the v3 client', () async {
    final inertia = Inertia(version: 'v1', asset: '/assets/app.js');
    final client = await TestClient.start(
      Application.configure(
        routes: (router) {
          router.get(
            '/page',
            (request) => inertia.render(request, 'Example', {
              'id': 9007199254740992,
            }, preserveBigIntegers: true),
          );
        },
      ),
    );
    addTearDown(client.close);
    final page = _page(await client.request('GET', '/page', headers: _inertia));
    expect((page['props'] as Map)['id'], {r'$bigint': '9007199254740992'});
    expect(page['preserveBigIntegers'], true);
  });

  test(
    'unsafe resolved data and oversized pages fail without exposing props',
    () async {
      final inertia = Inertia(
        version: 'v1',
        asset: '/assets/app.js',
        maxPageBytes: 1024,
      );
      final client = await TestClient.start(
        Application.configure(
          routes: (router) {
            router.get(
              '/unsafe',
              (request) => inertia.render(request, 'Example', {
                'data': Inertia.lazy(
                  (_) => {
                    '__proto__': {'private': 'sensitive'},
                  },
                ),
              }),
            );
            router.get(
              '/oversized',
              (request) => inertia.render(request, 'Example', {
                'data': 'private-' * 1024,
              }),
            );
            router.get(
              '/unsafe-integer',
              (request) => inertia.render(request, 'Example', {
                'value': -9223372036854775808,
              }),
            );
          },
        ),
      );
      addTearDown(client.close);
      for (final path in ['/unsafe', '/oversized', '/unsafe-integer']) {
        final response = await client.request('GET', path, headers: _inertia);
        expect(response.status, 500);
        expect(response.body, isNot(contains('sensitive')));
        expect(response.body, isNot(contains('private-')));
        expect(response.body, isNot(contains('-9223372036854775808')));
      }
    },
  );

  test('same-origin redirects reject unsafe targets, locations use navigation semantics', () async {
    final inertia = Inertia(version: 'v1', asset: '/assets/app.js');
    for (final path in [
      '//evil.test',
      '/%2fexample.test',
      r'/\evil',
      '/%5cevil',
      '/%0d%0aevil',
      'https://evil.test',
    ]) {
      expect(() => inertia.redirect(path), throwsArgumentError);
    }
    final client = await TestClient.start(
      Application.configure(
        routes: (router) {
          router.post('/save', (_) => inertia.redirect('/page?ok=1'));
          router.get(
            '/external',
            (request) =>
                inertia.location(request, 'https://example.test/welcome'),
          );
          router.get(
            '/local',
            (request) => inertia.location(request, '/page#section'),
          );
        },
      ),
    );
    addTearDown(client.close);
    expect((await client.request('POST', '/save')).status, 303);
    final external = await client.request(
      'GET',
      '/external',
      headers: _inertia,
    );
    expect(external.status, 409);
    expect(external.headers['x-inertia-location'], [
      'https://example.test/welcome',
    ]);
    expect(external.headers.containsKey('x-inertia'), false);
    expect((await client.request('GET', '/external')).status, 302);
    expect(
      (await client.request(
        'GET',
        '/local',
        headers: _inertia,
      )).headers['x-inertia-location'],
      ['/page#section'],
    );
  });
}
