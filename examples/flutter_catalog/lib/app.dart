import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:laravel_flutter/laravel_flutter.dart';

import 'core/di/app_dependencies.dart';
import 'core/i18n/generated/translations.g.dart';
import 'features/auth/presentation/login_page.dart';
import 'features/catalog/application/catalog_cubit.dart';
import 'features/catalog/presentation/catalog_page.dart';
import 'features/startup/application/application_start_cubit.dart';

final class CatalogApp extends StatefulWidget {
  const CatalogApp({
    required this.dependencies,
    this.disposeDependencies = true,
    super.key,
  });
  final AppDependencies dependencies;
  final bool disposeDependencies;
  @override
  State<CatalogApp> createState() => _CatalogAppState();
}

final class _CatalogAppState extends State<CatalogApp> {
  final _startup = ApplicationStartCubit();
  @override
  void initState() {
    super.initState();
    unawaited(widget.dependencies.auth.restore());
  }

  @override
  void dispose() {
    unawaited(_startup.close());
    if (widget.disposeDependencies) unawaited(widget.dependencies.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MultiBlocProvider(
    providers: [
      BlocProvider.value(value: widget.dependencies.auth),
      BlocProvider.value(value: _startup),
    ],
    child: TranslationProvider(
      child: BlocBuilder<ApplicationStartCubit, AppLocale>(
        builder: (context, locale) =>
            BlocBuilder<LaravelAuthCubit, LaravelAuthState>(
              builder: (context, auth) {
                final text = Translations.of(context);
                final user = auth.status == LaravelAuthStatus.authenticated
                    ? auth.user
                    : null;
                return MaterialApp(
                  // A session ending discards every protected route, including an editor.
                  key: ValueKey(user?.id),
                  debugShowCheckedModeBanner: false,
                  title: text.appName,
                  locale: locale.flutterLocale,
                  supportedLocales: AppLocaleUtils.supportedLocales,
                  localizationsDelegates: GlobalMaterialLocalizations.delegates,
                  theme: ThemeData(
                    useMaterial3: true,
                    fontFamily: 'Roboto',
                    fontFamilyFallback: const ['NotoNaskhArabic'],
                    colorScheme: ColorScheme.fromSeed(
                      seedColor: const Color(0xffa73b32),
                    ),
                    inputDecorationTheme: const InputDecorationThemeData(
                      border: OutlineInputBorder(),
                    ),
                    visualDensity: VisualDensity.standard,
                  ),
                  home: LaravelAuthLifecycle(
                    auth: widget.dependencies.auth,
                    child: Scaffold(
                      appBar: AppBar(
                        title: Text(text.appName),
                        actions: [
                          TextButton(
                            key: const Key('language-button'),
                            onPressed: () => _startup.changeLanguage(
                              locale == AppLocale.en
                                  ? AppLocale.ar
                                  : AppLocale.en,
                            ),
                            child: Text(text.language),
                          ),
                          if (user != null)
                            IconButton(
                              key: const Key('sign-out-button'),
                              tooltip: text.signOut,
                              onPressed: auth.isBusy
                                  ? null
                                  : () => widget.dependencies.auth.logout(),
                              icon: const Icon(Icons.logout),
                            ),
                          const SizedBox(width: 8),
                        ],
                      ),
                      body: SafeArea(
                        child:
                            auth.status == LaravelAuthStatus.initial ||
                                auth.status == LaravelAuthStatus.restoring ||
                                auth.status == LaravelAuthStatus.signingOut
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const CircularProgressIndicator(),
                                    const SizedBox(height: 16),
                                    Text(text.sessionRestoring),
                                  ],
                                ),
                              )
                            : user == null
                            ? const LoginPage()
                            : BlocProvider(
                                key: ValueKey(user.id),
                                create: (_) =>
                                    CatalogCubit(widget.dependencies.catalog)
                                      ..load(),
                                child: CatalogPage(user: user),
                              ),
                      ),
                    ),
                  ),
                );
              },
            ),
      ),
    ),
  );
}
