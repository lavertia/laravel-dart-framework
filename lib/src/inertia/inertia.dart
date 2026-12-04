import 'dart:convert';
import '../http.dart';

/// Minimal Inertia v3 server protocol adapter. Assets and client application
/// are provided by the integrator; no SSR/flash/deferred prop implementation.
final class Inertia {
  Inertia({required this.version, required this.asset, this.title = 'Laravel Dart'}) {
    if (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(version) ||
        !RegExp(r'^/[A-Za-z0-9_/-]+\.js$').hasMatch(asset) ||
        asset.startsWith('//') || asset.contains('..')) throw ArgumentError('Invalid Inertia assets.');
  }
  final String version, asset, title;
  static const _escape = HtmlEscape(HtmlEscapeMode.attribute);
  bool isInertia(Request request) => request.header('x-inertia') == 'true';

  Response _headers(Response response) =>
      response.withHeader('vary', 'X-Inertia').withHeader('cache-control', 'no-store');

  String _local(String value) {
    if (!value.startsWith('/') || value.startsWith('//') ||
        value.contains(RegExp(r'[\r\n\\\x00-\x1f]'))) throw ArgumentError('Expected a same-origin relative URL.');
    final uri = Uri.parse(value);
    if (uri.hasScheme || uri.hasAuthority || uri.hasFragment ||
        uri.path.contains('\\') || uri.path.startsWith('//')) throw ArgumentError('Invalid local URL.');
    return value;
  }

  Response render(Request request, String component, Map<String, Object?> props) {
    if (!RegExp(r'^[A-Za-z0-9_/-]{1,128}$').hasMatch(component)) throw ArgumentError('Invalid component.');
    final url = _local(request.uri.toString());
    final partial = isInertia(request);
    final clientVersion = request.header('x-inertia-version');
    if (partial && request.method == 'GET' && clientVersion != null && clientVersion != version &&
        request.header('x-inertia-async') != 'true') {
      return _headers(Response.text('', status: 409).withHeader('x-inertia-location', url));
    }
    var selected = <String, Object?>{'errors': <String, Object?>{}, ...props};
    if (partial && request.header('x-inertia-partial-component') == component) {
      final only = request.header('x-inertia-partial-data');
      final except = request.header('x-inertia-partial-except');
      if (only != null) {
        final keys = only.split(',').map((v) => v.trim()).toSet();
        selected = {for (final entry in selected.entries) if (entry.key == 'errors' || keys.contains(entry.key)) entry.key: entry.value};
      }
      if (except != null) {
        final keys = except.split(',').map((v) => v.trim()).toSet();
        selected.removeWhere((k, _) => k != 'errors' && keys.contains(k));
      }
    }
    final page = {'component': component, 'props': selected, 'url': url, 'version': version};
    if (partial) return _headers(Response.json(page).withHeader('x-inertia', 'true'));
    // Script raw-text context: JSON Unicode escapes, not HTML entities.
    final data = jsonEncode(page).replaceAll('/', r'\/').replaceAll('<', r'\u003c')
        .replaceAll('>', r'\u003e').replaceAll('&', r'\u0026');
    final html = '<!doctype html><html><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<title>' + _escape.convert(title) + '</title></head><body>'
        '<script data-page="app" type="application/json">' + data + '</script>'
        '<div id="app"></div><script type="module" src="' + _escape.convert(asset) + '"></script>'
        '</body></html>';
    return _headers(Response.html(html));
  }

  Response redirect(String location) => _headers(Response.text('', status: 303).withHeader('location', _local(location)));
}
