/// Safe diagnostics do not retain requests, bodies, URLs, tokens, or Dio errors.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.requestId});
  final String message;
  final int? statusCode;
  final String? requestId;
  @override
  String toString() => '$runtimeType: $message';
}

final class ApiUnauthorizedException extends ApiException {
  const ApiUnauthorizedException({String? requestId})
    : super(
        'Sign in again to continue.',
        statusCode: 401,
        requestId: requestId,
      );
}

final class ApiForbiddenException extends ApiException {
  const ApiForbiddenException({String? requestId})
    : super(
        'This action is not permitted.',
        statusCode: 403,
        requestId: requestId,
      );
}

final class ApiNotFoundException extends ApiException {
  const ApiNotFoundException({String? requestId})
    : super(
        'The requested resource was not found.',
        statusCode: 404,
        requestId: requestId,
      );
}

final class ApiConflictException extends ApiException {
  const ApiConflictException({String? requestId})
    : super(
        'The request conflicts with existing data.',
        statusCode: 409,
        requestId: requestId,
      );
}

final class ApiRateLimitException extends ApiException {
  const ApiRateLimitException({this.retryAfterSeconds, String? requestId})
    : super(
        'Too many requests. Try again later.',
        statusCode: 429,
        requestId: requestId,
      );
  final int? retryAfterSeconds;
}

final class ApiValidationException extends ApiException {
  ApiValidationException(Map<String, List<String>> fields, {String? requestId})
    : fields = Map.unmodifiable(
        fields.map(
          (key, value) => MapEntry(key, List<String>.unmodifiable(value)),
        ),
      ),
      super(
        'The supplied data is invalid.',
        statusCode: 422,
        requestId: requestId,
      );

  /// Explicit field messages for form UI; never included in toString.
  final Map<String, List<String>> fields;
}

final class ApiHttpException extends ApiException {
  const ApiHttpException(int status, {String? requestId})
    : super(
        'The server could not complete the request.',
        statusCode: status,
        requestId: requestId,
      );
}

enum ApiTransportFailure {
  network,
  timeout,
  cancelled,
  oversized,
  invalidResponse,
  redirect,
}

final class ApiTransportException extends ApiException {
  const ApiTransportException(this.kind)
    : super('The API request could not be completed.');
  final ApiTransportFailure kind;
}

final class ApiSessionChangedException extends ApiException {
  const ApiSessionChangedException()
    : super('The authentication session changed.');
}

final class ApiStorageException extends ApiException {
  const ApiStorageException() : super('Session storage is unavailable.');
}
