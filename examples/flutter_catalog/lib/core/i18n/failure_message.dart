import 'package:laravel_flutter/laravel_flutter.dart';

import 'generated/translations.g.dart';

String failureMessage(
  Translations text,
  LaravelFailure failure, {
  bool signingIn = false,
}) {
  if (failure.sessionStorageUncertain) return text.logoutStorageError;
  if (failure.localLogoutOnly) return text.localLogout;
  return switch (failure.kind) {
    LaravelFailureKind.unauthorized =>
      signingIn ? text.invalidCredentials : text.sessionExpired,
    LaravelFailureKind.forbidden => text.forbidden,
    LaravelFailureKind.validation => text.validationError,
    LaravelFailureKind.conflict => text.conflictError,
    LaravelFailureKind.notFound => text.notFoundError,
    LaravelFailureKind.rateLimited => text.rateLimited,
    LaravelFailureKind.network => text.networkError,
    LaravelFailureKind.storage => text.storageError,
    LaravelFailureKind.server => text.serverError,
  };
}
