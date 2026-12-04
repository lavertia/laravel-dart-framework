import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'codegen_snapshot.dart';
import 'embedded_flutter.dart';
import 'flutter_font_policy.dart';
import 'platform_configuration_snapshot.dart' show configureFlutterPlatforms;

const cliVersion = '0.2.0';
const starterTemplateUrl = 'https://github.com/lavertia/laravel-dart.git';
// Deliberately immutable. Updating this requires a reviewed source change.
const starterTemplateRef = '3058bcf111ac4085d7454f151fa4d4af5a721222';

typedef CliWriter = void Function(String message);

abstract interface class CliProcessRunner {
  Future<int> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    bool inheritStdio = false,
    Duration? timeout,
  });
}

final class SystemCliProcessRunner implements CliProcessRunner {
  const SystemCliProcessRunner();

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    bool inheritStdio = false,
    Duration? timeout,
  }) async {
    final child = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      mode: inheritStdio
          ? ProcessStartMode.inheritStdio
          : ProcessStartMode.normal,
      runInShell: false,
    );
    if (!inheritStdio) {
      // Do not retain unbounded command output or print transport credentials.
      unawaited(child.stdout.drain<void>());
      unawaited(child.stderr.drain<void>());
    }
    final result = child.exitCode;
    if (timeout == null) return result;
    try {
      return await result.timeout(timeout);
    } on TimeoutException {
      child.kill();
      try {
        return await result.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        child.kill(ProcessSignal.sigkill);
        await result.timeout(const Duration(seconds: 2), onTimeout: () => 124);
        return 124;
      }
    }
  }
}

final class CliUsageException implements Exception {
  const CliUsageException(this.message);
  final String message;
}

/// AOT-self-contained CLI. Flutter is only consulted by explicit Flutter setup.
/// Filesystem changes assume a user-controlled parent directory. Portable Dart
/// APIs cannot make path checks race-proof against a hostile local writer.
final class LaravelCli {
  LaravelCli({
    CliProcessRunner? processes,
    CliWriter? write,
    CliWriter? error,
    Map<String, String>? flutterAssets,
    Map<String, String>? flutterBinaryAssets,
  }) : processes = processes ?? const SystemCliProcessRunner(),
       write = write ?? stdout.writeln,
       error = error ?? stderr.writeln,
       flutterAssets = Map.unmodifiable(flutterAssets ?? embeddedFlutterAssets),
       flutterBinaryAssets = Map.unmodifiable(
         flutterBinaryAssets ?? embeddedFlutterBinaryAssets,
       );

  final CliProcessRunner processes;
  final CliWriter write, error;
  final Map<String, String> flutterAssets;
  final Map<String, String> flutterBinaryAssets;

  Future<int> run(List<String> arguments, {Directory? workingDirectory}) async {
    try {
      final cwd = Directory(
        await (workingDirectory ?? Directory.current).resolveSymbolicLinks(),
      );
      if (arguments.length == 1 && arguments.single == '--cli-version') {
        write('Laravel Dart CLI $cliVersion');
        return 0;
      }
      if (arguments.length == 1 && arguments.single == '--cli-help') {
        write('Laravel Dart CLI $cliVersion');
        write('  new NAME [--api] [--inertia] [--flutter] [--dry-run]');
        write('  install:flutter [--directory flutter_app] [--dry-run]');
        write(
          '  generate:client --schema contract.json --output generated_client [--dry-run]',
        );
        write(
          '  Other commands are forwarded to the trusted project Artisan entrypoint.',
        );
        return 0;
      }
      if (arguments.isNotEmpty && arguments.first == 'new') {
        return await _newProject(cwd, arguments.sublist(1));
      }
      final root = await findProject(cwd);
      if (arguments.isNotEmpty && arguments.first == 'install:flutter') {
        final options = _options(
          arguments.sublist(1),
          flags: {'dry-run'},
          values: {'directory'},
        );
        final relative = options['directory'] ?? 'flutter_app';
        if (options.containsKey('dry-run')) {
          final target = await _newTarget(root, relative);
          _flutterPackageName(relative);
          _validateAssets();
          write('Would create Flutter client: ${target.path}');
          write(
            'Would use flutter create --no-pub and embedded optional packages. Backend files remain unchanged.',
          );
          return 0;
        }
        await _installFlutter(root, relative);
        return 0;
      }
      if (arguments.isNotEmpty && arguments.first == 'generate:client') {
        return await _generate(root, arguments.sublist(1));
      }
      // Core commands never check Flutter and keep exact argv/stdin/exit status.
      return await processes.run(
        'dart',
        ['run', 'bin/artisan.dart', ...arguments],
        workingDirectory: root.path,
        inheritStdio: true,
      );
    } on CliUsageException catch (failure) {
      error(failure.message);
      return 2;
    } on ContractFormatException catch (failure) {
      error(failure.message);
      return 2;
    } on ProcessException {
      error(
        'Required command could not start. Check Dart, Git, or the explicitly requested Flutter SDK on PATH.',
      );
      return 1;
    } on FileSystemException {
      error(
        'Filesystem operation failed. Check ownership, paths, and available space.',
      );
      return 1;
    } on FormatException {
      error('Input is not valid UTF-8 or configuration data.');
      return 2;
    } catch (_) {
      error(
        'Command failed. Existing project files were not intentionally replaced.',
      );
      return 1;
    }
  }

  static Future<Directory> findProject(Directory start) async {
    var directory = Directory(await start.resolveSymbolicLinks());
    while (true) {
      final marker = File(_join(directory.path, '.laravel-dart'));
      final type = await FileSystemEntity.type(marker.path, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        if (type != FileSystemEntityType.file ||
            await marker.length() > 64 ||
            (await marker.readAsString()).trim() != 'laravel-dart-v1') {
          throw const CliUsageException('Invalid Laravel Dart project marker.');
        }
        for (final path in ['bin', 'bin/artisan.dart', 'pubspec.yaml']) {
          final expected = path == 'bin'
              ? FileSystemEntityType.directory
              : FileSystemEntityType.file;
          if (await FileSystemEntity.type(
                _join(directory.path, path),
                followLinks: false,
              ) !=
              expected) {
            throw const CliUsageException(
              'Laravel Dart project is incomplete or contains a linked entrypoint.',
            );
          }
        }
        return directory;
      }
      if (directory.parent.path == directory.path) break;
      directory = directory.parent;
    }
    throw const CliUsageException(
      'No Laravel Dart project found. Run inside a trusted project containing .laravel-dart.',
    );
  }

  static Map<String, String> _options(
    List<String> args, {
    required Set<String> flags,
    required Set<String> values,
  }) {
    final result = <String, String>{};
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (!arg.startsWith('--') || arg.contains('='))
        throw const CliUsageException(
          'Invalid CLI option. Use --cli-help for supported syntax.',
        );
      final name = arg.substring(2);
      if (result.containsKey(name))
        throw const CliUsageException('Duplicate CLI option.');
      if (flags.contains(name)) {
        result[name] = 'true';
      } else if (values.contains(name) &&
          i + 1 < args.length &&
          !args[i + 1].startsWith('--')) {
        result[name] = args[++i];
      } else {
        throw const CliUsageException(
          'Unknown option or missing option value.',
        );
      }
    }
    return result;
  }

  Future<int> _newProject(Directory parent, List<String> args) async {
    if (args.isEmpty ||
        !RegExp(r'^[a-z][a-z0-9_-]{0,47}$').hasMatch(args.first)) {
      throw const CliUsageException(
        'Use new NAME with a lowercase project directory name.',
      );
    }
    final options = _options(
      args.sublist(1),
      flags: {'api', 'inertia', 'flutter', 'dry-run'},
      values: {},
    );
    final name = args.first;
    final target = await _newTarget(parent, name);
    if (options.containsKey('flutter')) _validateAssets();
    if (options.containsKey('dry-run')) {
      write('Would create API project: ${target.path}');
      write('Pinned template: $starterTemplateUrl@$starterTemplateRef');
      if (options.containsKey('inertia'))
        write(
          'Would enable the local Inertia demo; Node dependencies are installed explicitly afterward.',
        );
      if (options.containsKey('flutter'))
        write(
          'Would create optional flutter_app with the Flutter SDK and embedded package sources.',
        );
      return 0;
    }
    final stage = await parent.createTemp('.laravel-new-');
    var committed = false;
    try {
      await _checked(
        'git',
        ['init', '--quiet', stage.path],
        parent.path,
        'Unable to initialize the pinned template.',
      );
      await _checked(
        'git',
        [
          '-C',
          stage.path,
          'fetch',
          '--quiet',
          '--depth=1',
          '--no-tags',
          starterTemplateUrl,
          starterTemplateRef,
        ],
        parent.path,
        'Unable to fetch the pinned starter revision.',
      );
      await _checked(
        'git',
        ['-C', stage.path, 'checkout', '--quiet', '--detach', 'FETCH_HEAD'],
        parent.path,
        'Unable to check out the pinned starter revision.',
      );
      await _validateSnapshot(stage);
      await findProject(stage);
      final git = Directory(_join(stage.path, '.git'));
      if (await FileSystemEntity.type(git.path, followLinks: false) ==
          FileSystemEntityType.directory)
        await git.delete(recursive: true);
      final envSource = File(_join(stage.path, '.env.example'));
      if (await FileSystemEntity.type(envSource.path, followLinks: false) ==
          FileSystemEntityType.file) {
        var env = await _readBounded(envSource, 65536);
        if (options.containsKey('inertia')) {
          env = env.replaceAll(
            RegExp(r'^INERTIA_DEMO=false$', multiLine: true),
            'INERTIA_DEMO=true',
          );
        }
        await _writeNew(File(_join(stage.path, '.env')), env);
      }
      if (options.containsKey('flutter'))
        await _installFlutter(stage, 'flutter_app', announce: false);
      await _assertAbsent(target.path);
      await stage.rename(target.path);
      committed = true;
      write('Created project: ${target.path}');
      write('Template revision: $starterTemplateRef');
      write(
        'Next: cd $name; dart pub get --enforce-lockfile; dart run bin/artisan.dart serve',
      );
      if (options.containsKey('inertia'))
        write('Inertia: npm ci; npm run build; open /inertia after serving.');
      if (options.containsKey('flutter'))
        write(
          'Flutter: cd flutter_app; flutter pub get --enforce-lockfile; flutter run with an explicit API_BASE_URL.',
        );
      return 0;
    } finally {
      if (!committed) await _removeStage(stage);
    }
  }

  Future<void> _checked(
    String executable,
    List<String> args,
    String cwd,
    String failure, {
    Duration timeout = const Duration(minutes: 2),
  }) async {
    if (await processes.run(
          executable,
          args,
          workingDirectory: cwd,
          timeout: timeout,
        ) !=
        0)
      throw CliUsageException(failure);
  }

  void _validateAssets() {
    if (!flutterAssets.containsKey('pubspec.yaml') ||
        !flutterAssets.containsKey('pubspec.lock') ||
        !flutterAssets.containsKey('lib/main.dart') ||
        !flutterAssets.containsKey('tool/configure_platforms.dart') ||
        !flutterAssets.containsKey('tool/generate_translations.dart') ||
        !flutterAssets.containsKey('packages/laravel_client/pubspec.yaml') ||
        !flutterAssets.containsKey('packages/laravel_contracts/pubspec.yaml') ||
        !flutterAssets.containsKey('packages/laravel_flutter/pubspec.yaml')) {
      throw const CliUsageException(
        'This CLI build has no complete Flutter template. Install a verified CLI release.',
      );
    }
    if (flutterAssets.length + flutterBinaryAssets.length > 512)
      throw const CliUsageException('Flutter template exceeds its file bound.');
    var total = 0;
    for (final entry in flutterAssets.entries) {
      _relative(entry.key);
      if (entry.key.startsWith('.') ||
          entry.key.contains('/.') ||
          entry.key == '.env' ||
          flutterFontLicenses.containsKey(entry.key))
        throw const CliUsageException('Unsafe Flutter template file.');
      total += utf8.encode(entry.value).length;
      if (total > 8388608)
        throw const CliUsageException('Flutter template exceeds 8 MiB.');
    }
    for (final entry in flutterBinaryAssets.entries) {
      final license = flutterFontLicenses[entry.key];
      if (license == null ||
          (flutterAssets[license]?.trim().isEmpty ?? true) ||
          (flutterAssets[flutterFontNotice]?.trim().isEmpty ?? true)) {
        throw const CliUsageException(
          'Embedded font or its license metadata is missing or unsupported.',
        );
      }
      try {
        total += decodeEmbeddedFlutterFont(entry.key, entry.value).length;
      } on FormatException {
        throw const CliUsageException(
          'Embedded font data is invalid or exceeds its supported size.',
        );
      }
      if (total > 8388608)
        throw const CliUsageException('Flutter template exceeds 8 MiB.');
    }
    for (final path in flutterFontLicenses.keys) {
      if (flutterAssets['pubspec.yaml']!.contains(path) &&
          !flutterBinaryAssets.containsKey(path)) {
        throw const CliUsageException(
          'Flutter template is missing a declared font asset.',
        );
      }
    }
  }

  Future<void> _installFlutter(
    Directory root,
    String relative, {
    bool announce = true,
  }) async {
    _validateAssets();
    final target = await _newTarget(root, relative);
    final packageName = _flutterPackageName(relative);

    await _checked(
      'flutter',
      ['--version', '--machine'],
      root.path,
      'Flutter SDK is required only for this optional command. Install it and retry.',
    );
    await _createFlutter(
      root,
      target,
      relative,
      packageName,
      announce: announce,
    );
  }

  static String _flutterPackageName(String relative) {
    final packageName = relative.split('/').last.replaceAll('-', '_');
    if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(packageName) ||
        {'flutter', 'dart', 'test'}.contains(packageName)) {
      throw const CliUsageException(
        'Flutter directory must end in a valid lowercase package name.',
      );
    }
    return packageName;
  }

  Future<void> _createFlutter(
    Directory root,
    Directory target,
    String relative,
    String packageName, {
    required bool announce,
  }) async {
    // Sibling staging keeps temporary Flutter output outside the backend root.
    final stage = await root.parent.createTemp('.laravel-flutter-');
    var committed = false;
    try {
      await _checked(
        'flutter',
        [
          'create',
          '--no-pub',
          '--platforms',
          'android,ios,macos,web',
          '--project-name',
          packageName,
          stage.path,
        ],
        root.parent.path,
        'Flutter scaffold creation failed.',
        timeout: const Duration(minutes: 5),
      );
      await _validateSnapshot(stage);
      // The SDK counter-app test does not describe the supplied catalog app.
      // This removes only a newly generated file inside our private staging.
      final defaultTest = File(_join(stage.path, 'test/widget_test.dart'));
      if (!flutterAssets.containsKey('test/widget_test.dart') &&
          await FileSystemEntity.type(defaultTest.path, followLinks: false) ==
              FileSystemEntityType.file) {
        await defaultTest.delete();
      }
      for (final entry in flutterAssets.entries) {
        final file = await _safeAssetFile(stage, entry.key);
        var content = entry.value;
        if (entry.key == 'pubspec.yaml') {
          content = content.replaceFirst(
            RegExp(
              r'^name:[ \t]*(?:laravel_flutter_catalog|flutter_catalog)[ \t]*$',
              multiLine: true,
            ),
            'name: $packageName',
          );
          content = content.replaceAll(
            'path: ../../packages/',
            'path: packages/',
          );
        }
        if (entry.key == 'pubspec.lock') {
          content = content.replaceAll(
            'path: "../../packages/',
            'path: "packages/',
          );
        }
        if (!entry.key.startsWith('packages/'))
          content = content
              .replaceAll('package:flutter_catalog/', 'package:$packageName/')
              .replaceAll(
                'package:laravel_flutter_catalog/',
                'package:$packageName/',
              );
        await file.writeAsString(content, flush: true);
      }
      for (final entry in flutterBinaryAssets.entries) {
        final file = await _safeAssetFile(stage, entry.key);
        await file.writeAsBytes(
          decodeEmbeddedFlutterFont(entry.key, entry.value),
          flush: true,
        );
      }
      await configureFlutterPlatforms(stage);
      await _validateSnapshot(stage);
      await _assertAbsent(target.path);
      await stage.rename(target.path);
      committed = true;
      if (announce) {
        write('Created optional Flutter client: ${target.path}');
        write(
          'Backend files were not changed. Optional package sources are vendored in the client packages directory.',
        );
        write(
          'Next: cd $relative; flutter pub get --enforce-lockfile; flutter run with an explicit API_BASE_URL.',
        );
      }
    } finally {
      if (!committed) await _removeStage(stage);
    }
  }

  Future<int> _generate(Directory root, List<String> args) async {
    final options = _options(
      args,
      flags: {'dry-run'},
      values: {'schema', 'output'},
    );
    if (!options.containsKey('schema') || !options.containsKey('output'))
      throw const CliUsageException(
        'Use generate:client --schema relative.json --output new_directory.',
      );
    final schema = await _existingFile(root, options['schema']!);
    final generated = DartClientGenerator().generate(
      await _readBounded(schema, DartClientGenerator.maxSchemaBytes),
    );
    final relative = options['output']!;
    final target = await _target(root, relative);
    final kind = await FileSystemEntity.type(target.path, followLinks: false);
    if (kind != FileSystemEntityType.notFound) {
      if (kind == FileSystemEntityType.directory &&
          await _matches(target, generated.files)) {
        write(
          'Generated client already matches the contract; no files changed.',
        );
        return 0;
      }
      throw const CliUsageException(
        'Output already exists with different content. Choose a new output directory; existing files are never overwritten.',
      );
    }
    if (options.containsKey('dry-run')) {
      write(
        'Would generate ${generated.files.length} files in ${target.path}; no network or Flutter SDK required.',
      );
      return 0;
    }
    final stage = await target.parent.createTemp('.laravel-generated-');
    var committed = false;
    try {
      for (final entry in generated.files.entries)
        await _writeNew(File(_join(stage.path, entry.key)), entry.value);
      await _assertAbsent(target.path);
      await stage.rename(target.path);
      committed = true;
      write('Generated typed DTOs and client in ${target.path}');
      write(
        'Add the optional laravel_client package to the consuming app and format the generated Dart files.',
      );
      return 0;
    } finally {
      if (!committed) await _removeStage(stage);
    }
  }

  static Future<bool> _matches(
    Directory target,
    Map<String, String> expected,
  ) async {
    final entries = await target.list(followLinks: false).toList();
    if (entries.length != expected.length) return false;
    for (final entry in expected.entries) {
      final file = File(_join(target.path, entry.key));
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.length() != utf8.encode(entry.value).length ||
          await _readBounded(file, 2097152) != entry.value)
        return false;
    }
    return true;
  }

  static String _join(String root, String relative) =>
      root +
      Platform.pathSeparator +
      relative.replaceAll('/', Platform.pathSeparator);
  static List<String> _relative(String path) {
    if (path.isEmpty ||
        path.length > 512 ||
        path.contains('\\') ||
        path.contains(':'))
      throw const CliUsageException(
        'Use a bounded relative path without traversal or links.',
      );
    final segments = path.split('/');
    if (segments.length > 16 ||
        segments.any(
          (part) =>
              part == '.' ||
              part == '..' ||
              !RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]{0,119}$').hasMatch(part),
        )) {
      throw const CliUsageException(
        'Use a bounded relative path without traversal or links.',
      );
    }
    return segments;
  }

  static Future<Directory> _target(Directory root, String relative) async {
    final segments = _relative(relative);
    var parent = root;
    for (final segment in segments.take(segments.length - 1)) {
      parent = Directory(_join(parent.path, segment));
      if (await FileSystemEntity.type(parent.path, followLinks: false) !=
          FileSystemEntityType.directory)
        throw const CliUsageException(
          'Target parent directories must already exist and must not be links.',
        );
    }
    return Directory(_join(parent.path, segments.last));
  }

  static Future<Directory> _newTarget(Directory root, String relative) async {
    final target = await _target(root, relative);
    await _assertAbsent(target.path);
    return target;
  }

  static Future<void> _assertAbsent(String path) async {
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.notFound)
      throw const CliUsageException(
        'Target already exists. Existing directories, files, and links are never replaced.',
      );
  }

  static Future<File> _existingFile(Directory root, String relative) async {
    final target = await _target(root, relative);
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.file)
      throw const CliUsageException(
        'Schema must be an existing regular project file, not a link.',
      );
    return File(target.path);
  }

  static Future<String> _readBounded(File file, int max) async {
    final bytes = <int>[];
    await for (final chunk in file.openRead(0, max + 1)) {
      bytes.addAll(chunk);
      if (bytes.length > max)
        throw const CliUsageException(
          'Input file exceeds the supported size limit.',
        );
    }
    return utf8.decode(bytes);
  }

  static Future<void> _writeNew(File file, String content) async {
    await file.create(exclusive: true);
    await file.writeAsString(content, flush: true);
  }

  static Future<File> _safeAssetFile(Directory stage, String relative) async {
    final parts = _relative(relative);
    var directory = stage;
    for (final part in parts.take(parts.length - 1)) {
      directory = Directory(_join(directory.path, part));
      final kind = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
      if (kind == FileSystemEntityType.notFound) {
        await directory.create();
      } else if (kind != FileSystemEntityType.directory) {
        throw const CliUsageException(
          'Template output contains an unsafe parent.',
        );
      }
    }
    final file = File(_join(directory.path, parts.last));
    final kind = await FileSystemEntity.type(file.path, followLinks: false);
    if (kind != FileSystemEntityType.notFound &&
        kind != FileSystemEntityType.file)
      throw const CliUsageException('Template output contains an unsafe file.');
    return file;
  }

  static Future<void> _validateSnapshot(Directory root) async {
    var count = 0, bytes = 0;
    await for (final entry in root.list(recursive: true, followLinks: false)) {
      final relative = entry.path
          .substring(root.path.length + 1)
          .replaceAll(Platform.pathSeparator, '/');
      if (relative == '.git' || relative.startsWith('.git/')) continue;
      if (++count > 10000)
        throw const CliUsageException('Template contains too many files.');
      final type = await FileSystemEntity.type(entry.path, followLinks: false);
      if (type == FileSystemEntityType.link ||
          (type != FileSystemEntityType.file &&
              type != FileSystemEntityType.directory))
        throw const CliUsageException(
          'Template contains unsupported linked or special files.',
        );
      if (type == FileSystemEntityType.file) {
        bytes += await File(entry.path).length();
        if (bytes > 67108864)
          throw const CliUsageException(
            'Template exceeds the supported size limit.',
          );
      }
    }
  }

  static Future<void> _removeStage(Directory stage) async {
    final type = await FileSystemEntity.type(stage.path, followLinks: false);
    if (type == FileSystemEntityType.directory)
      await stage.delete(recursive: true);
    // A replaced staging link is not followed or recursively deleted.
  }
}
