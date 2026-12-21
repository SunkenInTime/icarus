import 'dart:io';
import 'dart:typed_data';

import 'package:icarus/config/local_ops.dart';

final class DriveHost {
  DriveHost._(this.script, this._env)
      : run = _env['ICARUS_DRIVE_RUN'] ??
            DateTime.now().microsecondsSinceEpoch.toRadixString(36),
        out = _env['ICARUS_DRIVE_OUT'] ?? File(script).parent.path,
        here = File(script).parent.path,
        _logPath = _env['ICARUS_DRIVE_LOG'],
        _signals = _env['ICARUS_DRIVE_SIGNALS'];

  static const desktop = true;

  static DriveHost? open() {
    final env = Platform.environment;
    if (env['ICARUS_LOCAL_OPS'] == '0') LocalOps.asked = false;
    final script = env['ICARUS_DRIVE_SCRIPT'];
    return script == null ? null : DriveHost._(script, env);
  }

  final Map<String, String> _env;
  final String script;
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

  void quit(int code) => exit(code);
}
