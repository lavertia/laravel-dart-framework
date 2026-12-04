import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:laravel_flutter/laravel_flutter.dart';
import 'package:laravel_flutter_catalog/app.dart';
import 'package:laravel_flutter_catalog/core/di/app_dependencies.dart';
import 'package:laravel_flutter_catalog/core/i18n/generated/translations.g.dart';

import 'support/fakes.dart';

Future<AppDependencies> mountCatalog(
  WidgetTester tester, {
  required FakeAuthGateway auth,
  required FakeCatalogGateway catalog,
  Size size = const Size(1200, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  LocaleSettings.setLocaleSync(AppLocale.en);
  final dependencies = AppDependencies(
    auth: LaravelAuthCubit.withGateway(auth),
    catalog: catalog,
  );
  await tester.pumpWidget(
    CatalogApp(dependencies: dependencies, disposeDependencies: false),
  );
  await tester.pumpAndSettle();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await dependencies.dispose();
    await auth.close();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    LocaleSettings.setLocaleSync(AppLocale.en);
  });
  return dependencies;
}

void main() {
  testWidgets(
    'login validates locally, submits by keyboard and clears the password on failure',
    (tester) async {
      final auth = FakeAuthGateway()
        ..loginError = const ApiUnauthorizedException();
      await mountCatalog(tester, auth: auth, catalog: FakeCatalogGateway());
      await tester.tap(find.byKey(const Key('sign-in-button')));
      await tester.pumpAndSettle();
      expect(find.text('Enter your email address.'), findsOneWidget);
      expect(find.text('Enter your password.'), findsOneWidget);
      expect(auth.loginCalls, 0);

      await tester.enterText(
        find.byKey(const Key('email-field')),
        'admin@example.test',
      );
      await tester.enterText(
        find.byKey(const Key('password-field')),
        'test-only-password',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(auth.loginCalls, 1);
      expect(
        find.text('The email or password was not accepted.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('password-field')))
            .controller
            ?.text,
        isEmpty,
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('email-field')))
            .controller
            ?.text,
        'admin@example.test',
      );
    },
  );

  testWidgets('pending sign-in disables duplicate submission and succeeds', (
    tester,
  ) async {
    final pending = Completer<AuthSession>();
    final auth = FakeAuthGateway()..loginResult = pending.future;
    await mountCatalog(tester, auth: auth, catalog: FakeCatalogGateway());
    await tester.enterText(
      find.byKey(const Key('email-field')),
      'admin@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('password-field')),
      'test-only-password',
    );
    await tester.tap(find.byKey(const Key('sign-in-button')));
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('sign-in-button')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('email-field')))
          .enabled,
      isFalse,
    );
    pending.complete(testSession());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new-product-button')), findsOneWidget);
    expect(find.text('Product 1'), findsOneWidget);
    expect(auth.loginCalls, 1);
  });

  testWidgets(
    'admin browses pages and creates, edits then confirms deleting a product',
    (tester) async {
      final catalog = FakeCatalogGateway();
      await mountCatalog(
        tester,
        auth: FakeAuthGateway(session: testSession()),
        catalog: catalog,
      );
      await tester.tap(find.byKey(const Key('next-page-button')));
      await tester.pumpAndSettle();
      expect(find.text('Product 11'), findsOneWidget);
      expect(find.text('Product 1'), findsNothing);
      await tester.tap(find.byKey(const Key('previous-page-button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('new-product-button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('product-name-field')),
        'Created from the form',
      );
      await tester.enterText(find.byKey(const Key('sku-field')), 'CREATED');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(catalog.createCalls, 1);
      await tester.tap(find.byKey(const Key('next-page-button')));
      await tester.pumpAndSettle();
      expect(find.text('Created from the form'), findsOneWidget);
      await tester.tap(find.byKey(const Key('edit-product-13')));
      await tester.pumpAndSettle();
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
        'Renamed from the form',
      );
      await tester.tap(find.byKey(const Key('save-product-button')));
      await tester.pumpAndSettle();
      expect(catalog.updateCalls, 1);
      expect(find.text('Renamed from the form'), findsOneWidget);

      await tester.tap(find.byKey(const Key('delete-product-13')));
      await tester.pumpAndSettle();
      expect(catalog.deleteCalls, 0);
      await tester.tap(find.byKey(const Key('confirm-delete-button')));
      await tester.pumpAndSettle();
      expect(catalog.deleteCalls, 1);
      expect(find.text('Renamed from the form'), findsNothing);
    },
  );

  testWidgets(
    'member has a read-only catalog and forbidden errors have a recovery action',
    (tester) async {
      final catalog = FakeCatalogGateway();
      await mountCatalog(
        tester,
        auth: FakeAuthGateway(session: testSession(role: 'member')),
        catalog: catalog,
      );
      expect(find.byKey(const Key('new-product-button')), findsNothing);
      expect(find.byKey(const Key('edit-product-1')), findsNothing);
      expect(
        find.text('Read-only access. An administrator can manage products.'),
        findsOneWidget,
      );
      catalog.listError = const ApiForbiddenException();
      await tester.tap(find.byKey(const Key('refresh-products-button')));
      await tester.pumpAndSettle();
      expect(
        find.text('Your account is not allowed to perform this action.'),
        findsOneWidget,
      );
      expect(find.text('Product 1'), findsOneWidget);
      catalog.listError = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('catalog-error')), findsNothing);
    },
  );

  testWidgets(
    'session invalidation discards an open editor and all protected navigation',
    (tester) async {
      final auth = FakeAuthGateway(session: testSession());
      await mountCatalog(tester, auth: auth, catalog: FakeCatalogGateway());
      await tester.tap(find.byKey(const Key('new-product-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('product-name-field')), findsOneWidget);
      auth.setSession(null);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign-in-button')), findsOneWidget);
      expect(find.byKey(const Key('product-name-field')), findsNothing);
      expect(find.byKey(const Key('new-product-button')), findsNothing);
      expect(
        Navigator.of(tester.element(find.byKey(const Key('sign-in-button'))))
            .canPop(),
        isFalse,
      );
    },
  );

  testWidgets(
    'empty state supports Arabic RTL at a narrow viewport and enlarged text',
    (tester) async {
      await mountCatalog(
        tester,
        auth: FakeAuthGateway(session: testSession(role: 'member')),
        catalog: FakeCatalogGateway(count: 0),
        size: const Size(390, 844),
      );
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.tap(find.byKey(const Key('language-button')));
      await tester.pumpAndSettle();
      final label = find.byKey(const Key('pagination-label'));
      expect(Directionality.of(tester.element(label)), TextDirection.rtl);
      expect(find.text('الكتالوج فارغ'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Tab moves keyboard focus between login inputs', (tester) async {
    await mountCatalog(
      tester,
      auth: FakeAuthGateway(),
      catalog: FakeCatalogGateway(),
    );
    final email = find.byKey(const Key('email-field'));
    await tester.tap(email);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final editable = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('password-field')),
        matching: find.byType(EditableText),
      ),
    );
    expect(editable.focusNode.hasFocus, isTrue);
  });
}
