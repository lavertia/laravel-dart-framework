import 'dart:io';

/// Slang's post-process builder cannot replace committed source outputs in a
/// fresh build_runner graph. Remove only our three known generated files first,
/// retaining their exact bytes so a failed generation can restore the checkout.
Future<void> main() async {
  const paths = [
    'lib/core/i18n/generated/translations.g.dart',
    'lib/core/i18n/generated/translations_en.g.dart',
    'lib/core/i18n/generated/translations_ar.g.dart',
  ];
  if (!await File('lib/core/i18n/en.i18n.json').exists() ||
      !await File('lib/core/i18n/ar.i18n.json').exists() ||
      !await File('build.yaml').exists()) {
    stderr.writeln('Run from the Flutter catalog application directory.');
    exitCode = 64;
    return;
  }
  final originals = <String, List<int>?>{};
  for (final path in paths) {
    final file = File(path);
    originals[path] = await file.exists() ? await file.readAsBytes() : null;
  }
  var success = false;
  try {
    for (final path in paths) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'build_runner',
      'build',
    ], mode: ProcessStartMode.inheritStdio);
    final result = await process.exitCode;
    if (result != 0) {
      exitCode = result;
      return;
    }
    for (final path in paths) {
      if (!await File(path).exists()) {
        throw StateError(
          'Translation generation did not produce every expected output.',
        );
      }
    }
    success = true;
  } finally {
    if (!success) {
      for (final entry in originals.entries) {
        final file = File(entry.key);
        if (entry.value case final bytes?) {
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes);
        } else if (await file.exists()) {
          await file.delete();
        }
      }
      stderr.writeln(
        'Translation generation failed; restored the previous generated files.',
      );
    }
  }
}
