import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'errors.dart';
import 'transport.dart';

ApiTransport createTransport() => _DioTransport();

final class _DioTransport implements ApiTransport {
  final Dio _dio = Dio(
    BaseOptions(
      followRedirects: false,
      maxRedirects: 0,
      connectTimeout: const Duration(seconds: 10),
      responseType: ResponseType.stream,
    ),
  );
  bool _closed = false;

  @override
  Future<TransportResponse> send(TransportRequest request) async {
    if (_closed || request.cancellation.isCancelled) {
      throw const ApiTransportException(ApiTransportFailure.cancelled);
    }
    final cancel = CancelToken();
    unawaited(
      request.cancellation.whenCancelled.then((_) {
        if (!cancel.isCancelled) cancel.cancel();
      }),
    );
    try {
      final response = await _dio.requestUri<ResponseBody>(
        request.uri,
        data: request.body == null ? null : utf8.decode(request.body!),
        cancelToken: cancel,
        options: Options(
          method: request.method,
          headers: request.headers,
          responseType: ResponseType.stream,
          followRedirects: false,
          maxRedirects: 0,
          sendTimeout: request.timeout,
          receiveTimeout: request.timeout,
          validateStatus: (_) => true,
        ),
      );
      final status = response.statusCode;
      final stream = response.data;
      if (status == null || stream == null)
        throw const ApiTransportException(ApiTransportFailure.invalidResponse);
      if (status >= 300 && status < 400) {
        cancel.cancel();
        throw const ApiTransportException(ApiTransportFailure.redirect);
      }
      final length = int.tryParse(
        response.headers.value('content-length') ?? '',
      );
      if (length != null && length > request.maxResponseBytes) {
        cancel.cancel();
        throw const ApiTransportException(ApiTransportFailure.oversized);
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in stream.stream) {
        if (bytes.length + chunk.length > request.maxResponseBytes) {
          cancel.cancel();
          throw const ApiTransportException(ApiTransportFailure.oversized);
        }
        bytes.add(chunk);
      }
      return TransportResponse(
        statusCode: status,
        body: bytes.takeBytes(),
        headers: {
          for (final name in [
            'content-type',
            'content-length',
            'x-request-id',
            'retry-after',
          ])
            if (response.headers[name] != null)
              name: response.headers[name]!.join(', '),
        },
      );
    } on ApiException {
      rethrow;
    } on DioException catch (error) {
      final kind = switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => ApiTransportFailure.timeout,
        DioExceptionType.cancel => ApiTransportFailure.cancelled,
        _ => ApiTransportFailure.network,
      };
      throw ApiTransportException(kind);
    } catch (_) {
      throw const ApiTransportException(ApiTransportFailure.network);
    }
  }

  @override
  void close() {
    _closed = true;
    _dio.close(force: true);
  }
}
