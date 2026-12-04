import 'dart:async';

import 'application.dart';
import 'config.dart';
import 'container.dart';

/// Register bindings synchronously; acquire resources in boot, release in shutdown.
abstract class ServiceProvider {
  const ServiceProvider();

  void register(Container container, AppConfig config) {}

  FutureOr<void> boot(Application app) {}

  FutureOr<void> shutdown(Application app) {}
}
