import 'dart:convert';
import 'dart:io';

/// Checks every resolved hosted Pub dependency against OSV. A network failure
/// is an audit failure, never a clean result. Run from the application root.
Future<void> main(List<String> arguments) async {
  if (arguments.length > 1 ||
      (arguments.isNotEmpty && !arguments.single.startsWith('--output='))) {
    stderr.writeln('Usage: dependency_audit [--output=report.json]');
    exitCode = 2;
    return;
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final deps = await Process.run(Platform.resolvedExecutable, [
      'pub',
      'deps',
      '--json',
    ]);
    if (deps.exitCode != 0)
      throw StateError('Dependency resolution unavailable.');
    final graph = jsonDecode(deps.stdout as String) as Map<String, dynamic>;
    final packages = (graph['packages'] as List).cast<Map<String, dynamic>>();
    final hosted = packages.where((p) => p['source'] == 'hosted').toList();
    if (hosted.isEmpty || hosted.length > 1000)
      throw StateError('Invalid dependency graph.');
    final findings = <Map<String, Object?>>[];
    for (var offset = 0; offset < hosted.length; offset += 100) {
      final batch = hosted.skip(offset).take(100).toList();
      final request = await client.postUrl(
        Uri.parse('https://api.osv.dev/v1/querybatch'),
      );
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'queries': [
            for (final package in batch)
              {
                'package': {'name': package['name'], 'ecosystem': 'Pub'},
                'version': package['version'],
              },
          ],
        }),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != 200)
        throw StateError('Advisory service unavailable.');
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        bytes.addAll(chunk);
        if (bytes.length > 8 * 1024 * 1024)
          throw StateError('Advisory response exceeded limit.');
      }
      final results =
          (jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>)['results']
              as List;
      if (results.length != batch.length)
        throw StateError('Incomplete advisory response.');
      for (var index = 0; index < batch.length; index++) {
        final result = results[index] as Map<String, dynamic>;
        if (result.containsKey('next_page_token'))
          throw StateError('Paginated advisory result requires review.');
        final vulnerabilities = result['vulns'] as List? ?? const [];
        if (vulnerabilities.isNotEmpty)
          findings.add({
            'package': batch[index]['name'],
            'version': batch[index]['version'],
            'advisories': [
              for (final value in vulnerabilities) (value as Map)['id'],
            ],
          });
      }
    }
    final report = {
      'checked_at_utc': DateTime.now().toUtc().toIso8601String(),
      'source': 'https://api.osv.dev/v1/querybatch',
      'ecosystem': 'Pub',
      'hosted_packages_checked': hosted.length,
      'unscanned_local_git_sdk_packages': [
        for (final package in packages.where((p) => p['source'] != 'hosted'))
          {
            'name': package['name'],
            'version': package['version'],
            'source': package['source'],
          },
      ],
      'findings': findings,
      'status': findings.isEmpty ? 'no_known_advisories' : 'advisories_found',
      'limits': 'Known published advisories only; not an independent source or security audit.',
    };
    final encoded = const JsonEncoder.withIndent('  ').convert(report);
    if (arguments.isNotEmpty) {
      final file = File(arguments.single.substring('--output='.length));
      await file.parent.create(recursive: true);
      await file.writeAsString('$encoded\n');
    }
    stdout.writeln(encoded);
    if (findings.isNotEmpty) exitCode = 1;
  } catch (_) {
    stderr.writeln(
      'Dependency advisory audit failed or is incomplete; do not record a clean result.',
    );
    exitCode = 2;
  } finally {
    client.close(force: true);
  }
}
