import 'dart:math';

final class RequestId {
  const RequestId(this.value);
  final String value;
}

final class RequestEvent {
  const RequestEvent(
    this.id,
    this.method,
    this.status,
    this.durationUs,
    this.overloaded,
  );
  final RequestId id;
  final String method;

  /// 0 denotes disconnected/aborted, 101 denotes completed handshake.
  final int status, durationUs;
  final bool overloaded;
  Map<String, Object?> toJson() => {
    'request_id': id.value,
    'method': method,
    'status': status,
    'duration_us': durationUs,
    'overloaded': overloaded,
  };
}

/// Per-isolate bounded HTTP admission and metrics. No untrusted labels,
/// credentials, request paths, query strings or payloads are retained.
final class HttpRuntime {
  HttpRuntime({
    this.maxConcurrentRequests = 256,
    this.bodyTimeout = const Duration(seconds: 15),
    this.onRequest,
  }) {
    if (maxConcurrentRequests < 1 ||
        maxConcurrentRequests > 100000 ||
        bodyTimeout < const Duration(milliseconds: 10) ||
        bodyTimeout > const Duration(minutes: 2)) {
      throw ArgumentError('Invalid HTTP runtime limits.');
    }
  }
  final int maxConcurrentRequests;
  final Duration bodyTimeout;
  final void Function(RequestEvent event)? onRequest;
  final _random = Random.secure();
  static const _boundsUs = [
    1000,
    5000,
    10000,
    25000,
    50000,
    100000,
    250000,
    500000,
    1000000,
    5000000,
  ];
  final _histogram = List<int>.filled(_boundsUs.length + 1, 0);
  final _statuses = List<int>.filled(6, 0);
  int _active = 0, _peak = 0, _total = 0, _rejected = 0, _totalUs = 0;

  RequestId newRequestId() => RequestId(
    List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join(),
  );

  bool enter() {
    if (_active >= maxConcurrentRequests) return false;
    _active++;
    if (_active > _peak) _peak = _active;
    return true;
  }

  void finish(
    RequestId id,
    String rawMethod,
    int status,
    int us, {
    required bool accepted,
  }) {
    if (accepted) {
      _active--;
    } else {
      _rejected++;
    }
    _total++;
    _totalUs += us;
    _statuses[status >= 100 && status < 600 ? status ~/ 100 : 0]++;
    var index = 0;
    while (index < _boundsUs.length && us > _boundsUs[index]) {
      index++;
    }
    _histogram[index]++;
    final method =
        [
          'GET',
          'HEAD',
          'POST',
          'PUT',
          'PATCH',
          'DELETE',
          'OPTIONS',
        ].contains(rawMethod)
        ? rawMethod
        : 'OTHER';
    // Logging failure must not affect the completed request.
    try {
      onRequest?.call(RequestEvent(id, method, status, us, !accepted));
    } catch (_) {}
  }

  Map<String, Object?> snapshot() {
    return {
      'requests': _total,
      'active': _active,
      'peak_active': _peak,
      'overloaded': _rejected,
      'duration_us_sum': _totalUs,
      'statuses': {
        'aborted': _statuses[0],
        for (var i = 1; i <= 5; i++) i.toString() + 'xx': _statuses[i],
      },
      'latency_buckets': {
        for (var i = 0; i < _boundsUs.length; i++)
          'le_' + _boundsUs[i].toString() + '_us': _histogram
              .take(i + 1)
              .fold<int>(0, (a, b) => a + b),
        'inf': _total,
      },
    };
  }
}
