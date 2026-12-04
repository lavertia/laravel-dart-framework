import 'dart:io';

import 'package:laravel_dart_framework/laravel.dart';

Future<void> main(List<String> arguments) async {
  final app = Application.configure(routes: (router) {
    router.get('/up', (_) => Response.json({'status': 'ok'}));
    router.get('/json', (_) => Response.json({'message': 'Hello, world!'}));
  });
  exitCode = await Console(app).run(arguments);
}
