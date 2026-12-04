final class Container {
  final Map<Type, Object Function(Container)> _factories = {};
  final Map<Type, Object> _instances = {};
  final Set<Type> _resolving = {};

  void bind<T extends Object>(T Function(Container) factory) {
    _register<T>(factory);
  }

  void singleton<T extends Object>(T Function(Container) factory) {
    _register<T>((container) => _instances.putIfAbsent(T, () => factory(container)) as T);
  }

  void _register<T extends Object>(T Function(Container) factory) {
    if (_factories.containsKey(T)) {
      throw StateError('Duplicate binding: $T');
    }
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
