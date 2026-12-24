import 'dart:js_interop';

const _blockedInChrome = 'UnknownError';
const _blockedInFirefox = 'SecurityError';
const _outOfRoom = 'QuotaExceededError';

@JS('DOMException')
extension type _DomException._(JSObject _) implements JSObject {
  external String get name;
}

bool browserRefusedStorage(Object error) => switch (error) {
      final JSAny thrown when thrown.isA<_DomException>() => const {
          _blockedInChrome,
          _blockedInFirefox,
          _outOfRoom,
        }.contains((thrown as _DomException).name),
      _ => false,
    };
