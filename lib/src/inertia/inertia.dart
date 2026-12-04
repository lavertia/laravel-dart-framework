import 'dart:async';
import 'dart:convert';

import '../http.dart';

/// A prop resolver runs for the current request, after partial-prop selection.
typedef InertiaResolver = FutureOr<Object?> Function(Request request);

enum InertiaMerge { append, prepend, deep }

enum _Inclusion { normal, optional, always, deferred }

/// An immutable prop description. Never retain request data in this object.
final class InertiaProp {
  const InertiaProp._(
    this.value, {
    this.resolve,
    this.inclusion = _Inclusion.normal,
    this.group = 'default',
    this.mergeMode,
    this.matchOn,
    this.onceKey,
    this.expiresAt,
    this.refresh = false,
  });

  final Object? value;
  final InertiaResolver? resolve;
  final _Inclusion inclusion;
  final String group;
  final InertiaMerge? mergeMode;
  final String? matchOn;
  final String? onceKey;
  final DateTime? expiresAt;
  final bool refresh;

  InertiaProp _copy({
    _Inclusion? inclusion,
    InertiaMerge? mergeMode,
    String? matchOn,
    String? onceKey,
    DateTime? expiresAt,
    bool? refresh,
  }) => InertiaProp._(
    value,
    resolve: resolve,
    inclusion: inclusion ?? this.inclusion,
    group: group,
    mergeMode: mergeMode ?? this.mergeMode,
    matchOn: matchOn ?? this.matchOn,
    onceKey: onceKey ?? this.onceKey,
    expiresAt: expiresAt ?? this.expiresAt,
    refresh: refresh ?? this.refresh,
  );
}

/// Inertia v3 HTTP adapter with request-local prop evaluation.
///
/// Authorization, CSRF, session persistence, asset serving and SSR belong to the
/// application. [render] does not store errors, flash data or user identities.
final class Inertia {
  Inertia({
    required this.version,
    required this.asset,
    this.title = 'Laravel Dart',
    Map<String, Object?> shared = const {},
    List<String> stylesheets = const [],
    this.maxPageBytes = 8388608,
  }) : shared = Map.unmodifiable(shared),
       stylesheets = List.unmodifiable(stylesheets) {
    if (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(version) ||
        !_assetPath(asset, 'js') ||
        stylesheets.length > 16 ||
        stylesheets.any((value) => !_assetPath(value, 'css')) ||
        title.length > 256 ||
        maxPageBytes < 1024 ||
        maxPageBytes > 16777216) {
      throw ArgumentError('Invalid Inertia configuration.');
    }
  }

  final String version;
  final String asset;
  final String title;
  final Map<String, Object?> shared;
  final List<String> stylesheets;
  final int maxPageBytes;
  static const _escape = HtmlEscape(HtmlEscapeMode.attribute);
  static final _key = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static final _path = RegExp(r'^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*$');

  static InertiaProp lazy(InertiaResolver resolver) =>
      InertiaProp._(null, resolve: resolver);

  static InertiaProp optional(InertiaResolver resolver) =>
      InertiaProp._(null, resolve: resolver, inclusion: _Inclusion.optional);

  static InertiaProp always(Object? value) =>
      _wrap(value)._copy(inclusion: _Inclusion.always);

  static InertiaProp defer(
    InertiaResolver resolver, {
    String group = 'default',
  }) {
    _validateKey(group);
    return InertiaProp._(
      null,
      resolve: resolver,
      inclusion: _Inclusion.deferred,
      group: group,
    );
  }

  static InertiaProp merge(
    Object? value, {
    InertiaMerge mode = InertiaMerge.append,
    String? matchOn,
  }) {
    if (matchOn != null) _validatePath(matchOn);
    return _wrap(value)._copy(mergeMode: mode, matchOn: matchOn);
  }

  static InertiaProp once(
    Object? value, {
    String? key,
    DateTime? expiresAt,
    bool refresh = false,
  }) {
    if (key != null) _validatePath(key);
    // An empty internal key means use the full prop path at render time.
    return _wrap(value)
        ._copy(onceKey: key ?? '', expiresAt: expiresAt, refresh: refresh);
  }

  static InertiaProp _wrap(Object? value) =>
      value is InertiaProp ? value : InertiaProp._(value);

  bool isInertia(Request request) => request.header('x-inertia') == 'true';

  /// Renders only the selected props. Lazy callbacks can be asynchronous.
  ///
  /// [errors] is a field-to-first-message map and follows X-Inertia-Error-Bag.
  /// [flash] is v3 top-level flash, excluded from client history. Persist both in
  /// the application's session before a redirect, then supply them on the GET.
  Future<Response> render(
    Request request,
    String component,
    Map<String, Object?> props, {
    Map<String, String> errors = const {},
    Map<String, Object?> flash = const {},
    bool clearHistory = false,
    bool encryptHistory = false,
    bool preserveBigIntegers = false,
  }) async {
    if (!RegExp(r'^[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*$').hasMatch(component) ||
        component.length > 128) {
      throw ArgumentError('Invalid Inertia component.');
    }
    final url = _local(request.uri.toString());
    final inertiaRequest = isInertia(request);
    final clientVersion = request.header('x-inertia-version');
    if (inertiaRequest &&
        (request.method == 'GET' || request.method == 'HEAD') &&
        clientVersion != null &&
        clientVersion != version) {
      return _headers(
        Response.text('', status: 409)
            .withHeader('x-inertia-location', url)
            .withHeader('x-inertia-version', version),
      );
    }

    final bag = request.header('x-inertia-error-bag');
    if (bag != null && (bag.isEmpty || !_safeKey(bag))) {
      throw const HttpFailure(400, 'Invalid Inertia error bag.');
    }
    final errorProps = errors.isEmpty || bag == null
        ? Map<String, Object?>.from(errors)
        : <String, Object?>{bag: Map<String, String>.from(errors)};
    final all = <String, Object?>{
      ...shared,
      ...props,
      'errors': always(errorProps),
    };
    final partial =
        inertiaRequest &&
        request.header('x-inertia-partial-component') == component;
    final selection = _Selection(
      partial: partial,
      only: partial ? _headerPaths(request, 'x-inertia-partial-data') : null,
      except: partial
          ? _headerPaths(request, 'x-inertia-partial-except')
          : null,
      reset: _headerPaths(request, 'x-inertia-reset') ?? {},
      exceptOnce: inertiaRequest
          ? _headerPaths(request, 'x-inertia-except-once-props') ?? {}
          : {},
    );
    final metadata = _Metadata();
    final selected = await _resolveMap(request, all, '', selection, metadata);
    final page = <String, Object?>{
      'component': component,
      'props': _jsonValue(selected, preserveBigIntegers, 0),
      'url': url,
      'version': version,
      if (shared.isNotEmpty) 'sharedProps': shared.keys.toList(),
      if (metadata.deferred.isNotEmpty) 'deferredProps': metadata.deferred,
      if (metadata.append.isNotEmpty) 'mergeProps': metadata.append,
      if (metadata.prepend.isNotEmpty) 'prependProps': metadata.prepend,
      if (metadata.deep.isNotEmpty) 'deepMergeProps': metadata.deep,
      if (metadata.match.isNotEmpty) 'matchPropsOn': metadata.match,
      if (metadata.once.isNotEmpty) 'onceProps': metadata.once,
      if (flash.isNotEmpty) 'flash': _jsonValue(flash, preserveBigIntegers, 0),
      if (clearHistory) 'clearHistory': true,
      if (encryptHistory) 'encryptHistory': true,
      if (preserveBigIntegers) 'preserveBigIntegers': true,
    };
    final encoded = jsonEncode(page);
    if (utf8.encode(encoded).length > maxPageBytes) {
      throw StateError('Inertia page exceeds the configured payload limit.');
    }
    if (inertiaRequest) {
      return _headers(
        Response.text(encoded)
            .withHeader('content-type', 'application/json; charset=utf-8')
            .withHeader('x-inertia', 'true'),
      );
    }
    // JSON escapes, rather than HTML entities, preserve the script's raw text.
    final data = encoded
        .replaceAll('<', r'\u003c')
        .replaceAll('>', r'\u003e')
        .replaceAll('&', r'\u0026')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
    final css = stylesheets
        .map(
          (path) => '<link rel="stylesheet" href="${_escape.convert(path)}">',
        )
        .join();
    final html =
        '<!doctype html><html lang="en"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<title>${_escape.convert(title)}</title>$css</head><body>'
        '<script data-page="app" type="application/json">$data</script>'
        '<div id="app"></div><script type="module" src="${_escape.convert(asset)}"></script>'
        '</body></html>';
    return _headers(Response.html(html));
  }

  Future<Map<String, Object?>> _resolveMap(
    Request request,
    Map<String, Object?> props,
    String prefix,
    _Selection selection,
    _Metadata metadata, [
    int depth = 0,
  ]) async {
    if (depth > 32 || props.length > 1024) {
      throw ArgumentError('Inertia props are too deeply nested or numerous.');
    }
    final result = <String, Object?>{};
    for (final entry in props.entries) {
      _validateKey(entry.key);
      final path = prefix.isEmpty ? entry.key : '$prefix.${entry.key}';
      final prop = _wrap(entry.value);
      final always = prop.inclusion == _Inclusion.always;
      if (!always && !selection.selected(path)) continue;
      if (!selection.partial && prop.inclusion == _Inclusion.optional) continue;
      final onceKey = prop.onceKey == '' ? path : prop.onceKey;
      final remembered =
          onceKey != null &&
          !selection.partial &&
          !prop.refresh &&
          (prop.expiresAt == null || prop.expiresAt!.isAfter(DateTime.now())) &&
          selection.exceptOnce.contains(onceKey);
      if (onceKey != null) {
        if (metadata.once.containsKey(onceKey)) {
          throw ArgumentError('Duplicate Inertia once prop key.');
        }
        metadata.once[onceKey] = {
          'prop': path,
          'expiresAt': prop.expiresAt?.millisecondsSinceEpoch,
        };
      }
      if (remembered && !always) continue;
      if (!selection.partial && prop.inclusion == _Inclusion.deferred) {
        (metadata.deferred[prop.group] ??= []).add(path);
        continue;
      }
      Object? value;
      if (prop.resolve != null) {
        value = await prop.resolve!(request);
      } else if (prop.value is Map<String, Object?> && !always) {
        value = await _resolveMap(
          request,
          prop.value! as Map<String, Object?>,
          path,
          selection,
          metadata,
          depth + 1,
        );
      } else {
        value = prop.value;
      }
      result[entry.key] = value;
      if (prop.mergeMode != null && !selection.isReset(path)) {
        switch (prop.mergeMode!) {
          case InertiaMerge.append:
            metadata.append.add(path);
          case InertiaMerge.prepend:
            metadata.prepend.add(path);
          case InertiaMerge.deep:
            metadata.deep.add(path);
        }
        if (prop.matchOn != null) metadata.match.add('$path.${prop.matchOn}');
      }
    }
    return result;
  }

  /// A mutation should redirect to its GET page with 303 See Other.
  Response redirect(String location) => _headers(
    Response.text('', status: 303).withHeader('location', _local(location)),
  );

  /// Force a full browser visit. External destinations require an explicit
  /// HTTPS URL supplied by trusted application code, never an unchecked input.
  Response location(Request request, String location) {
    final target = location.startsWith('/')
        ? _local(location, allowFragment: true)
        : _external(location);
    return _headers(
      Response.text('', status: isInertia(request) ? 409 : 302).withHeader(
        isInertia(request) ? 'x-inertia-location' : 'location',
        target,
      ),
    );
  }

  static Response _headers(Response response) {
    final vary =
        response.headers['vary']?.split(',').map((s) => s.trim()).toList() ??
        [];
    if (!vary.any((value) => value.toLowerCase() == 'x-inertia'))
      vary.add('X-Inertia');
    return response
        .withHeader('vary', vary.join(', '))
        .withHeader('cache-control', 'no-store');
  }

  static Set<String>? _headerPaths(Request request, String header) {
    final value = request.header(header);
    if (value == null) return null;
    if (value.length > 8192)
      throw const HttpFailure(400, 'Inertia header is too long.');
    final parts = value
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toSet();
    if (parts.length > 256 || parts.any((part) => !_safePath(part))) {
      throw const HttpFailure(400, 'Invalid Inertia prop selection.');
    }
    return parts;
  }

  static bool _assetPath(String value, String extension) =>
      RegExp('^/[A-Za-z0-9_/-]+\\.$extension\$').hasMatch(value) &&
      !value.startsWith('//') &&
      !value.contains('..');

  static bool _safeKey(String value) =>
      _key.hasMatch(value) &&
      !const {'__proto__', 'prototype', 'constructor'}.contains(value);
  static bool _safePath(String value) =>
      value.length <= 256 &&
      _path.hasMatch(value) &&
      value.split('.').every(_safeKey);
  static void _validateKey(String value) {
    if (!_safeKey(value)) throw ArgumentError('Invalid Inertia prop key.');
  }

  static void _validatePath(String value) {
    if (!_safePath(value)) throw ArgumentError('Invalid Inertia prop path.');
  }

  static String _local(String value, {bool allowFragment = false}) {
    if (value.length > 8192 ||
        !value.startsWith('/') ||
        value.startsWith('//') ||
        value.contains(RegExp(r'[\x00-\x20\x7f\\]'))) {
      throw ArgumentError('Expected a same-origin relative URL.');
    }
    final uri = Uri.parse(value);
    final decoded = Uri.decodeFull(value);
    if (uri.hasScheme ||
        uri.hasAuthority ||
        (!allowFragment && uri.hasFragment) ||
        decoded.startsWith('//') ||
        decoded.contains(RegExp(r'[\x00-\x1f\x7f\\]'))) {
      throw ArgumentError('Invalid local URL.');
    }
    return value;
  }

  static String _external(String value) {
    final uri = Uri.tryParse(value);
    if (value.length > 8192 ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        value.contains(RegExp(r'[\x00-\x20\x7f\\]'))) {
      throw ArgumentError('Expected a trusted HTTPS destination.');
    }
    return value;
  }

  static Object? _jsonValue(Object? value, bool bigIntegers, int depth) {
    if (depth > 64) throw ArgumentError('Inertia value is too deeply nested.');
    if (value == null || value is String || value is bool) return value;
    if (value is int) {
      if (value < -9007199254740991 || value > 9007199254740991) {
        if (!bigIntegers)
          throw ArgumentError(
            'Encode large integers as strings or enable preserveBigIntegers.',
          );
        return {r'$bigint': value.toString()};
      }
      return value;
    }
    if (value is double && value.isFinite) return value;
    if (value is List)
      return value
          .map((item) => _jsonValue(item, bigIntegers, depth + 1))
          .toList();
    if (value is Map<String, Object?>) {
      for (final key in value.keys) {
        if (const {'__proto__', 'prototype', 'constructor'}.contains(key)) {
          throw ArgumentError('Unsafe key in Inertia JSON value.');
        }
      }
      return {
        for (final entry in value.entries)
          entry.key: _jsonValue(entry.value, bigIntegers, depth + 1),
      };
    }
    throw ArgumentError('Inertia props must contain explicit JSON values.');
  }
}

final class _Selection {
  const _Selection({
    required this.partial,
    this.only,
    this.except,
    required this.reset,
    required this.exceptOnce,
  });
  final bool partial;
  final Set<String>? only;
  final Set<String>? except;
  final Set<String> reset;
  final Set<String> exceptOnce;
  bool selected(String path) {
    if (!partial) return true;
    if (only != null &&
        !only!.any(
          (value) =>
              value == path ||
              value.startsWith('$path.') ||
              path.startsWith('$value.'),
        ))
      return false;
    return !(except?.any(
          (value) => value == path || path.startsWith('$value.'),
        ) ??
        false);
  }

  bool isReset(String path) =>
      reset.any((value) => value == path || path.startsWith('$value.'));
}

final class _Metadata {
  final deferred = <String, List<String>>{};
  final append = <String>[];
  final prepend = <String>[];
  final deep = <String>[];
  final match = <String>[];
  final once = <String, Object?>{};
}
