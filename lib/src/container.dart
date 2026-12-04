final class Container {
  final Map<Type, Object Function(Container)> _factories = {};
  final Map<Type, Object> _instances = {};
  final Set<Type> _resolving = {};
  bool _sealed = false;

  bool has<T extends Object>() => _factories.containsKey(T);

  void bind<T extends Object>(T Function(Container) factory) {
    _register<T>(factory);
  }

  void singleton<T extends Object>(T Function(Container) factory) {
    _register<T>(
      (container) => _instances.putIfAbsent(T, () => factory(container)) as T,
    );
  }

  void instance<T extends Object>(T value) {
    _register<T>((_) => value);
  }

  /// Freeze registrations after application configuration.
  void seal() => _sealed = true;

  void _register<T extends Object>(T Function(Container) factory) {
    if (_sealed) throw StateError('Container registrations are sealed.');
    if (_factories.containsKey(T)) throw StateError('Duplicate binding: $T');
    _factories[T] = factory;
  }

  T make<T extends Object>() {
    final factory = _factories[T];
    if (factory == null) throw StateError('Missing binding: $T');
    if (!_resolving.add(T)) throw StateError('Circular dependency: $T');
    try {
      return factory(this) as T;
    } finally {
      _resolving.remove(T);
    }
  }
}
