import 'dart:js_interop';

@JS('DOMException')
extension type _DomException._(JSObject _) implements JSObject {
  external String get name;
}

/// Whether [error] is the browser refusing storage, not a fault in Icarus.
/// Chrome names a blocked site UnknownError; Firefox and Safari use
/// SecurityError.
bool browserRefusedStorage(Object error) => switch (error) {
      final JSAny thrown when thrown.isA<_DomException>() => const {
          'UnknownError',
          'SecurityError',
          'QuotaExceededError',
        }.contains((thrown as _DomException).name),
      _ => false,
    };
