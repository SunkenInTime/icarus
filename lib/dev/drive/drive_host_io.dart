import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

final class DriveHost {
  DriveHost._(this.script, this._env)
      : run = _env['ICARUS_DRIVE_RUN'] ??
            DateTime.now().microsecondsSinceEpoch.toRadixString(36),
        out = _env['ICARUS_DRIVE_OUT'] ?? File(script).parent.path,
        here = File(script).parent.path,
        _logPath = _env['ICARUS_DRIVE_LOG'],
        _signals = _env['ICARUS_DRIVE_SIGNALS'];

  static const desktop = true;

  /// Whether tool/drive/local.mjs started this app, to keep it up between
  /// runs.
  static bool get staysUp => _next != null;

  static String? get _next => Platform.environment['ICARUS_DRIVE_NEXT'];

  static DriveHost? open() {
    final next = _next;
    if (next != null && !File(next).existsSync()) return null;
    final env = <String, String>{
      ...Platform.environment,
      // A process that stays up between runs reads each run's settings here,
      // because its environment can't change.
      if (next != null)
        ...(jsonDecode(File(next).readAsStringSync()) as Map)
            .cast<String, String>(),
    };
    final script =
        env['ICARUS_DRIVE_LIVE'] == null ? env['ICARUS_DRIVE_SCRIPT'] : _live;
    return script == null ? null : DriveHost._(script, env);
  }

  static const _live = 'live';

  final Map<String, String> _env;
  final String script;

  /// Takes steps as they are asked for, instead of playing a script.
  bool get live => script == _live;
  final String run;
  final String out;
  final String here;
  final String? _logPath;
  final String? _signals;

  Future<String> readScript() => File(script).readAsString();

  Future<void> writeLog(String text) async {
    if (_logPath case final path?) await File(path).writeAsString(text);
  }

  void writeLogNow(String text) {
    if (_logPath case final path?) File(path).writeAsStringSync(text);
  }

  void saveLogWhenAsked(Future<void> Function() save) {}

  File _signal(String name) {
    final dir = _signals;
    if (dir == null) throw StateError('ICARUS_DRIVE_SIGNALS is not set');
    return File('$dir${Platform.pathSeparator}$name');
  }

  Future<void> signal(String name) => _signal(name).writeAsString(run);

  Future<bool> signalled(String name) async {
    final file = _signal(name);
    return file.existsSync() && file.readAsStringSync() == run;
  }

  Future<bool> exists(String path) async => File(path).existsSync();

  Future<Uint8List> readBytes(String path) => File(path).readAsBytes();

  Future<String> readText(String path) => File(path).readAsString();

  Future<void> writeBytes(String path, List<int> bytes) =>
      File(path).writeAsBytes(bytes);

  Future<void> writeText(String path, String text) =>
      File(path).writeAsString(text);

  String email({required bool second}) =>
      second ? _env['ICARUS_DRIVE_EMAIL_2']! : _env['ICARUS_DRIVE_EMAIL']!;

  Future<String> password({required bool second}) async => second
      ? _env['ICARUS_DRIVE_PASSWORD_2']!
      : _env['ICARUS_DRIVE_PASSWORD']!;

  void quit(int code) {
    // Finishing a script leaves the app up for the next one; killNow doesn't.
    if (code != 0 || _env['ICARUS_DRIVE_NEXT'] == null) exit(code);
  }
}
