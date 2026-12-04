import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'errors.dart';
import 'notification_stream.dart';

Future<NotificationConnection> openNativeNotificationStream(
  Uri uri,
  String bearerToken, {
  required bool Function() isCurrent,
  required Stream<void> invalidations,
  required Duration timeout,
}) async {
  final connection = _NativeConnection(isCurrent);
  final http = HttpClient()
    ..connectionTimeout = timeout
    ..maxConnectionsPerHost = 1;
  final aborted = Completer<WebSocket>();
  var finished = false;
  void abort(ApiException error) {
    if (finished || aborted.isCompleted) return;
    aborted.completeError(error);
    http.close(force: true);
  }

  final timer = Timer(timeout, () {
    abort(const ApiTransportException(ApiTransportFailure.timeout));
  });
  connection._invalidations = invalidations.listen(
    (_) {
      if (!isCurrent()) {
        abort(const ApiSessionChangedException());
        unawaited(connection.close());
      }
    },
    onDone: () {
      abort(const ApiSessionChangedException());
      unawaited(connection.close());
    },
    onError: (Object _) {
      abort(const ApiSessionChangedException());
      unawaited(connection.close());
    },
  );

  Future<WebSocket> handshake() async {
    if (!isCurrent() || connection._closing) {
      throw const ApiSessionChangedException();
    }
    final key = base64Encode(
      List.generate(16, (_) => Random.secure().nextInt(256)),
    );
    final target = uri.replace(scheme: uri.scheme == 'wss' ? 'https' : 'http');
    final request = await http.getUrl(target);
    // WebSocket.connect follows HttpClient redirects. An explicit handshake
    // prevents replaying bearer credentials to a Location chosen by the peer.
    request.followRedirects = false;
    request.maxRedirects = 0;
    request.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken')
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('Sec-WebSocket-Version', '13')
      ..set('Sec-WebSocket-Key', key);
    final response = await request.close();
    if (response.statusCode >= 300 && response.statusCode < 400) {
      throw const ApiTransportException(ApiTransportFailure.redirect);
    }
    if (response.statusCode == 401) throw const ApiUnauthorizedException();
    if (response.statusCode == 403) throw const ApiForbiddenException();
    if (response.statusCode == 404) throw const ApiNotFoundException();
    if (response.statusCode != 101) throw ApiHttpException(response.statusCode);
    final expected = base64Encode(
      sha1
          .convert(
            utf8.encode(
              '$key'
              '258EAFA5-E914-47DA-95CA-C5AB0DC85B11',
            ),
          )
          .bytes,
    );
    final headers = response.headers;
    final upgrade = headers.value(HttpHeaders.upgradeHeader)?.toLowerCase();
    final connectionHeaders = headers[HttpHeaders.connectionHeader] ?? [];
    final upgraded = connectionHeaders
        .expand((value) => value.toLowerCase().split(','))
        .map((value) => value.trim())
        .contains('upgrade');
    if (upgrade != 'websocket' ||
        !upgraded ||
        headers.value('Sec-WebSocket-Accept') != expected ||
        headers['Sec-WebSocket-Protocol'] != null ||
        headers['Sec-WebSocket-Extensions'] != null) {
      throw const ApiTransportException(ApiTransportFailure.invalidResponse);
    }
    final raw = await response.detachSocket();
    if (connection._closing || aborted.isCompleted || !isCurrent()) {
      raw.destroy();
      throw const ApiSessionChangedException();
    }
    try {
      final socket = WebSocket.fromUpgradedSocket(
        raw,
        serverSide: false,
        maxPayloadLength: 16384,
        compression: CompressionOptions.compressionOff,
      );
      connection._raw = raw;
      return socket;
    } catch (_) {
      raw.destroy();
      rethrow;
    }
  }

  try {
    final socket = await Future.any([handshake(), aborted.future]);
    finished = true;
    timer.cancel();
    if (connection._closing || !isCurrent()) {
      await socket.close().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      throw const ApiSessionChangedException();
    }
    connection._attach(socket);
    return connection;
  } catch (error) {
    finished = true;
    await connection.close();
    if (error is ApiException) rethrow;
    throw const ApiTransportException(ApiTransportFailure.network);
  } finally {
    timer.cancel();
    http.close(force: true);
  }
}

final class _NativeConnection implements NotificationConnection {
  _NativeConnection(this._isCurrent) {
    _events = StreamController<BroadcastEvent>(
      sync: true,
      onListen: () {
        _listening = true;
        _flushSoon();
      },
      onPause: () => _paused = true,
      onResume: () {
        _paused = false;
        _flushSoon();
      },
      onCancel: close,
    );
  }
  final bool Function() _isCurrent;
  final _pending = Queue<BroadcastEvent>();
  final _done = Completer<void>();
  final _peerDone = Completer<void>();
  late final StreamController<BroadcastEvent> _events;
  StreamSubscription<void>? _invalidations;
  StreamSubscription<dynamic>? _messages;
  WebSocket? _socket;
  Socket? _raw;
  bool _listening = false,
      _paused = false,
      _scheduled = false,
      _closing = false;

  @override
  Stream<BroadcastEvent> get events => _events.stream;
  @override
  Future<void> get done => _done.future;

  void _attach(WebSocket socket) {
    _socket = socket;
    socket.pingInterval = const Duration(seconds: 30);
    _messages = socket.listen(
      (Object? message) {
        if (_closing) return;
        if (!_isCurrent()) {
          unawaited(close());
          return;
        }
        try {
          if (message is! String) throw const FormatException();
          if (utf8.encode(message).length > 16384 || _pending.length >= 32) {
            _fail(const ApiTransportException(ApiTransportFailure.oversized));
            return;
          }
          _pending.add(BroadcastEvent.fromJson(jsonDecode(message)));
          _flushSoon();
        } catch (_) {
          _fail(
            const ApiTransportException(ApiTransportFailure.invalidResponse),
          );
        }
      },
      onDone: () {
        if (!_peerDone.isCompleted) _peerDone.complete();
        unawaited(close());
      },
      onError: (Object _) {
        if (!_peerDone.isCompleted) _peerDone.complete();
        _fail(const ApiTransportException(ApiTransportFailure.network));
      },
      cancelOnError: true,
    );
  }

  void _flushSoon() {
    if (_scheduled || _closing) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      while (_listening && !_paused && !_closing && _pending.isNotEmpty) {
        if (!_isCurrent()) {
          unawaited(close());
          return;
        }
        _events.add(_pending.removeFirst());
      }
    });
  }

  void _fail(ApiException error) {
    if (_closing) return;
    _events.addError(error);
    unawaited(close());
  }

  @override
  Future<void> close() {
    if (_closing) return _done.future;
    _closing = true;
    _pending.clear();
    unawaited(_finish());
    return _done.future;
  }

  Future<void> _finish() async {
    try {
      await _invalidations?.cancel();
      _socket?.pingInterval = null;
      try {
        if (_socket != null) {
          // Keep reading until the peer closes so Dart can consume its close
          // frame and cancel its internal close timer.
          await Future.wait<void>([
            _socket!.close(1000).then<void>((_) {}),
            _peerDone.future,
          ]).timeout(const Duration(seconds: 2));
        }
      } catch (_) {}
    } finally {
      // WebSocket.close does not forcibly terminate a peer that never answers
      // its close frame. The detached socket is owned by this connection.
      _raw?.destroy();
      _raw = null;
      if (_socket != null && !_peerDone.isCompleted) {
        await _peerDone.future.timeout(
          const Duration(milliseconds: 100),
          onTimeout: () {},
        );
      }
      await _messages?.cancel();
      // A never-listened/paused stream must not keep close() pending forever.
      unawaited(_events.close());
      _done.complete();
    }
  }
}
