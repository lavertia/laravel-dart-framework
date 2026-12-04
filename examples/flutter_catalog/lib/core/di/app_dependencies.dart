import 'package:laravel_flutter/laravel_flutter.dart';

import '../../features/catalog/application/catalog_cubit.dart';
import '../config/app_config.dart';

/// The composition root owns networking, credentials and lifecycle. Widgets
/// receive Cubits/gateways, never a Dio/HTTP client or a bearer token.
final class AppDependencies {
  AppDependencies({
    required this.auth,
    required this.catalog,
    this.disposeClient,
  });
  final LaravelAuthCubit auth;
  final CatalogGateway catalog;
  final Future<void> Function()? disposeClient;

  factory AppDependencies.production(AppConfig config) {
    final client = LaravelClient(
      baseUrl: config.apiBaseUrl,
      allowInsecureLoopback: config.allowInsecureLoopback,
      allowInsecureAndroidEmulator: config.allowInsecureAndroidEmulator,
      tokenStore: createPlatformTokenStore(apiBaseUrl: config.apiBaseUrl),
    );
    return AppDependencies(
      auth: LaravelAuthCubit(client),
      catalog: ClientCatalogGateway(client),
      disposeClient: client.close,
    );
  }

  Future<void> dispose() async {
    await auth.close();
    await disposeClient?.call();
  }
}
