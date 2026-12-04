import 'dart:io';

import 'console.dart';
import 'database/query.dart';

/// Explicit CLI generators. Names are identifiers, never arbitrary paths.
/// Files are created exclusively and are never silently overwritten.
final class GeneratorCommands {
  GeneratorCommands({Directory? root}) : root = root ?? Directory.current;
  final Directory root;

  List<ConsoleCommand> get commands => [
    ConsoleCommand(
      'make:model',
      'Generate a typed model: ClassName table_name',
      (ctx) async {
        if (ctx.arguments.length != 2)
          return _usage(ctx, 'make:model ClassName table_name');
        final name = ctx.arguments[0];
        final table = ctx.arguments[1];
        if (!_validClass(name))
          return _usage(ctx, 'Expected a PascalCase model name.');
        try {
          quoteIdentifier(table);
        } on ArgumentError {
          return _usage(ctx, 'Invalid table name.');
        }
        final file = await _write(
          'lib/app/models',
          _snake(name) + '.dart',
          "import 'package:laravel_dart_framework/database.dart';\n\n"
                  'final class ' +
              name +
              ' {\n'
                  '  const ' +
              name +
              '({required this.id});\n'
                  '  final int id;\n\n'
                  '  static final model = Model<' +
              name +
              '>(\n'
                  "    table: '" +
              table +
              "',\n"
                  '    decode: ' +
              name +
              '.fromRow,\n'
                  '    fillable: const [],\n'
                  '  );\n\n'
                  '  factory ' +
              name +
              ".fromRow(Row row) => " +
              name +
              "(id: Casts.integer(row['id']));\n"
                  '}\n',
        );
        ctx.write('Created: ' + file.path);
        return 0;
      },
    ),
    for (final kind in [
      'controller',
      'middleware',
      'job',
      'listener',
      'provider',
    ])
      ConsoleCommand('make:' + kind, 'Generate a ' + kind + ': ClassName', (
        ctx,
      ) async {
        if (ctx.arguments.length != 1 || !_validClass(ctx.arguments.single)) {
          return _usage(ctx, 'make:' + kind + ' ClassName');
        }
        final name = ctx.arguments.single;
        final body = switch (kind) {
          'controller' =>
            "import 'package:laravel_dart_framework/laravel.dart';\n\n"
                    'final class ' +
                name +
                ' {\n  Response index(Request request) => Response.json({});\n}\n',
          'middleware' =>
            "import 'package:laravel_dart_framework/laravel.dart';\n\n"
                    'final class ' +
                name +
                ' {\n  Middleware get handle => (request, next) => next(request);\n}\n',
          'job' =>
            "import 'package:laravel_dart_framework/queue.dart';\n\n"
                    'final class ' +
                name +
                " {\n  Future<void> handle(JobContext context) async => throw UnimplementedError();\n}\n",
          'listener' => 'final class ' + name + ' {\n  Future<void> handle(Map<String, Object?> data) async => throw UnimplementedError();\n}\n',
          _ =>
            "import 'package:laravel_dart_framework/laravel.dart';\n\n"
                    'final class ' +
                name +
                ' extends ServiceProvider {\n  const ' +
                name +
                '();\n}\n',
        };
        final dir = kind == 'controller' || kind == 'middleware'
            ? 'lib/app/http/' + kind + 's'
            : 'lib/app/' + kind + 's';
        final file = await _write(dir, _snake(name) + '.dart', body);
        ctx.write('Created: ' + file.path);
        return 0;
      }),
    ConsoleCommand('make:migration', 'Generate a migration stub: ClassName', (
      ctx,
    ) async {
      if (ctx.arguments.length != 1 || !_validClass(ctx.arguments.single)) {
        return _usage(ctx, 'make:migration ClassName');
      }
      final name = ctx.arguments.single;
      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(RegExp(r'[^0-9]'), '')
          .substring(0, 17);
      final migration = stamp + '_' + _snake(name);
      final file = await _write(
        'lib/database/migrations',
        migration + '.dart',
        "import 'package:laravel_dart_framework/database.dart';\n\n"
                'final class ' +
            name +
            ' extends Migration {\n'
                '  const ' +
            name +
            '();\n\n'
                '  @override\n'
                "  String get name => '" +
            migration +
            "';\n\n"
                '  @override\n'
                "  Future<void> up(DatabaseSession tx) async => throw UnimplementedError('Define up before registering.');\n\n"
                '  @override\n'
                "  Future<void> down(DatabaseSession tx) async => throw UnimplementedError('Define down before registering.');\n"
                '}\n',
      );
      ctx.write('Created: ' + file.path);
      ctx.write('Implement up/down and register the migration explicitly.');
      return 0;
    }),
  ];

  static bool _validClass(String name) =>
      RegExp(r'^[A-Z][a-zA-Z0-9]{0,47}$').hasMatch(name);

  static String _snake(String name) => name
      .replaceAllMapped(RegExp(r'(?<!^)[A-Z]'), (m) => '_' + m[0]!)
      .toLowerCase();

  static int _usage(CommandContext ctx, String text) {
    ctx.error(text);
    return 2;
  }

  Future<File> _write(String subdir, String filename, String content) async {
    final base = await root.resolveSymbolicLinks();
    // Do not traverse symlink directories inside the project.
    var path = base;
    for (final part in subdir.split('/')) {
      path += Platform.pathSeparator + part;
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        await Directory(path).create();
      } else if (type != FileSystemEntityType.directory) {
        throw FileSystemException(
          'Generator directory is not a normal directory.',
        );
      }
    }
    final file = File(path + Platform.pathSeparator + filename);
    await file.create(exclusive: true);
    await file.writeAsString(content, flush: true);
    return file;
  }
}
