import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:laravel_flutter/laravel_flutter.dart';
import 'package:laravel_flutter_catalog/app.dart';
import 'package:laravel_flutter_catalog/core/di/app_dependencies.dart';
import 'package:laravel_flutter_catalog/core/i18n/generated/translations.g.dart';
import 'package:laravel_flutter_catalog/features/catalog/application/catalog_cubit.dart';

var _frameTimedOut = false;

String _routeState(Finder finder) {
  final matches = finder.evaluate();
  if (matches.isEmpty) return 'matches=0';
  final route = ModalRoute.of(matches.first);
  return 'matches=${matches.length}, current=${route?.isCurrent}, '
      'animation=${route?.animation?.status}, '
      'secondaryAnimation=${route?.secondaryAnimation?.status}';
}

Future<void> waitFor(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
  final target = finder.describeMatch(Plurality.one);
  while (DateTime.now().isBefore(deadline)) {
    await tester
        .pump(const Duration(milliseconds: 100))
        .timeout(
          const Duration(seconds: 3),
          onTimeout: () {
            _frameTimedOut = true;
            fail(
              'No Flutter frame while waiting for $target: '
              '${_routeState(finder)}, '
              'lifecycle=${tester.binding.lifecycleState}, '
              'framesEnabled=${tester.binding.framesEnabled}, '
              'hasScheduledFrame=${tester.binding.hasScheduledFrame}, '
              'phase=${tester.binding.schedulerPhase}.',
            );
          },
        );
    if (finder.evaluate().isEmpty) continue;
    final route = ModalRoute.of(finder.evaluate().first);
    if (route != null && !route.isCurrent) continue;
    final transitionStatuses = [
      route?.animation?.status,
      route?.secondaryAnimation?.status,
    ];
    if (transitionStatuses.any(
      (status) =>
          status == AnimationStatus.forward ||
          status == AnimationStatus.reverse,
    )) {
      continue;
    }
    expect(finder, findsWidgets);
    return;
  }
  fail(
    'The target $target did not become ready before the deadline: '
    '${_routeState(finder)}.',
  );
}

Future<void> signIn(WidgetTester tester, String email, String password) async {
  await waitFor(tester, find.byKey(const Key('email-field')));
  await tester.enterText(find.byKey(const Key('email-field')), email);
  await tester.enterText(find.byKey(const Key('password-field')), password);
  await tester.ensureVisible(find.byKey(const Key('sign-in-button')));
  await tester.pump(const Duration(milliseconds: 100));
  expect(
    tester
            .widget<TextFormField>(find.byKey(const Key('email-field')))
            .controller!
            .text ==
        email,
    isTrue,
    reason: 'The email field must receive the fixture input.',
  );
  expect(
    tester
            .widget<TextFormField>(find.byKey(const Key('password-field')))
            .controller!
            .text ==
        password,
    isTrue,
    reason: 'The password field must receive input without logging its value.',
  );
  expect(
    tester
        .widget<FilledButton>(find.byKey(const Key('sign-in-button')))
        .onPressed,
    isNotNull,
  );
  await tester.tap(find.byKey(const Key('sign-in-button')));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const endpoint = String.fromEnvironment('API_BASE_URL');
  const adminEmail = String.fromEnvironment('TEST_ADMIN_EMAIL');
  const adminPassword = String.fromEnvironment('TEST_ADMIN_PASSWORD');
  const memberEmail = String.fromEnvironment('TEST_MEMBER_EMAIL');
  const memberPassword = String.fromEnvironment('TEST_MEMBER_PASSWORD');
  const allowLoopback = bool.fromEnvironment('ALLOW_INSECURE_LOOPBACK');

  testWidgets(
    'web storage is memory only and refuses persistent bearer storage',
    (tester) async {
      final origin = Uri.parse('https://api.example.test');
      final store = createPlatformTokenStore(apiBaseUrl: origin);
      expect(store, isA<MemoryTokenStore>());
      await store.write(
        StoredToken(
          value: 'ld_' + 'a' * 43,
          expiresAt: DateTime.now().add(const Duration(minutes: 10)),
          origin: origin.origin,
        ),
      );
      expect(await store.read(), isNotNull);
      expect(await createPlatformTokenStore(apiBaseUrl: origin).read(), isNull);
      expect(
        () => FlutterSecureTokenStore(apiBaseUrl: origin),
        throwsUnsupportedError,
      );
      await store.clear();
      expect(await store.read(), isNull);
    },
    skip: !kIsWeb,
  );

  testWidgets(
    'real API: authentication, pagination, create/edit/delete, validation and forbidden writes',
    (tester) async {
      _frameTimedOut = false;
      if ([
        endpoint,
        adminEmail,
        adminPassword,
        memberEmail,
        memberPassword,
      ].any((value) => value.isEmpty)) {
        fail(
          'Start the isolated backend fixture and pass its JSON with --dart-define-from-file.',
        );
      }
      final origin = Uri.parse(endpoint);
      // Explicit test dependency: real HTTP and real auth, transient credentials.
      // Native keychain/Keystore behavior requires signed-device validation.
      final seed = LaravelClient(
        baseUrl: origin,
        allowInsecureLoopback: allowLoopback,
        tokenStore: MemoryTokenStore(),
        requestTimeout: const Duration(seconds: 5),
      );
      final appClient = LaravelClient(
        baseUrl: origin,
        allowInsecureLoopback: allowLoopback,
        tokenStore: MemoryTokenStore(),
      );
      final dependencies = AppDependencies(
        auth: LaravelAuthCubit(appClient),
        catalog: ClientCatalogGateway(appClient),
        disposeClient: appClient.close,
      );
      final ids = <int>{};
      final nonce = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
      try {
        await seed.auth.login(email: adminEmail, password: adminPassword);
        for (var index = 0; index < 12; index++) {
          final product = await seed.products.create(
            name: 'Fixture $index',
            sku: 'FX-$nonce-$index',
          );
          ids.add(product.id);
        }
        await expectLater(
          seed.products.create(name: '', sku: 'INVALID-$nonce'),
          throwsA(isA<ApiValidationException>()),
        );
        await expectLater(
          seed.products.create(name: 'Duplicate', sku: 'FX-$nonce-0'),
          throwsA(isA<ApiConflictException>()),
        );

        debugPrint(
          'Integration stage: server validation and fixture preparation completed.',
        );
        LocaleSettings.setLocaleSync(AppLocale.en);
        await tester.pumpWidget(
          CatalogApp(dependencies: dependencies, disposeDependencies: false),
        );
        await signIn(tester, adminEmail, 'intentionally-invalid-password');
        await waitFor(
          tester,
          find.text('The email or password was not accepted.'),
        );
        await signIn(tester, adminEmail, adminPassword);
        await waitFor(tester, find.byKey(const Key('next-page-button')));
        await tester.tap(find.byKey(const Key('next-page-button')));
        await waitFor(tester, find.textContaining('Page 2 of'));
        debugPrint('Integration stage: admin login and pagination verified.');

        await tester.tap(find.byKey(const Key('new-product-button')));
        await waitFor(tester, find.byKey(const Key('product-name-field')));
        await tester.enterText(
          find.byKey(const Key('product-name-field')),
          'Integration created',
        );
        await tester.enterText(find.byKey(const Key('sku-field')), 'UI-$nonce');
        await tester.ensureVisible(
          find.byKey(const Key('save-product-button')),
        );
        await tester.tap(find.byKey(const Key('save-product-button')));
        // The editor's EditableText also contains the new name. Wait for the
        // catalog route before asserting the saved list row.
        await waitFor(tester, find.byKey(const Key('new-product-button')));
        expect(
          find.byWidgetPredicate(
            (widget) => widget is Text && widget.data == 'Integration created',
          ),
          findsOneWidget,
        );
        debugPrint('Integration stage: product creation verified.');
        final page = await seed.products.list(perPage: 100);
        final created = page.items.singleWhere(
          (item) => item.sku == 'UI-$nonce',
        );
        ids.add(created.id);

        await tester.ensureVisible(
          find.byKey(Key('edit-product-${created.id}')),
        );
        await tester.tap(find.byKey(Key('edit-product-${created.id}')));
        await waitFor(tester, find.byKey(const Key('product-name-field')));
        expect(
          tester
              .widget<TextField>(
                find.descendant(
                  of: find.byKey(const Key('sku-field')),
                  matching: find.byType(TextField),
                ),
              )
              .readOnly,
          isTrue,
        );
        await tester.enterText(
          find.byKey(const Key('product-name-field')),
          'Integration renamed',
        );
        await tester.ensureVisible(
          find.byKey(const Key('save-product-button')),
        );
        await tester.tap(find.byKey(const Key('save-product-button')));
        await waitFor(tester, find.byKey(const Key('new-product-button')));
        expect(
          find.byWidgetPredicate(
            (widget) => widget is Text && widget.data == 'Integration renamed',
          ),
          findsOneWidget,
        );
        debugPrint('Integration stage: product rename verified.');
        final renamed = await seed.products.find(created.id);
        expect(renamed.sku, 'UI-$nonce');
        expect(renamed.name, 'Integration renamed');

        await tester.ensureVisible(
          find.byKey(Key('delete-product-${created.id}')),
        );
        await tester.tap(find.byKey(Key('delete-product-${created.id}')));
        await waitFor(tester, find.byKey(const Key('confirm-delete-button')));
        await tester.tap(find.byKey(const Key('confirm-delete-button')));
        await waitFor(tester, find.text('Product deleted.'));
        await expectLater(
          seed.products.find(created.id),
          throwsA(isA<ApiNotFoundException>()),
        );
        ids.remove(created.id);
        debugPrint('Integration stage: product deletion verified.');

        await tester.tap(find.byKey(const Key('sign-out-button')));
        await waitFor(tester, find.byKey(const Key('sign-in-button')));
        await expectLater(
          appClient.products.list(),
          throwsA(isA<ApiUnauthorizedException>()),
        );
        await signIn(tester, memberEmail, memberPassword);
        await waitFor(
          tester,
          find.text('Read-only access. An administrator can manage products.'),
        );
        expect(find.byKey(const Key('new-product-button')), findsNothing);
        // UI visibility is not authorization: the real server must refuse a write.
        await expectLater(
          appClient.products.create(name: 'Forbidden', sku: 'NO-$nonce'),
          throwsA(isA<ApiForbiddenException>()),
        );
        expect(appClient.auth.session?.user.role, 'member');
        debugPrint(
          'Integration stage: member read-only access and forbidden write verified.',
        );
        await tester.tap(find.byKey(const Key('sign-out-button')));
        await waitFor(tester, find.byKey(const Key('sign-in-button')));
        expect(tester.takeException(), isNull);
      } finally {
        // Cleanup must not hide the original assertion or spend minutes on an
        // unavailable disposable fixture. Closing always cancels active calls.
        // A timed-out pump may still be pending inside the live binding. Do not
        // schedule a second pump in that case; the driver disposes the browser.
        if (!_frameTimedOut) {
          try {
            await tester
                .pumpWidget(const SizedBox.shrink())
                .timeout(const Duration(seconds: 3));
          } catch (_) {
            debugPrint('Fixture cleanup: the test view could not be detached.');
          }
        }
        try {
          await dependencies.dispose();
        } finally {
          try {
            final deadline = DateTime.now().add(const Duration(seconds: 10));
            for (final id in ids) {
              if (DateTime.now().isAfter(deadline)) break;
              try {
                await seed.products.delete(id);
              } on ApiNotFoundException {
                // A test may already have removed its own row.
              } on ApiException {
                debugPrint(
                  'Fixture cleanup: remaining rows are left for fixture teardown.',
                );
                break;
              }
            }
            try {
              await seed.auth.logout();
            } on ApiException {
              debugPrint('Fixture cleanup: server logout was not confirmed.');
            }
          } finally {
            await seed.close();
          }
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
