import 'dart:convert';
import 'dart:io';

/// Executed in the backend package with only the standalone Dart SDK installed.
Future<void> main() async {
  final result = await Process.run(Platform.resolvedExecutable, [
    'pub',
    'deps',
    '--json',
  ]);
  if (result.exitCode != 0) {
    stderr.writeln('Could not inspect the resolved backend dependency graph.');
    exitCode = 1;
    return;
  }
  final graph = jsonDecode(result.stdout as String) as Map;
  const forbidden = {
    'flutter',
    'flutter_test',
    'flutter_secure_storage',
    'material_ui',
    'laravel_contracts',
    'laravel_client',
    'laravel_flutter',
    'laravel_codegen',
  };
  final included = (graph['packages'] as List)
      .map((package) => (package as Map)['name'] as String)
      .where(forbidden.contains)
      .toList();
  if (included.isNotEmpty) {
    stderr.writeln('Backend acquired optional client dependencies: $included');
    exitCode = 1;
    return;
  }
  stdout.writeln(
    'Backend dependency graph is independent of Flutter and client packages.',
  );
}
