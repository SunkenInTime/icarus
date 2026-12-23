import 'dart:js_interop';

@JS('document')
external _Document get _document;

extension type _Document._(JSObject _) implements JSObject {
  external bool? get fullscreenEnabled;
  external JSObject? get fullscreenElement;
  external void addEventListener(String type, JSFunction callback);
  external void removeEventListener(String type, JSFunction callback);
  external JSPromise<JSAny?> exitFullscreen();
}

@JS('document.documentElement.requestFullscreen')
external JSPromise<JSAny?> _enter(_FullscreenOptions options);

extension type _FullscreenOptions._(JSObject _) implements JSObject {
  external factory _FullscreenOptions({String navigationUI});
}

bool get fullscreenAvailable => _document.fullscreenEnabled == true;
bool get isFullscreen => _document.fullscreenElement != null;

void Function() watchFullscreen(void Function() changed) {
  final listener = changed.toJS;
  _document.addEventListener('fullscreenchange', listener);
  return () => _document.removeEventListener('fullscreenchange', listener);
}

Future<void> toggleFullscreen() async {
  if (isFullscreen) {
    await _document.exitFullscreen().toDart;
  } else {
    await _enter(_FullscreenOptions(navigationUI: 'hide')).toDart;
  }
}
