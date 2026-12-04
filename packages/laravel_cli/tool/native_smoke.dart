import 'dart:convert';
import 'dart:io';

/// Run after dart build cli. Proves the compiled launcher needs neither Dart,
/// Flutter, a package-config file, nor its source checkout for offline commands.
Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln('Usage: dart tool/native_smoke.dart path/to/native/laravel');
    exitCode = 64;
    return;
  }
  final executable = await File(arguments.single).resolveSymbolicLinks();
  final temporary = await Directory.systemTemp.createTemp('laravel-native-');
  try {
    final root = Directory('${temporary.path}/project');
    await Directory('${root.path}/bin').create(recursive: true);
    await Directory('${root.path}/lib').create();
    await File('${root.path}/.laravel-dart').writeAsString('laravel-dart-v1\n');
    await File('${root.path}/pubspec.yaml').writeAsString('name: fixture\n');
    await File(
      '${root.path}/bin/artisan.dart',
    ).writeAsString('void main() {}\n');
    await File('${root.path}/contract.json').writeAsString(
      jsonEncode({
        'version': 1,
        'models': [
          {
            'name': 'RecordDto',
            'fields': [
              {'name': 'id', 'type': 'int'},
            ],
          },
        ],
        'endpoints': [
          {
            'name': 'record',
            'method': 'GET',
            'path': '/api/record',
            'response': 'RecordDto',
          },
        ],
      }),
    );
    Future<void> run(List<String> args) async {
      final result = await Process.run(
        executable,
        args,
        workingDirectory: root.path,
        environment: {'PATH': '${temporary.path}/no-toolchain'},
      );
      if (result.exitCode != 0) {
        throw StateError(
          'Native offline command failed (${result.exitCode}): ${args.first}.',
        );
      }
    }

    await run(['--cli-version']);
    await run(['--cli-help']);
    await run(['new', 'another', '--api', '--dry-run']);
    await run(['install:flutter', '--dry-run']);
    const generate = [
      'generate:client',
      '--schema',
      'contract.json',
      '--output',
      'lib/generated',
    ];
    await run([...generate, '--dry-run']);
    if (await Directory('${root.path}/lib/generated').exists()) {
      throw StateError('Native dry run unexpectedly created output.');
    }
    await run(generate);
    await run(generate);
    final generated = await File(
      '${root.path}/lib/generated/api_client.dart',
    ).readAsString();
    if (!generated.contains('final class GeneratedApi')) {
      throw StateError('Native generated output is incomplete.');
    }
    if (await Directory('${root.path}/flutter_app').exists() ||
        await Directory('${root.path}/another').exists()) {
      throw StateError('Native scaffold dry run unexpectedly created output.');
    }
    stdout.writeln(
      'Native launcher offline smoke passed with no toolchain on PATH.',
    );
  } finally {
    await temporary.delete(recursive: true);
  }
}
