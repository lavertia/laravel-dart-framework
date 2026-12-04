import 'dart:convert';
import 'dart:io';

import 'package:laravel_dart_cli/laravel_cli.dart';
import 'package:laravel_dart_cli/src/platform_configuration_snapshot.dart';
import 'package:test/test.dart';

final class FakeProcesses implements CliProcessRunner {
  final calls =
      <
        ({String executable, List<String> arguments, String cwd, bool inherit})
      >[];
  int forwardedExit = 0;
  bool failFlutter = false;
  bool includePlatforms = false;
  Future<void> Function()? onFlutterCreate;

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    bool inheritStdio = false,
    Duration? timeout,
  }) async {
    calls.add((
      executable: executable,
      arguments: List.of(arguments),
      cwd: workingDirectory,
      inherit: inheritStdio,
    ));
    if (executable == 'dart') return forwardedExit;
    if (executable == 'flutter' && arguments.first == 'create') {
      if (failFlutter) return 1;
      final stage = Directory(arguments.last);
      await Directory('${stage.path}/lib').create();
      await File('${stage.path}/lib/main.dart').writeAsString('old SDK demo');
      await File(
        '${stage.path}/pubspec.lock',
      ).writeAsString('SDK counter-app lock');
      await Directory('${stage.path}/test').create();
      await File(
        '${stage.path}/test/widget_test.dart',
      ).writeAsString('old SDK test');
      if (includePlatforms) {
        final files = {
          'android/app/src/main/AndroidManifest.xml':
              '<manifest><application android:label="test" /></manifest>',
          'android/app/src/debug/AndroidManifest.xml': '<manifest></manifest>',
          'ios/Runner.xcodeproj/project.pbxproj': List.filled(
            3,
            'INFOPLIST_FILE = Runner/Info.plist;',
          ).join('\n'),
          'macos/Runner/DebugProfile.entitlements':
              '<plist><dict><key>com.apple.security.cs.allow-jit</key><true/></dict></plist>',
          'macos/Runner/Release.entitlements': '<plist><dict></dict></plist>',
        };
        for (final entry in files.entries) {
          final file = File('${stage.path}/${entry.key}');
          await file.parent.create(recursive: true);
          await file.writeAsString(entry.value);
        }
      }
      await onFlutterCreate?.call();
    }
    if (executable == 'git' && arguments.contains('checkout')) {
      await project(Directory(arguments[1]));
      await File('${arguments[1]}/.env.example').writeAsString(
        'APP_ENV=local\nDB_CONNECTION=disabled\nINERTIA_DEMO=false\n',
      );
    }
    return 0;
  }
}

Future<void> project(Directory root) async {
  await Directory('${root.path}/bin').create(recursive: true);
  await Directory('${root.path}/lib').create();
  await File('${root.path}/.laravel-dart').writeAsString('laravel-dart-v1\n');
  await File('${root.path}/bin/artisan.dart').writeAsString('void main() {}\n');
  await File('${root.path}/pubspec.yaml').writeAsString('name: example\n');
}

const assets = {
  'pubspec.lock':
      'packages:\n  laravel_flutter:\n    description:\n      path: "../../packages/laravel_flutter"\n      relative: true\n',
  'pubspec.yaml':
      'name: laravel_flutter_catalog\ndependencies:\n  laravel_flutter:\n    path: ../../packages/laravel_flutter\n',
  'lib/main.dart': "import 'package:laravel_flutter_catalog/app.dart';\n",
  'lib/app.dart': 'class App {}\n',
  'tool/configure_platforms.dart': '// Fixture platform configuration.\n',
  'tool/generate_translations.dart': '// Fixture translation helper.\n',
  'packages/laravel_client/pubspec.yaml': 'name: laravel_client\n',
  'packages/laravel_contracts/pubspec.yaml': 'name: laravel_contracts\n',
  'packages/laravel_flutter/pubspec.yaml': 'name: laravel_flutter\n',
};
String schema() => jsonEncode({
  'version': 1,
  'models': [
    {
      'name': 'ThingDto',
      'fields': [
        {'name': 'id', 'type': 'int'},
      ],
    },
  ],
  'endpoints': [
    {
      'name': 'thing',
      'method': 'GET',
      'path': '/api/thing',
      'response': 'ThingDto',
    },
  ],
});

void main() {
  late Directory temporary, root;
  late FakeProcesses processes;
  late LaravelCli cli;
  late List<String> output;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('laravel-cli-test-');
    root = Directory('${temporary.path}/backend');
    await root.create();
    await project(root);
    processes = FakeProcesses();
    output = [];
    cli = LaravelCli(
      processes: processes,
      write: output.add,
      error: output.add,
      flutterAssets: assets,
      flutterBinaryAssets: const {},
    );
  });
  tearDown(() async => temporary.delete(recursive: true));

  test(
    'core commands forward exact argv, root, standard IO and exit without Flutter',
    () async {
      final child = await Directory('${root.path}/lib/nested').create();
      processes.forwardedExit = 7;
      expect(
        await cli.run([
          'make:model',
          'Example',
          'literal;\$HOME',
        ], workingDirectory: child),
        7,
      );
      expect(processes.calls, hasLength(1));
      final call = processes.calls.single;
      expect(call.executable, 'dart');
      expect(call.arguments, [
        'run',
        'bin/artisan.dart',
        'make:model',
        'Example',
        'literal;\$HOME',
      ]);
      // macOS systemTemp may use /var while the CLI resolves /private/var.
      expect(call.cwd, await root.resolveSymbolicLinks());
      expect(call.inherit, isTrue);
    },
  );

  test('Flutter dry run requires no SDK, process or target mutation', () async {
    expect(
      await cli.run(['install:flutter', '--dry-run'], workingDirectory: root),
      0,
    );
    expect(processes.calls, isEmpty);
    expect(await Directory('${root.path}/flutter_app').exists(), isFalse);
  });

  test(
    'Flutter stages outside backend, vendors packages and preserves backend',
    () async {
      final before = await File('${root.path}/bin/artisan.dart').readAsString();
      expect(await cli.run(['install:flutter'], workingDirectory: root), 0);
      expect(
        await File('${root.path}/bin/artisan.dart').readAsString(),
        before,
      );
      final pubspec = await File(
        '${root.path}/flutter_app/pubspec.yaml',
      ).readAsString();
      expect(pubspec, contains('name: flutter_app'));
      expect(pubspec, contains('path: packages/laravel_flutter'));
      final lock = await File(
        '${root.path}/flutter_app/pubspec.lock',
      ).readAsString();
      expect(lock, contains('path: "packages/laravel_flutter"'));
      expect(lock, isNot(contains('../../packages')));
      expect(
        await File('${root.path}/flutter_app/lib/main.dart').readAsString(),
        contains('package:flutter_app/'),
      );
      expect(
        await File('${root.path}/flutter_app/test/widget_test.dart').exists(),
        isFalse,
      );
      final create = processes.calls.last;
      expect(create.arguments, contains('--no-pub'));
      final canonicalRoot = await root.resolveSymbolicLinks();
      expect(
        create.arguments.last.startsWith(
          canonicalRoot + Platform.pathSeparator,
        ),
        isFalse,
      );
      expect(await cli.run(['install:flutter'], workingDirectory: root), 2);
    },
  );

  test(
    'rejects traversal, existing output and symlink ancestors before SDK',
    () async {
      await Link('${root.path}/linked').create(temporary.path);
      for (final directory in [
        '../outside',
        '/tmp/outside',
        'linked/client',
        'lib/../client',
        'bin',
        'Client',
        'flutter',
        '1client',
      ]) {
        expect(
          await cli.run([
            'install:flutter',
            '--directory',
            directory,
          ], workingDirectory: root),
          2,
        );
        expect(
          await cli.run([
            'install:flutter',
            '--directory',
            directory,
            '--dry-run',
          ], workingDirectory: root),
          2,
        );
      }
      expect(processes.calls, isEmpty);
    },
  );

  test(
    'preserves approved font bytes and rejects unsafe binary templates',
    () async {
      const path = 'assets/fonts/Roboto-Regular.ttf';
      const license = 'assets/fonts/Roboto-LICENSE.txt';
      final font = [0, 1, 0, 0, 255, 0, 128, 127, 13, 10, 0, 254, 42];
      final textAssets = {
        ...assets,
        license: 'Original font license fixture.\n',
        'assets/fonts/NOTICE.md': 'Original font provenance fixture.\n',
      };
      LaravelCli withBinary(
        Map<String, String> binary, {
        Map<String, String>? text,
      }) => LaravelCli(
        processes: processes,
        write: output.add,
        error: output.add,
        flutterAssets: text ?? textAssets,
        flutterBinaryAssets: binary,
      );
      final bundled = withBinary({path: base64Encode(font)});
      expect(await bundled.run(['install:flutter'], workingDirectory: root), 0);
      final file = File('${root.path}/flutter_app/$path');
      expect(await file.readAsBytes(), font);
      expect(
        await File('${root.path}/flutter_app/$license').readAsString(),
        textAssets[license],
      );
      expect(await bundled.run(['install:flutter'], workingDirectory: root), 2);
      expect(await file.readAsBytes(), font);

      final calls = processes.calls.length;
      for (final invalid in [
        withBinary({'assets/fonts/Unreviewed.ttf': base64Encode(font)}),
        withBinary({path: 'invalid base64'}),
        withBinary({path: base64Encode(List<int>.filled(1048577, 0))}),
        withBinary({path: base64Encode(font)}, text: assets),
        withBinary(
          {path: base64Encode(font)},
          text: {...textAssets, path: 'text collision'},
        ),
      ]) {
        expect(
          await invalid.run([
            'install:flutter',
            '--directory',
            'invalid_font',
            '--dry-run',
          ], workingDirectory: root),
          2,
        );
      }
      expect(processes.calls.length, calls);
      expect(await Directory('${root.path}/invalid_font').exists(), isFalse);
    },
  );

  test('configures native SDK permissions and remains idempotent', () async {
    processes.includePlatforms = true;
    expect(await cli.run(['install:flutter'], workingDirectory: root), 0);
    final client = Directory('${root.path}/flutter_app');
    final main = await File(
      '${client.path}/android/app/src/main/AndroidManifest.xml',
    ).readAsString();
    expect(main, contains('android.permission.INTERNET'));
    expect(main, contains('android:allowBackup="false"'));
    expect(main, isNot(contains('cleartextTrafficPermitted')));
    final debug = await File(
      '${client.path}/android/app/src/debug/res/xml/laravel_dev_network_security.xml',
    ).readAsString();
    expect(
      debug,
      contains('<base-config cleartextTrafficPermitted="false" />'),
    );
    expect(debug, contains('10.0.2.2'));
    final ios = await File(
      '${client.path}/ios/Runner.xcodeproj/project.pbxproj',
    ).readAsString();
    expect(
      'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;'.allMatches(ios),
      hasLength(3),
    );
    final mac = await File(
      '${client.path}/macos/Runner/DebugProfile.entitlements',
    ).readAsString();
    expect(mac, contains('com.apple.security.cs.allow-jit'));
    expect(mac, contains('com.apple.security.network.client'));
    expect(mac, contains('keychain-access-groups'));
    await configureFlutterPlatforms(client);
    expect(
      await File(
        '${client.path}/ios/Runner.xcodeproj/project.pbxproj',
      ).readAsString(),
      ios,
    );
    expect(
      await File(
        '${client.path}/macos/Runner/DebugProfile.entitlements',
      ).readAsString(),
      mac,
    );
  });

  test(
    'unknown native SDK template fails before committing a client',
    () async {
      processes.includePlatforms = true;
      processes.onFlutterCreate = () async {
        final stage = processes.calls.last.arguments.last;
        await File(
          '$stage/ios/Runner.xcodeproj/project.pbxproj',
        ).writeAsString('different SDK shape');
      };
      expect(await cli.run(['install:flutter'], workingDirectory: root), 1);
      expect(await Directory('${root.path}/flutter_app').exists(), isFalse);
      expect(
        (await temporary.list().toList()).where(
          (entity) => entity.path.contains('.laravel-flutter-'),
        ),
        isEmpty,
      );
      expect(
        await File('${root.path}/bin/artisan.dart').readAsString(),
        'void main() {}\n',
      );
    },
  );

  test(
    'failed scaffold and target race keep backend and existing target untouched',
    () async {
      processes.failFlutter = true;
      expect(await cli.run(['install:flutter'], workingDirectory: root), 2);
      expect(await Directory('${root.path}/flutter_app').exists(), isFalse);
      expect(
        (await temporary.list().toList()).where(
          (entity) => entity.path.contains('.laravel-flutter-'),
        ),
        isEmpty,
      );
      processes.failFlutter = false;
      processes.onFlutterCreate = () async {
        await Directory('${root.path}/flutter_app').create();
        await File('${root.path}/flutter_app/keep.txt').writeAsString('keep');
      };
      expect(await cli.run(['install:flutter'], workingDirectory: root), 2);
      expect(
        await File('${root.path}/flutter_app/keep.txt').readAsString(),
        'keep',
      );
      expect(
        await File('${root.path}/flutter_app/pubspec.yaml').exists(),
        isFalse,
      );
    },
  );

  test(
    'new API project fetches exact trusted revision and does not invoke Flutter',
    () async {
      expect(
        await cli.run([
          'new',
          'fresh-api',
          '--api',
        ], workingDirectory: temporary),
        0,
      );
      expect(
        await File('${temporary.path}/fresh-api/.laravel-dart').exists(),
        isTrue,
      );
      final fetch = processes.calls.singleWhere(
        (call) => call.arguments.contains('fetch'),
      );
      expect(fetch.arguments, contains(starterTemplateUrl));
      expect(fetch.arguments.last, starterTemplateRef);
      expect(
        processes.calls.any((call) => call.executable == 'flutter'),
        isFalse,
      );
      expect(
        await cli.run(['new', 'fresh-api'], workingDirectory: temporary),
        2,
      );
    },
  );

  test(
    'new supports Inertia and optional Flutter in a single staged project',
    () async {
      expect(
        await cli.run([
          'new',
          'full-app',
          '--api',
          '--inertia',
          '--flutter',
        ], workingDirectory: temporary),
        0,
      );
      expect(
        await File('${temporary.path}/full-app/.env').readAsString(),
        contains('INERTIA_DEMO=true'),
      );
      expect(
        await File(
          '${temporary.path}/full-app/flutter_app/packages/laravel_client/pubspec.yaml',
        ).exists(),
        isTrue,
      );
    },
  );

  test(
    'generation is offline, deterministic and never overwrites changed files',
    () async {
      await File('${root.path}/contract.json').writeAsString(schema());
      final args = [
        'generate:client',
        '--schema',
        'contract.json',
        '--output',
        'lib/generated',
      ];
      expect(await cli.run([...args, '--dry-run'], workingDirectory: root), 0);
      expect(await Directory('${root.path}/lib/generated').exists(), isFalse);
      expect(await cli.run(args, workingDirectory: root), 0);
      expect(await cli.run(args, workingDirectory: root), 0);
      expect(processes.calls, isEmpty);
      final outputFile = File('${root.path}/lib/generated/models.dart');
      await outputFile.writeAsString('keep my changes');
      expect(await cli.run(args, workingDirectory: root), 2);
      expect(await outputFile.readAsString(), 'keep my changes');
    },
  );

  test(
    'rejects linked schema and malformed contract without source leakage',
    () async {
      final file = File('${temporary.path}/private.json');
      await file.writeAsString('{secret:DO_NOT_LOG}');
      await Link('${root.path}/schema.json').create(file.path);
      expect(
        await cli.run([
          'generate:client',
          '--schema',
          'schema.json',
          '--output',
          'output',
        ], workingDirectory: root),
        2,
      );
      await File(
        '${root.path}/invalid.json',
      ).writeAsString('{secret:DO_NOT_LOG}');
      expect(
        await cli.run([
          'generate:client',
          '--schema',
          'invalid.json',
          '--output',
          'output',
        ], workingDirectory: root),
        2,
      );
      expect(output.join('\n'), isNot(contains('DO_NOT_LOG')));
      expect(await Directory('${root.path}/output').exists(), isFalse);
    },
  );
}
