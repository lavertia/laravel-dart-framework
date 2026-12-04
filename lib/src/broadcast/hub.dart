import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../application.dart';
import '../config.dart';
import '../container.dart';
import '../http.dart';
import '../provider.dart';

typedef ChannelAuthorization = FutureOr<bool> Function();

final class _Peer {
  _Peer(this.socket, this.channel, this.authorize);
  final WebSocket socket;
  final String channel;
  final ChannelAuthorization authorize;
  bool busy = false;
}

/// One isolate, server-to-client only. Explicit trusted browser Origin and
/// authorization callback, rechecked before each broadcast. No public broker.
final class BroadcastHub {
  BroadcastHub(
    String origin, {
    this.maxClients = 128,
    this.lifetime = const Duration(minutes: 15),
    bool local = false,
  }) : origin = Uri.parse(origin) {
    final u = this.origin;
    if (u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        u.path.isNotEmpty ||
        u.hasQuery ||
        u.hasFragment ||
        (u.scheme != 'https' &&
            !(local &&
                u.scheme == 'http' &&
                ['127.0.0.1', '::1', 'localhost'].contains(u.host))) ||
        maxClients < 1 ||
        maxClients > 1024 ||
        lifetime < const Duration(seconds: 1) ||
        lifetime > const Duration(hours: 1))
      throw ArgumentError('Invalid broadcast configuration.');
  }
  // 4001 is a private application code: unavailable/overlapping publication.
  // dart:io reserves 1013 and cannot emit that code.
  final Uri origin;
  final int maxClients;
  final Duration lifetime;
  final _peers = <_Peer>{};
  bool _closed = false;
  int get connections => _peers.length;

  static String _name(String name) {
    if (!RegExp(r'^[A-Za-z0-9:._-]{1,128}$').hasMatch(name))
      throw ArgumentError('Invalid channel/event name.');
    return name;
  }

  Future<Response> join(
    Request request,
    String channel, {
    required ChannelAuthorization authorize,
    bool requireOrigin = true,
  }) async {
    _name(channel);
    final suppliedOrigin = request.header('origin');
    // Native bearer clients have no browser Origin. Only an explicitly
    // configured route may omit it; supplied origins still have to match.
    if ((requireOrigin && suppliedOrigin == null) ||
        (suppliedOrigin != null && suppliedOrigin != origin.origin) ||
        !await Future<bool>.sync(authorize)
            .timeout(const Duration(seconds: 2), onTimeout: () => false)) {
      throw const HttpFailure(403, 'Forbidden.');
    }
    if (_closed || _peers.length >= maxClients)
      throw const HttpFailure(503, 'Broadcast unavailable.');
    return Response.websocket((socket) async {
      if (_closed || _peers.length >= maxClients) {
        await socket.close(4001, 'Unavailable');
        return;
      }
      final peer = _Peer(socket, channel, authorize);
      _peers.add(peer);
      socket.pingInterval = const Duration(seconds: 30);
      final timer = Timer(lifetime, () {
        unawaited(_drop(peer, 1000));
      });
      try {
        await for (final _ in socket) {
          // This transport is receive-only for clients.
          await _drop(peer, 1008);
          break;
        }
      } finally {
        timer.cancel();
        _peers.remove(peer);
      }
    });
  }

  Future<void> _drop(_Peer peer, int code) async {
    _peers.remove(peer);
    try {
      await peer.socket.close(code).timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<int> publish(
    String channel,
    String event,
    Map<String, Object?> data,
  ) async {
    _name(channel);
    _name(event);
    final payload = jsonEncode({'event': event, 'data': data});
    if (utf8.encode(payload).length > 16384)
      throw ArgumentError('Broadcast payload too large.');
    final results = await Future.wait([
      for (final peer in _peers.where((p) => p.channel == channel).toList())
        _send(peer, payload),
    ]);
    return results.where((x) => x).length;
  }

  Future<bool> _send(_Peer peer, String payload) async {
    if (peer.busy) {
      await _drop(peer, 4001);
      return false;
    }
    peer.busy = true;
    try {
      if (!await Future<bool>.sync(peer.authorize)
              .timeout(const Duration(seconds: 2)) ||
          !_peers.contains(peer)) {
        await _drop(peer, 1008);
        return false;
      }
      await peer.socket
          .addStream(Stream.value(payload))
          .timeout(const Duration(seconds: 2));
      return true;
    } catch (_) {
      await _drop(peer, 1011);
      return false;
    } finally {
      peer.busy = false;
    }
  }

  Future<void> close() async {
    _closed = true;
    await Future.wait([for (final peer in _peers.toList()) _drop(peer, 1001)]);
  }
}

final class BroadcastServiceProvider extends ServiceProvider {
  const BroadcastServiceProvider(this.hub);
  final BroadcastHub hub;
  @override
  void register(Container container, AppConfig config) =>
      container.instance<BroadcastHub>(hub);
  @override
  Future<void> shutdown(Application app) => hub.close();
}
