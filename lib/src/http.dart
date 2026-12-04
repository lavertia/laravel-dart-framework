import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class HttpFailure implements Exception {
  const HttpFailure(
    this.status,
    this.message, {
    this.details,
    this.headers = const {},
  });

  final int status;
  final String message;
  final Object? details;
  final Map<String, String> headers;
}

/// A validated request-local client address resolved by trusted middleware.
/// IPv4-mapped IPv6 and equivalent IPv6 spellings share a canonical value.
final class ClientAddress {
  ClientAddress(InternetAddress address) : value = _canonical(address);
  final String value;

  static String _canonical(InternetAddress address) {
    final bytes = address.rawAddress;
    if (bytes.length == 16 &&
        bytes.take(10).every((byte) => byte == 0) &&
        bytes[10] == 255 &&
        bytes[11] == 255) {
      return InternetAddress.fromRawAddress(bytes.sublist(12)).address;
    }
    return InternetAddress.fromRawAddress(bytes).address;
  }
}

final class Request {
  Request(
    this._raw,
    Map<String, String> parameters,
    this._maxBodyBytes, {
    this.bodyTimeout = const Duration(seconds: 15),
  }) : params = Map.unmodifiable(parameters);

  final HttpRequest _raw;
  final int _maxBodyBytes;
  final Duration bodyTimeout;
  final Map<String, String> params;
  final Map<Type, Object> _attributes = {};

  /// Typed request-local context for trusted middleware; never global state.
  T? attribute<T extends Object>() => _attributes[T] as T?;

  void setAttribute<T extends Object>(T value) {
    if (_attributes.containsKey(T))
      throw StateError('Request attribute already set.');
    _attributes[T] = value;
  }

  Future<Map<String, Object?>>? _json;

  String get method => _raw.method;
  String get socketPeerAddress =>
      _raw.connectionInfo?.remoteAddress.address ?? 'unknown';
  String get peerAddress =>
      attribute<ClientAddress>()?.value ?? socketPeerAddress;
  Uri get uri => _raw.uri;
  Map<String, List<String>> get query => uri.queryParametersAll;
  String? header(String name) => _raw.headers[name]?.join(', ');

  Future<Map<String, Object?>> json() => _json ??= _readJson();

  Future<Map<String, Object?>> _readJson() async {
    final type = _raw.headers.contentType?.mimeType.toLowerCase();
    if (type == null ||
        (type != 'application/json' &&
            !(type.startsWith('application/') && type.endsWith('+json')))) {
      throw const HttpFailure(415, 'Expected a JSON content type.');
    }
    if (_raw.contentLength > _maxBodyBytes) {
      throw const HttpFailure(413, 'Request body is too large.');
    }
    final bytes = BytesBuilder(copy: false);
    final stream = StreamIterator<List<int>>(_raw);
    final elapsed = Stopwatch()..start();
    try {
      while (true) {
        final remaining = bodyTimeout - elapsed.elapsed;
        if (remaining <= Duration.zero)
          throw const HttpFailure(408, 'Request body deadline exceeded.');
        final more = await stream.moveNext().timeout(
          remaining,
          onTimeout: () {
            throw const HttpFailure(408, 'Request body deadline exceeded.');
          },
        );
        if (!more) break;
        final chunk = stream.current;
        if (bytes.length + chunk.length > _maxBodyBytes) {
          throw const HttpFailure(413, 'Request body is too large.');
        }
        bytes.add(chunk);
      }
    } finally {
      await stream.cancel();
    }
    try {
      final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (decoded is! Map<String, dynamic>) {
        throw const HttpFailure(400, 'Expected a JSON object.');
      }
      return Map<String, Object?>.unmodifiable(decoded);
    } on FormatException {
      throw const HttpFailure(400, 'Malformed JSON.');
    }
  }
}

final class Response {
  Response._(
    this.status,
    this.body,
    Map<String, String> headers, {
    this.onUpgrade,
  }) : headers = Map.unmodifiable(headers);

  final int status;
  final String body;
  final Future<void> Function(WebSocket)? onUpgrade;
  final Map<String, String> headers;

  factory Response.json(Object? value, {int status = 200}) => Response._(
    status,
    jsonEncode(value),
    {'content-type': 'application/json; charset=utf-8'},
  );

  factory Response.text(String value, {int status = 200}) =>
      Response._(status, value, {'content-type': 'text/plain; charset=utf-8'});

  factory Response.html(String value, {int status = 200}) =>
      Response._(status, value, {'content-type': 'text/html; charset=utf-8'});

  factory Response.websocket(Future<void> Function(WebSocket) onUpgrade) =>
      Response._(101, '', {'cache-control': 'no-store'}, onUpgrade: onUpgrade);

  Response withHeader(String name, String value) => Response._(status, body, {
    ...headers,
    name.toLowerCase(): value,
  }, onUpgrade: onUpgrade);

  /// Removes a response header without changing its body or upgrade callback.
  Response withoutHeader(String name) => Response._(status, body, {
    for (final entry in headers.entries)
      if (entry.key.toLowerCase() != name.toLowerCase()) entry.key: entry.value,
  }, onUpgrade: onUpgrade);
}
