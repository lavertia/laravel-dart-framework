import 'dart:convert';
import 'dart:io';

import 'http.dart';
import 'router.dart';

/// Resolves client IPs only through an explicitly configured proxy allowlist.
/// Trust is never inferred from forwarding headers, hostnames, or private ranges.
final class TrustedProxies {
  TrustedProxies(List<String> addresses) {
    if (addresses.length > 64) {
      throw ArgumentError(
        'At most 64 exact trusted proxy addresses are allowed.',
      );
    }
    for (final value in addresses) {
      final address = _parse(value);
      if (address == null || _unspecified(address)) {
        throw ArgumentError(
          'Trusted proxies must be explicit numeric IP addresses.',
        );
      }
      _trusted.add(ClientAddress(address).value);
    }
  }

  final Set<String> _trusted = {};

  Future<Response> middleware(Request request, Handler next) async {
    final direct = _parse(request.socketPeerAddress);
    if (direct == null || !_trusted.contains(ClientAddress(direct).value)) {
      // An untrusted caller cannot change its identity with a forged header.
      return await next(request);
    }
    final forwarded = request.header('x-forwarded-for');
    if (forwarded == null) return await next(request);
    if (utf8.encode(forwarded).length > 1024) {
      throw const HttpFailure(400, 'Invalid forwarding header.');
    }
    final parts = forwarded.split(',');
    if (parts.isEmpty || parts.length > 16) {
      throw const HttpFailure(400, 'Invalid forwarding header.');
    }
    final chain = <ClientAddress>[];
    for (final part in parts) {
      final address = _parse(part.trim());
      if (address == null || _unspecified(address)) {
        throw const HttpFailure(400, 'Invalid forwarding header.');
      }
      chain.add(ClientAddress(address));
    }
    // Proxies append the preceding peer at the right. Discard only known proxy
    // hops; the first untrusted hop is the client, even if earlier entries exist.
    var resolved = chain.first;
    for (final hop in chain.reversed) {
      resolved = hop;
      if (!_trusted.contains(hop.value)) break;
    }
    request.setAttribute<ClientAddress>(resolved);
    return await next(request);
  }

  static InternetAddress? _parse(String value) {
    if (value.isEmpty ||
        value.length > 45 ||
        !RegExp(r'^[0-9A-Fa-f:.]+$').hasMatch(value))
      return null;
    return InternetAddress.tryParse(value);
  }

  static bool _unspecified(InternetAddress address) =>
      address.rawAddress.every((byte) => byte == 0) ||
      ClientAddress(address).value == '0.0.0.0';
}
