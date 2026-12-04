import 'dart:async';
import 'dart:typed_data';

final class RequestCancellation {
  final Completer<void> _cancelled = Completer<void>();
  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;
  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

final class TransportRequest {
  TransportRequest({
    required this.method,
    required this.uri,
    required Map<String, String> headers,
    List<int>? body,
    required this.timeout,
    required this.maxResponseBytes,
    required this.cancellation,
  }) : headers = Map.unmodifiable(headers),
       body = body == null
           ? null
           : Uint8List.fromList(body).asUnmodifiableView();
  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Uint8List? body;
  final Duration timeout;
  final int maxResponseBytes;
  final RequestCancellation cancellation;
  @override
  String toString() => 'TransportRequest(<redacted>)';
}

final class TransportResponse {
  TransportResponse({
    required this.statusCode,
    Map<String, String> headers = const {},
    required List<int> body,
  }) : headers = Map.unmodifiable(
         headers.map((key, value) => MapEntry(key.toLowerCase(), value)),
       ),
       body = Uint8List.fromList(body).asUnmodifiableView();
  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;
  @override
  String toString() => 'TransportResponse(status: $statusCode, <redacted>)';
}

/// Inject only trusted transports; they receive credentials by necessity.
/// They must not follow redirects, log payloads, or retain credentials.
abstract interface class ApiTransport {
  Future<TransportResponse> send(TransportRequest request);
  void close();
}
