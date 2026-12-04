// GENERATED from examples/flutter_catalog/tool/configure_platforms.dart.
// Run tool/sync_embedded.dart; do not maintain a separate implementation.
import 'dart:io';

/// Applies the catalog's native permissions to a Flutter SDK-generated project.
///
/// The installer also calls this function on its private staging directory. The
/// implementation deliberately uses only Dart core libraries, so it works in an
/// AOT CLI before Flutter dependency resolution. Unsupported template shapes
/// fail before any files are written.
Future<void> configureFlutterPlatforms(Directory root) async {
  final changes = <String, String>{};
  File file(String relative) => File('${root.path}/$relative');
  Future<String> read(String relative) => file(relative).readAsString();
  void stage(String relative, String value) => changes[relative] = value;

  const androidMain = 'android/app/src/main/AndroidManifest.xml';
  if (await file(androidMain).exists()) {
    var manifest = await read(androidMain);
    if (!manifest.contains('android.permission.INTERNET')) {
      manifest = _beforeClosing(
        manifest,
        '</manifest>',
        '    <uses-permission android:name="android.permission.INTERNET" />\n',
        androidMain,
      );
    }
    if (RegExp(r'android:allowBackup="[^"]*"').hasMatch(manifest)) {
      manifest = manifest.replaceAll(
        RegExp(r'android:allowBackup="[^"]*"'),
        'android:allowBackup="false"',
      );
    } else {
      manifest = _once(
        manifest,
        '<application',
        '<application\n        android:allowBackup="false"',
        androidMain,
      );
    }
    stage(androidMain, manifest);

    const androidDebug = 'android/app/src/debug/AndroidManifest.xml';
    if (!await file(androidDebug).exists())
      throw StateError(
        'Missing Android debug manifest. Generate it with flutter create first.',
      );
    var debug = await read(androidDebug);
    if (!debug.contains(
      'android:networkSecurityConfig="@xml/laravel_dev_network_security"',
    )) {
      if (debug.contains('<application') ||
          debug.contains('android:networkSecurityConfig')) {
        throw StateError(
          'Review the existing Android debug network configuration before adding the catalog permissions.',
        );
      }
      debug = _beforeClosing(
        debug,
        '</manifest>',
        '    <application android:networkSecurityConfig="@xml/laravel_dev_network_security" />\n',
        androidDebug,
      );
    }
    stage(androidDebug, debug);
    stage(
      'android/app/src/debug/res/xml/laravel_dev_network_security.xml',
      '''<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <base-config cleartextTrafficPermitted="false" />
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">localhost</domain>
        <domain includeSubdomains="false">127.0.0.1</domain>
        <domain includeSubdomains="false">10.0.2.2</domain>
    </domain-config>
</network-security-config>
''',
    );
  }

  const iosProject = 'ios/Runner.xcodeproj/project.pbxproj';
  if (await file(iosProject).exists()) {
    var project = await read(iosProject);
    const anchor = 'INFOPLIST_FILE = Runner/Info.plist;';
    const entitlement = 'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;';
    final existing = entitlement.allMatches(project).length;
    if (existing == 0) {
      if (anchor.allMatches(project).length != 3 ||
          project.contains('CODE_SIGN_ENTITLEMENTS')) {
        throw StateError(
          'Review iOS Runner signing settings: expected three SDK-generated build configurations.',
        );
      }
      project = project.replaceAll(anchor, '$anchor\n\t\t\t\t$entitlement');
    } else if (existing != 3) {
      throw StateError(
        'Expected Runner entitlements in all three iOS build configurations.',
      );
    }
    stage(iosProject, project);
    const iosEntitlements = 'ios/Runner/Runner.entitlements';
    final entitlements = await file(iosEntitlements).exists()
        ? await read(iosEntitlements)
        : _emptyPlist;
    stage(
      iosEntitlements,
      _plistValue(
        entitlements,
        'keychain-access-groups',
        '<array/>',
        iosEntitlements,
      ),
    );
  }

  for (final relative in [
    'macos/Runner/DebugProfile.entitlements',
    'macos/Runner/Release.entitlements',
  ]) {
    if (!await file(relative).exists()) continue;
    var entitlements = await read(relative);
    entitlements = _plistValue(
      entitlements,
      'com.apple.security.network.client',
      '<true/>',
      relative,
    );
    entitlements = _plistValue(
      entitlements,
      'keychain-access-groups',
      '<array/>',
      relative,
    );
    stage(relative, entitlements);
  }

  for (final entry in changes.entries) {
    final target = file(entry.key);
    await target.parent.create(recursive: true);
    await target.writeAsString(entry.value);
  }
}

String _once(String source, String anchor, String replacement, String path) {
  if (anchor.allMatches(source).length != 1)
    throw StateError('Unrecognized Flutter platform template: $path');
  return source.replaceFirst(anchor, replacement);
}

String _beforeClosing(String source, String close, String value, String path) =>
    _once(source, close, '$value$close', path);

String _plistValue(String source, String key, String value, String path) {
  if (source.contains('<key>$key</key>')) return source;
  return _beforeClosing(
    source,
    '</dict>',
    '\t<key>$key</key>\n\t$value\n',
    path,
  );
}

const _emptyPlist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
</dict>
</plist>
''';

Future<void> main() async {
  final root = Directory.current;
  if (!await File('${root.path}/pubspec.yaml').exists() ||
      !await Directory('${root.path}/lib').exists()) {
    stderr.writeln('Run from the generated Flutter application directory.');
    exitCode = 64;
    return;
  }
  await configureFlutterPlatforms(root);
  stdout.writeln('Applied native catalog permissions to generated platforms.');
}
