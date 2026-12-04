import 'dart:async';

import '../application.dart';
import '../config.dart';
import '../container.dart';
import '../provider.dart';
import 'connection.dart';
import 'query.dart';

/// One manager per application/isolate. Factories are lazy.
final class DatabaseManager {
  DatabaseManager(
    Map<String, DatabaseConnection Function()> connections, {
    this.defaultConnection = 'default',
  }) : _factories = Map.unmodifiable(connections) {
    if (!_factories.containsKey(defaultConnection)) {
      throw ArgumentError('Default database connection is not configured.');
    }
  }

  final String defaultConnection;
  final Map<String, DatabaseConnection Function()> _factories;
  final Map<String, DatabaseConnection> _connections = {};
  Future<void>? _closeFuture;
  bool _closed = false;

  DatabaseConnection connection([String? name]) {
    if (_closed) throw StateError('Database manager is closed.');
    final key = name ?? defaultConnection;
    final factory = _factories[key];
    if (factory == null) throw ArgumentError('Unknown database connection.');
    return _connections.putIfAbsent(key, factory);
  }

  QueryBuilder table(String name, {String? connectionName}) =>
      QueryBuilder(connection(connectionName), name);

  Future<void> close() {
    _closed = true;
    return _closeFuture ??= _closeConnections();
  }

  Future<void> _closeConnections() async {
    final errors = <(Object, StackTrace)>[];
    final unique = Set<DatabaseConnection>.identity()
      ..addAll(_connections.values);
    for (final connection in unique) {
      try {
        await connection.close();
      } catch (error, stack) {
        errors.add((error, stack));
      }
    }
    _connections.clear();
    if (errors.isNotEmpty) {
      Error.throwWithStackTrace(errors.first.$1, errors.first.$2);
    }
  }
}

final class DatabaseServiceProvider extends ServiceProvider {
  const DatabaseServiceProvider(this.manager);
  final DatabaseManager manager;

  @override
  void register(Container container, AppConfig config) {
    container.instance<DatabaseManager>(manager);
  }

  @override
  Future<void> shutdown(Application app) => manager.close();
}
