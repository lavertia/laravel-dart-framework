import 'dart:async';
import 'dart:io';

import 'application.dart';

const frameworkVersion = '0.14.0-dev.1';

typedef ConsoleWriter = void Function(String message);
typedef CommandHandler = FutureOr<int> Function(CommandContext context);

final class CommandContext {
  CommandContext(this.app, List<String> arguments, this.write, this.error)
    : arguments = List.unmodifiable(arguments);

  final Application app;
  final List<String> arguments;
  final ConsoleWriter write;
  final ConsoleWriter error;
}

final class ConsoleCommand {
  const ConsoleCommand(this.name, this.description, this.handle);
  final String name;
  final String description;
  final CommandHandler handle;
}

final class Console {
  Console(
    this.app, {
    List<ConsoleCommand> commands = const [],
    ConsoleWriter? write,
    ConsoleWriter? error,
  }) : _write = write ?? stdout.writeln,
       _error = error ?? stderr.writeln {
    for (final command in commands) {
      if (!RegExp(r'^[a-z][a-z0-9:_-]*$').hasMatch(command.name) ||
          _builtins.containsKey(command.name) ||
          _commands.containsKey(command.name)) {
        throw ArgumentError('Invalid or duplicate command: ' + command.name);
      }
      _commands[command.name] = command;
    }
  }

  final Application app;
  final ConsoleWriter _write;
  final ConsoleWriter _error;
  final Map<String, ConsoleCommand> _commands = {};
  static const _builtins = {
    'help': 'List available commands.',
    'about': 'Show framework and application information.',
    'route:list': 'List registered HTTP routes.',
    'serve': 'Start the HTTP server.',
  };

  Future<int> run(List<String> arguments) async {
    final name = arguments.isEmpty ? 'serve' : arguments.first;
    final rest = arguments.isEmpty ? <String>[] : arguments.sublist(1);
    if (name == '--help' || name == '-h' || name == 'help') {
      if (rest.isNotEmpty) return _usageError('help takes no arguments.');
      _write('Available commands:');
      for (final entry in _builtins.entries) {
        _write('  ' + entry.key + '  ' + entry.value);
      }
      for (final command in _commands.values) {
        _write('  ' + command.name + '  ' + command.description);
      }
      return 0;
    }
    if (_builtins.containsKey(name) && rest.isNotEmpty) {
      return _usageError(name + ' takes no arguments.');
    }
    try {
      switch (name) {
        case 'about':
          _write('Laravel Dart Framework ' + frameworkVersion);
          _write('Dart ' + Platform.version.split(' ').first);
          _write('Application: ' + app.config.name);
          _write('Environment: ' + app.config.environment);
          return 0;
        case 'route:list':
          for (final route in app.routes) {
            _write(route.method.padRight(8) + route.path);
          }
          return 0;
        case 'serve':
          return await _serve();
        default:
          final command = _commands[name];
          if (command == null) return _usageError('Unknown command: ' + name);
          try {
            await app.boot();
            return await command.handle(
              CommandContext(app, rest, _write, _error),
            );
          } finally {
            await app.shutdown();
          }
      }
    } catch (_) {
      _error('Command failed: ' + name);
      return 1;
    }
  }

  int _usageError(String message) {
    _error(message);
    _error('Run help to list available commands.');
    return 2;
  }

  Future<int> _serve() async {
    final subscriptions = <StreamSubscription<ProcessSignal>>[];
    final stopping = Completer<void>();
    void stop(ProcessSignal _) {
      if (!stopping.isCompleted) stopping.complete();
    }

    try {
      final server = await app.serve();
      _write(
        'Listening on ' + server.address.address + ':' + server.port.toString(),
      );
      subscriptions.add(ProcessSignal.sigint.watch().listen(stop));
      if (!Platform.isWindows) {
        subscriptions.add(ProcessSignal.sigterm.watch().listen(stop));
      }
      await stopping.future;
      return 0;
    } finally {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      await app.shutdown();
    }
  }
}
