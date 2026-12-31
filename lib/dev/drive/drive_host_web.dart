import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

final class DriveHost {
  DriveHost._(this._root, this._instance, this.run);

  static const desktop = false;
  static const staysUp = false;
  final live = false;
  final out = '/out';
  final here = '/here';

  static DriveHost? open() {
    final page = Uri.base;
    final token = page.queryParameters['drive'];
    if (token == null) return null;
    return DriveHost._(
      Uri(
        scheme: page.scheme,
        host: page.host,
        port: page.port,
        path: '/drive/$token/',
      ),
      page.queryParameters['drive-as'] ?? 'main',
      page.queryParameters['drive-run'] ??
          DateTime.now().microsecondsSinceEpoch.toRadixString(36),
    );
  }

  final Uri _root;
  final String _instance;
  final String run;
  String script = 'the runner\'s script';
  final _emails = <bool, String>{};
  var _load = 1;

  Uri _at(String path) => _root.resolve(path);

  Future<http.Response> _answered(Future<http.Response> request) async {
    final response = await request;
    if (response.statusCode >= 300) {
      throw StateError(
        '${response.request?.method} ${response.request?.url.path} answered '
        '${response.statusCode} ${response.body}',
      );
    }
    return response;
  }

  Future<String> readScript() async {
    final answer = jsonDecode(
      (await _answered(http.get(_at('$_instance/script')))).body,
    ) as Map<String, dynamic>;
    script = answer['name'] as String;
    _load = answer['load'] as int;
    if (answer['email'] case final String email) _emails[false] = email;
    if (answer['email2'] case final String email) _emails[true] = email;
    return answer['steps'] as String;
  }

  Future<void> writeLog(String text) async {
    await _answered(http.put(_at('$_instance/log/$_load'), body: text));
  }

  void writeLogNow(String text) => unawaited(writeLog(text));

  void saveLogWhenAsked(Future<void> Function() save) {
    globalContext['icarusDriveSaveLog'] = (() => save().toJS).toJS;
  }

  Future<void> signal(String name) async {
    await _answered(
      http.put(_at('signal/${Uri.encodeComponent(name)}'), body: run),
    );
  }

  Future<bool> signalled(String name) async {
    final response = await http.get(_at('signal/${Uri.encodeComponent(name)}'));
    return response.statusCode == 200 && response.body == run;
  }

  String _file(String path, {required bool writing}) {
    for (final (folder, name) in [
      (out, 'out'),
      if (!writing) (here, '$_instance/here'),
    ]) {
      if (path.startsWith('$folder/')) {
        return '$name/${path.substring(folder.length + 1).split('/').map(Uri.encodeComponent).join('/')}';
      }
    }
    throw StateError(
      writing
          ? '$path is not under {out}, the only folder a web run writes'
          : '$path is not under {out} or {here}, the folders a web run reads',
    );
  }

  Future<bool> exists(String path) async =>
      (await http.get(_at(_file(path, writing: false)))).statusCode == 200;

  Future<Uint8List> readBytes(String path) async =>
      (await _answered(http.get(_at(_file(path, writing: false))))).bodyBytes;

  Future<String> readText(String path) async =>
      utf8.decode(await readBytes(path));

  Future<void> writeBytes(String path, List<int> bytes) async {
    await _answered(http.put(_at(_file(path, writing: true)), body: bytes));
  }

  Future<void> writeText(String path, String text) =>
      writeBytes(path, utf8.encode(text));

  String email({required bool second}) =>
      _emails[second] ??
      (throw StateError(
        'the runner gave no ${second ? 'second ' : ''}account; '
        'run it with --${second ? 'second-' : ''}account',
      ));

  Future<String> password({required bool second}) async {
    final answer = await _answered(
      http.post(_at('$_instance/password/${second ? 'second' : 'first'}')),
    );
    return answer.body;
  }

  void quit(int code) {}
}
