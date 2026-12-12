bool get isWindowsRuntime => false;

Future<void> ensureIcarusSingleInstance(
  List<String> args, {
  required String instanceId,
  required void Function(List<String> args) openedAgain,
}) async {}

Future<void> initializeIcarusDesktopWindow(String title) async {}
