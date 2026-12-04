import 'dart:io';

import 'package:laravel_dart_cli/laravel_cli.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await LaravelCli().run(arguments);
}
