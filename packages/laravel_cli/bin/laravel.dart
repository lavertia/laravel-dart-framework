import 'dart:io';

Future<void> main(List<String> arguments) async {
  if (arguments.length == 1 && arguments.single == '--cli-version') {
    stdout.writeln('Laravel Dart CLI 0.1.0');
    return;
  }
  try {
    var directory = Directory(await Directory.current.resolveSymbolicLinks());
    while (true) {
      final marker = File(
        directory.path + Platform.pathSeparator + '.laravel-dart',
      );
      final type = await FileSystemEntity.type(marker.path, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        if (type != FileSystemEntityType.file ||
            await marker.length() > 64 ||
            (await marker.readAsString()).trim() != 'laravel-dart-v1') {
          stderr.writeln('Invalid Laravel Dart project marker.');
          exitCode = 2;
          return;
        }
        final artisan = File(
          directory.path +
              Platform.pathSeparator +
              'bin' +
              Platform.pathSeparator +
              'artisan.dart',
        );
        final pubspec = File(
          directory.path + Platform.pathSeparator + 'pubspec.yaml',
        );
        if (!await artisan.exists() || !await pubspec.exists()) {
          stderr.writeln('Laravel Dart project is incomplete.');
          exitCode = 2;
          return;
        }
        // Never build a shell command. Inherit stdin for password prompts,
        // stdout/stderr for CLI output and the user's project environment.
        final child = await Process.start(
          'dart',
          ['run', 'bin/artisan.dart', ...arguments],
          workingDirectory: directory.path,
          mode: ProcessStartMode.inheritStdio,
        );
        exitCode = await child.exitCode;
        return;
      }
      final parent = directory.parent;
      if (parent.path == directory.path) break;
      directory = parent;
    }
    stderr.writeln(
      'No Laravel Dart project found. Run inside a trusted project containing .laravel-dart.',
    );
    exitCode = 2;
  } on ProcessException {
    stderr.writeln('Unable to launch Dart. Ensure the Dart SDK is on PATH.');
    exitCode = 1;
  } on FileSystemException {
    stderr.writeln('Unable to read the Laravel Dart project.');
    exitCode = 1;
  } on FormatException {
    stderr.writeln('Invalid Laravel Dart project marker.');
    exitCode = 2;
  }
}
