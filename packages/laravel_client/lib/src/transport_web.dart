import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'errors.dart';
import 'transport.dart';

@JS('fetch')
external JSPromise<_FetchResponse> _fetch(JSString url, JSObject options);

@JS('AbortController')
extension type _AbortController._(JSObject _) implements JSObject {
  external factory _AbortController();
  external JSObject get signal;
  external void abort();
}

extension type _FetchResponse._(JSObject _) implements JSObject {
  external int get status;
  external bool get redirected;
  external String get url;
  external _Headers get headers;
  external _ReadableStream? get body;
}

extension type _Headers._(JSObject _) implements JSObject {
  external String? get(String name);
}

extension type _ReadableStream._(JSObject _) implements JSObject {
  external _Reader getReader();
}

extension type _Reader._(JSObject _) implements JSObject {
  external JSPromise<_ReadResult> read();
  external JSPromise<JSAny?> cancel();
}

extension type _ReadResult._(JSObject _) implements JSObject {
  external bool get done;
  external JSUint8Array? get value;
}

ApiTransport createTransport() => _FetchTransport();

/// XHR cannot disable redirects. Fetch redirect:error prevents even a 307/308
/// replay of a password body; credentials:omit excludes ambient browser cookies.
final class _FetchTransport implements ApiTransport {
  final Set<_AbortController> _controllers = {};
  bool _closed = false;
  @override
  Future<TransportResponse> send(TransportRequest request) async {
    if (_closed || request.cancellation.isCancelled)
      throw const ApiTransportException(ApiTransportFailure.cancelled);
    final controller = _AbortController();
    _controllers.add(controller);
    unawaited(
      request.cancellation.whenCancelled.then((_) => controller.abort()),
    );
    var timedOut = false;
    final timeout = Timer(request.timeout, () {
      timedOut = true;
      controller.abort();
    });
    _Reader? reader;
    try {
      final options =
          <String, Object?>{
                'method': request.method,
                'headers': request.headers,
                // DDC represents an unmodifiable Uint8List as a Dart wrapper,
                // which cannot be cast to JSUint8Array. Keep the public request
                // immutable and give Fetch its own bounded native byte array.
                if (request.body != null)
                  'body': Uint8List.fromList(request.body!).toJS,
                'redirect': 'error',
                'credentials': 'omit',
                'mode': 'cors',
                'cache': 'no-store',
                'referrerPolicy': 'no-referrer',
                'signal': controller.signal,
              }.jsify()!
              as JSObject;
      final response = await _fetch(
        request.uri.toString().toJS,
        options,
      ).toDart;
      if (response.redirected ||
          Uri.tryParse(response.url)?.origin != request.uri.origin ||
          (response.status >= 300 && response.status < 400)) {
        throw const ApiTransportException(ApiTransportFailure.redirect);
      }
      final length = int.tryParse(response.headers.get('content-length') ?? '');
      if (length != null && length > request.maxResponseBytes)
        throw const ApiTransportException(ApiTransportFailure.oversized);
      final bytes = BytesBuilder(copy: false);
      reader = response.body?.getReader();
      if (reader != null) {
        while (true) {
          final chunk = await reader.read().toDart;
          if (chunk.done) break;
          final value = chunk.value?.toDart;
          if (value == null)
            throw const ApiTransportException(
              ApiTransportFailure.invalidResponse,
            );
          if (bytes.length + value.length > request.maxResponseBytes)
            throw const ApiTransportException(ApiTransportFailure.oversized);
          bytes.add(value);
        }
      }
      return TransportResponse(
        statusCode: response.status,
        body: bytes.takeBytes(),
        headers: {
          for (final name in [
            'content-type',
            'content-length',
            'x-request-id',
            'retry-after',
          ])
            if (response.headers.get(name) != null)
              name: response.headers.get(name)!,
        },
      );
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiTransportException(
        timedOut
            ? ApiTransportFailure.timeout
            : request.cancellation.isCancelled || _closed
            ? ApiTransportFailure.cancelled
            : ApiTransportFailure.network,
      );
    } finally {
      timeout.cancel();
      controller.abort();
      _controllers.remove(controller);
      if (reader != null)
        unawaited(reader.cancel().toDart.catchError((Object _) => null));
    }
  }

  @override
  void close() {
    _closed = true;
    for (final controller in _controllers.toList()) {
      controller.abort();
    }
    _controllers.clear();
  }
}
