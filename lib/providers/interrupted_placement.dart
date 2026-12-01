abstract final class InterruptedPlacement {
  static var _armed = false;

  static void interruptNext() => _armed = true;

  static bool taken() {
    final taken = _armed;
    _armed = false;
    return taken;
  }

  static bool disarm() => taken();
}
