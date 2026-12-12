import 'dart:js_interop';

@JS('window')
external _Window get _window;

extension type _Window._(JSObject _) implements JSObject {
  external void addEventListener(String type, JSFunction listener);
}

extension type _BeforeUnloadEvent._(JSObject _) implements JSObject {
  external void preventDefault();
  external set returnValue(String value);
}

void warnBeforeLeavingWhile(bool Function() losesWork) {
  void onBeforeUnload(_BeforeUnloadEvent event) {
    if (!losesWork()) return;
    event.preventDefault();
    event.returnValue = 'unsaved';
  }

  _window.addEventListener('beforeunload', onBeforeUnload.toJS);
}
