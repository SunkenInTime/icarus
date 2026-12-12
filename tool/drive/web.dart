import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:icarus/dev/drive/drive_desktop_steps.dart';
import 'package:path/path.dart' as p;

import 'linux.dart'
    show
        UsageError,
        isCleanSummary,
        lastSummary,
        parseOptions,
        productionDeployment,
        readPasswords,
        signsIn,
        signsInAsSecond;

const usage = '''
Builds Icarus for the web with the verification driver and runs driver
scripts against it in headless Chrome on this machine. The build talks to a
Convex preview only, and is only ever served from the runner's own server on
127.0.0.1. tool/drive/README.md says more.

  dart tool/drive/web.dart build --convex URL --client-id ID [--out DIR]
  dart tool/drive/web.dart run --script FILE [--account EMAIL]
      [--companion FILE] [--companion-account EMAIL] [--second-account EMAIL]
      [--build DIR] [--out DIR] [--accounts-file FILE] [--accounts-host HOST]
      [--timeout-seconds N] [--chrome FILE]
      [--cut-network both|in] [--second-tab FILE] [--after-reload FILE]
      [--second-tab-after-reload FILE] [--cpu-quota N%]

build   Builds this checkout for the web into --out (default
        build/drive-web), talking to the preview at --convex with client
        id --client-id. The dev deployment and production are refused.
run     Serves the build in --build (default build/drive-web) on 127.0.0.1
        and opens --script in a headless Chrome of its own, and --companion
        in a second one when given. Each Chrome gets a fresh profile under
        --out (default drive-<run> beside --build), which must be new, and
        the profile is deleted at the end. Scripts that sign in need
        --account; the companion uses --companion-account, or --account
        when that is missing.
        Passwords are read as tool/drive/linux.dart reads them. Each is
        handed to its page once, over 127.0.0.1, on a path holding this
        run's token, and forgotten by the server after that answer or when
        the run ends. The runner removes any password it finds in what the
        page writes before writing it.
        --cut-network starts the main Chrome in a systemd user scope of its
        own and, when the script signals ready, drops what that scope sends
        and receives (both) or only what it receives (in) with an nftables
        rule on its cgroup, leaving 127.0.0.1 open so the page still reaches
        the runner; it then signals cut. On restore it lifts the rule and
        signals restored. It needs passwordless sudo for nft, and removes
        its rule when the run ends.
        --cpu-quota starts every Chrome of the run in a systemd user scope
        that may use N percent of one core (1 to 100), as a browser starved
        by a slow or busy machine is; nothing else on the machine is
        slowed. The run fails if a scope does not take the cap.
        --second-tab opens FILE in a second tab of the main Chrome, in the
        same profile, when the main script signals open-second-tab. When
        a script signals close-first-tab the runner closes the main tab
        and signals first-tab-closed. The second tab starts signed in as
        --account through the shared profile; no password is served to it.
        A second tab that waited for the first to let go of the library
        loads itself again once it has it; its new page plays
        --second-tab-after-reload FILE and logs to second-tab-reloaded.log.
        --after-reload reloads the main tab when its script signals reload,
        waits for the new page's load event, and signals reloaded; the
        reloaded page plays FILE, and logs to main-reloaded.log. When the
        network is cut at that point, the runner lifts the cut once the new
        page has loaded, so the old page can never hear an answer and the
        reloaded app starts online, and signals restored.

run exits 0 when every page finished its script with SUMMARY ... CLEAN
before the timeout (default 900 s), 1 when anything else happened, and 2
when the script cannot run on the web or the command was wrong.
''';

const developmentDeployment = 'majestic-eel-413';

const _buildRecord = 'drive-web-build.json';

int? cpuQuotaPercent(String? given) {
  if (given == null) return null;
  final percent = switch (RegExp(r'^(\d{1,3})%$').firstMatch(given)) {
    final match? => int.parse(match.group(1)!),
    null => null,
  };
  if (percent == null || percent < 1 || percent > 100) {
    throw UsageError(
      '--cpu-quota is a share of one core from 1% to 100%, not "$given"',
    );
  }
  return percent;
}

String previewDeployment(String url) {
  final match =
      RegExp(r'^https://([a-z0-9-]+)\.convex\.cloud/?$').firstMatch(url);
  if (match == null) {
    throw UsageError(
      '--convex must be a https://<deployment>.convex.cloud URL, got "$url"',
    );
  }
  final deployment = match.group(1)!;
  if (deployment == productionDeployment) {
    throw UsageError(
      '$deployment is production; web driver runs use a preview only.',
    );
  }
  if (deployment == developmentDeployment) {
    throw UsageError(
      '$deployment is the dev deployment; web driver runs use a preview '
      'made from main.',
    );
  }
  return deployment;
}

List<String> webRefusalsFor(String scriptName, List<Object?> steps) => <String>{
      for (final step in steps)
        if (step is Map && step.isNotEmpty)
          if (desktopOnlySteps.contains(step.keys.first))
            '$scriptName uses ${step.keys.first}, which runs only on desktop.',
    }.toList();

Directory get _repo {
  final script = File(Platform.script.toFilePath());
  if (!script.path.endsWith('web.dart')) {
    throw UsageError('run it as: dart tool/drive/web.dart ...');
  }
  return script.parent.parent.parent;
}

String _absolute(String path) => File(path).absolute.path;

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first == '--help' || args.first == '-h') {
    stdout.write(usage);
    exit(args.isEmpty ? 2 : 0);
  }
  try {
    if (!Platform.isLinux) {
      throw UsageError('This runner is for Linux, like tool/drive/linux.dart.');
    }
    final rest = args.skip(1);
    switch (args.first) {
      case 'build':
        exit(await _build(parseOptions(rest, {'out', 'convex', 'client-id'})));
      case 'run':
        exit(await _run(parseOptions(rest, {
          'build',
          'script',
          'account',
          'companion',
          'companion-account',
          'second-account',
          'out',
          'accounts-file',
          'accounts-host',
          'timeout-seconds',
          'chrome',
          'cut-network',
          'cpu-quota',
          'second-tab',
          'after-reload',
          'second-tab-after-reload',
        })));
      default:
        throw UsageError('no command called "${args.first}"; see --help');
    }
  } on UsageError catch (error) {
    stderr.writeln(error.message);
    exit(2);
  }
}

Future<int> _build(Map<String, String> options) async {
  final url = options['convex'] ??
      (throw UsageError('build needs --convex <preview url>; see --help'));
  final clientId = options['client-id'] ??
      (throw UsageError('build needs --client-id; see --help'));
  previewDeployment(url);
  final repo = _repo;
  final out = Directory(
    _absolute(options['out'] ?? p.join(repo.path, 'build', 'drive-web')),
  );
  if (out.existsSync() &&
      out.listSync().isNotEmpty &&
      !File(p.join(out.path, _buildRecord)).existsSync()) {
    throw UsageError(
      '${out.path} holds something other than a web driver build; '
      'give --out a new folder.',
    );
  }
  final flutter = await Process.start(
    'fvm',
    [
      'flutter',
      'build',
      'web',
      '--release',
      '--no-wasm-dry-run',
      '--output',
      out.path,
      '--dart-define=ICARUS_DRIVE=true',
      '--dart-define=ICARUS_CLOUD_ENVIRONMENT=development',
      '--dart-define=ICARUS_CONVEX_DEPLOYMENT_URL=$url',
      '--dart-define=ICARUS_CONVEX_CLIENT_ID=$clientId',
    ],
    workingDirectory: repo.path,
    mode: ProcessStartMode.inheritStdio,
  );
  final built = await flutter.exitCode;
  if (built != 0) return built;
  final fonts = await Process.start(
    'fvm',
    ['dart', 'run', 'tool/prepare_web_fonts.dart', out.path],
    workingDirectory: repo.path,
    mode: ProcessStartMode.inheritStdio,
  );
  final prepared = await fonts.exitCode;
  if (prepared != 0) return prepared;
  File(p.join(out.path, _buildRecord)).writeAsStringSync(jsonEncode({
    'convex': url,
    'clientId': clientId,
  }));
  stdout.writeln('built ${out.path} for $url');
  return 0;
}

final class WebInstance {
  WebInstance(
    this.name,
    this.script, {
    this.email,
    this.second,
    this.afterReload,
    this.getsPasswords = true,
  });

  final String name;
  final String script;
  final String? email;
  final String? second;
  final String? afterReload;
  final bool getsPasswords;

  List<String> get scripts => [script, if (afterReload case final String a) a];
}

final class DriveWebServer {
  DriveWebServer._(
    this._server,
    this._build,
    this._out,
    this._token,
    this._instances,
    this._unanswered,
    this._secrets,
  ) {
    _server.listen(_answer);
  }

  static Future<DriveWebServer> start({
    required Directory build,
    required Directory out,
    required String token,
    required List<WebInstance> instances,
    required Map<String, String> passwords,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return DriveWebServer._(
      server,
      build,
      out,
      token,
      {for (final instance in instances) instance.name: instance},
      {
        for (final instance in instances)
          if (instance.getsPasswords) ...{
            if (passwords[instance.email] case final String password)
              '${instance.name}/first': password,
            if (passwords[instance.second] case final String password)
              '${instance.name}/second': password,
          },
      },
      passwords.values.toSet(),
    );
  }

  final HttpServer _server;
  final Directory _build;
  final Directory _out;
  final String _token;
  final Map<String, WebInstance> _instances;
  final Map<String, String> _unanswered;
  final Set<String> _secrets;
  final _finished = <String, Completer<void>>{};
  final _loads = <String, int>{};
  void Function(String signal)? onSignal;

  static String logFileOf(String instance, int load) =>
      load == 1 ? '$instance.log' : '$instance-reloaded.log';

  void signal(String name, String run) =>
      _write(_inside(_out, ['signals', name]), utf8.encode(run));

  void end(String instance) {
    final done = _finished.putIfAbsent(instance, Completer.new);
    if (!done.isCompleted) done.complete();
  }

  InternetAddress get address => _server.address;
  int get port => _server.port;

  Uri pageFor(String instance, {required String run}) =>
      Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: port,
        path: '/',
        queryParameters: {
          'drive': _token,
          'drive-as': instance,
          'drive-run': run,
        },
      );

  int loadsOf(String instance) => _loads[instance] ?? 0;

  Future<void> finished(String instance) =>
      _finished.putIfAbsent(instance, Completer.new).future;

  Uint8List redact(List<int> bytes) {
    var text = latin1.decode(bytes);
    for (final secret in _secrets) {
      for (final form in {
        secret,
        jsonEncode(secret).substring(1, jsonEncode(secret).length - 1),
        Uri.encodeComponent(secret),
      }) {
        text = text.replaceAll(latin1.decode(utf8.encode(form)), '[password]');
      }
    }
    return latin1.encode(text);
  }

  Stream<List<int>> redactLines(Stream<List<int>> chunks) => chunks
      .transform(latin1.decoder)
      .transform(const LineSplitter())
      .map((line) => redact(latin1.encode('$line\n')));

  Future<void> close() async {
    _unanswered.clear();
    _secrets.clear();
    await _server.close(force: true);
  }

  Future<void> _answer(HttpRequest request) async {
    try {
      await _route(request);
    } catch (error) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.write('$error');
      } catch (_) {}
    }
    try {
      await request.response.close();
    } catch (_) {}
  }

  Future<void> _route(HttpRequest request) async {
    final response = request.response;
    if (request.headers.host != '127.0.0.1' ||
        request.headers.port != _server.port) {
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    final segments = request.uri.pathSegments;
    if (segments.isNotEmpty && segments.first == 'drive') {
      if (segments.length < 3 || segments[1] != _token) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      return _drive(request, segments.skip(2).toList());
    }
    if (request.method != 'GET') {
      response.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    final file = _inside(
      _build,
      segments.isEmpty || request.uri.path.endsWith('/')
          ? [...segments.where((s) => s.isNotEmpty), 'index.html']
          : segments,
    );
    if (file == null || !file.existsSync()) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    response.headers
      ..contentType = _typeOf(file.path)
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    await response.addStream(file.openRead());
  }

  Future<void> _drive(HttpRequest request, List<String> path) async {
    final response = request.response;
    final method = request.method;
    Future<Uint8List> body() async => Uint8List.fromList(
          await request.fold<List<int>>([], (all, part) => all..addAll(part)),
        );
    switch (path) {
      case ['signal', final name] when method == 'PUT':
        _write(_inside(_out, ['signals', name]), await body());
        onSignal?.call(name);
      case ['signal', final name] when method == 'GET':
        await _send(response, _inside(_out, ['signals', name]));
      case ['out', ...final rest] when method == 'PUT':
        _write(_inside(_out, rest), await body());
      case ['out', ...final rest] when method == 'GET':
        await _send(response, _inside(_out, rest));
      case [final name, 'script'] when method == 'GET':
        final instance = _instances[name];
        if (instance == null) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        final load = _loads[name] = (_loads[name] ?? 0) + 1;
        if (load > instance.scripts.length) {
          response.statusCode = HttpStatus.gone;
          response.write('$name has no script for load $load');
          return;
        }
        final script = instance.scripts[load - 1];
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({
          'name': script,
          'load': load,
          'steps': File(script).readAsStringSync(),
          if (instance.email != null) 'email': instance.email,
          if (instance.second != null) 'email2': instance.second,
        }));
      case [final name, 'here', ...final rest] when method == 'GET':
        final instance = _instances[name];
        await _send(
          response,
          instance == null ? null : _inside(File(instance.script).parent, rest),
        );
      case [final name, 'log', final loadText] when method == 'PUT':
        final load = int.tryParse(loadText) ?? 0;
        if (!_instances.containsKey(name) ||
            load < 1 ||
            load > _instances[name]!.scripts.length) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        final text = await body();
        _write(File(p.join(_out.path, logFileOf(name, load))), text);
        final lines = const LineSplitter().convert(utf8.decode(text));
        if (lastSummary(lines) != null) end(name);
      case [final name, 'password', final which]
          when method == 'POST' && (which == 'first' || which == 'second'):
        final password = _unanswered.remove('$name/$which');
        if (password == null) {
          response.statusCode = HttpStatus.gone;
          response.write('no password waits for $name/$which');
          return;
        }
        response.headers
          ..contentType = ContentType.text
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
        response.write(password);
      default:
        response.statusCode = HttpStatus.notFound;
    }
  }

  void _write(File? file, List<int> bytes) {
    if (file == null) throw StateError('outside the run folder');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(redact(bytes));
  }

  Future<void> _send(HttpResponse response, File? file) async {
    if (file == null || !file.existsSync()) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    response.headers.contentType = _typeOf(file.path);
    await response.addStream(file.openRead());
  }
}

File? _inside(Directory root, List<String> segments) {
  if (segments.isEmpty ||
      segments.any((s) =>
          s.isEmpty ||
          s == '.' ||
          s == '..' ||
          s.contains('/') ||
          s.contains('\\'))) {
    return null;
  }
  final file = File(p.joinAll([root.absolute.path, ...segments]));
  return p.isWithin(root.absolute.path, file.absolute.path) ? file : null;
}

ContentType _typeOf(String path) => switch (path.split('.').last) {
      'html' => ContentType.html,
      'js' || 'mjs' => ContentType('text', 'javascript', charset: 'utf-8'),
      'json' => ContentType.json,
      'css' => ContentType('text', 'css', charset: 'utf-8'),
      'wasm' => ContentType('application', 'wasm'),
      'png' => ContentType('image', 'png'),
      'jpg' || 'jpeg' => ContentType('image', 'jpeg'),
      'webp' => ContentType('image', 'webp'),
      'svg' => ContentType('image', 'svg+xml'),
      'ico' => ContentType('image', 'x-icon'),
      'otf' => ContentType('font', 'otf'),
      'ttf' => ContentType('font', 'ttf'),
      'woff2' => ContentType('font', 'woff2'),
      _ => ContentType.binary,
    };

String _hex(int digits) =>
    List.generate(digits, (_) => Random.secure().nextInt(16))
        .map((digit) => digit.toRadixString(16))
        .join();

final class _Chrome {
  _Chrome(this.name, this.process, this.profile, this.tmp, this._logged);

  final String name;
  final Process process;
  final Directory profile;
  final Directory tmp;
  final Future<void> _logged;

  static Future<_Chrome> launch(
    String name,
    String chrome,
    Uri page,
    Directory out,
    DriveWebServer server, {
    String? scope,
    int? cpuQuota,
    bool devTools = false,
  }) async {
    final profile = Directory(p.join(out.path, 'chrome-$name'))..createSync();
    final tmp = Directory.systemTemp.createTempSync('icw');
    final command = [
      'setsid',
      chrome,
      '--headless=new',
      '--user-data-dir=${profile.path}',
      '--window-size=1600,900',
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-extensions',
      '--disable-background-timer-throttling',
      '--disable-renderer-backgrounding',
      '--disable-backgrounding-occluded-windows',
      '--enable-logging=stderr',
      '--v=0',
      if (devTools) '--remote-debugging-port=0',
      '$page',
    ];
    final process = await Process.start(
      scope == null ? command.first : 'systemd-run',
      scope == null
          ? command.skip(1).toList()
          : [
              '--user',
              '--scope',
              '--quiet',
              '--unit=$scope',
              if (cpuQuota != null) '--property=CPUQuota=$cpuQuota%',
              ...command,
            ],
      environment: {'TMPDIR': tmp.path},
    );
    final console = File(p.join(out.path, '$name-chrome.log')).openWrite();
    final logged = Future.wait([
      for (final stream in [process.stdout, process.stderr])
        server.redactLines(stream).forEach(console.add),
    ]).then((_) => console.close());
    return _Chrome(name, process, profile, tmp, logged);
  }

  Future<void> stop() async {
    Future<int> exit() => process.exitCode
        .timeout(const Duration(seconds: 5), onTimeout: () => -1);
    Process.killPid(-process.pid, ProcessSignal.sigterm);
    if (await exit() == -1) {
      Process.killPid(-process.pid, ProcessSignal.sigkill);
      await exit();
    }
    await _logged.timeout(const Duration(seconds: 5), onTimeout: () {});
    if (profile.existsSync()) profile.deleteSync(recursive: true);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  }
}

final class _DevTools {
  _DevTools._(this._socket) {
    _socket.listen((message) {
      final answer = jsonDecode(message as String) as Map<String, dynamic>;
      if (answer['id'] case final int id) {
        _waiting.remove(id)?.complete(answer);
      } else {
        _events.add(answer);
      }
    });
  }

  final _events = StreamController<Map<String, dynamic>>.broadcast();

  static Future<_DevTools> connect(Directory profile) async {
    final file = File(p.join(profile.path, 'DevToolsActivePort'));
    final until = DateTime.now().add(const Duration(seconds: 30));
    while (!file.existsSync() || file.readAsLinesSync().length < 2) {
      if (DateTime.now().isAfter(until)) {
        throw StateError('Chrome never wrote ${file.path}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final [port, path, ...] = file.readAsLinesSync();
    return _DevTools._(await WebSocket.connect('ws://127.0.0.1:$port$path'));
  }

  final WebSocket _socket;
  final _waiting = <int, Completer<Map<String, dynamic>>>{};
  var _next = 0;

  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, Object?> params = const {},
    String? session,
  ]) async {
    final id = ++_next;
    final answer = _waiting[id] = Completer();
    _socket.add(jsonEncode({
      'id': id,
      'method': method,
      'params': params,
      if (session != null) 'sessionId': session,
    }));
    final reply = await answer.future.timeout(const Duration(seconds: 30));
    if (reply['error'] case final Object error) {
      throw StateError('$method failed: $error');
    }
    return (reply['result'] as Map<String, dynamic>?) ?? const {};
  }

  Future<String> pageOf(String instance) async {
    final targets = (await call('Target.getTargets'))['targetInfos'] as List;
    for (final target in targets.cast<Map<String, dynamic>>()) {
      final url = Uri.tryParse(target['url'] as String);
      if (target['type'] == 'page' &&
          url?.queryParameters['drive-as'] == instance) {
        return target['targetId'] as String;
      }
    }
    throw StateError('no tab plays $instance');
  }

  Future<String> open(Uri page) async {
    final id = (await call('Target.createTarget', {'url': '$page'}))['targetId']
        as String;
    await call('Target.activateTarget', {'targetId': id});
    return id;
  }

  Future<void> closeTab(String target) =>
      call('Target.closeTarget', {'targetId': target});

  Future<String> _attach(String target) async => (await call(
        'Target.attachToTarget',
        {'targetId': target, 'flatten': true},
      ))['sessionId'] as String;

  Future<void> saveLog(String target) async {
    final answer = await call(
      'Runtime.evaluate',
      {'expression': 'globalThis.icarusDriveSaveLog()', 'awaitPromise': true},
      await _attach(target),
    );
    if (answer['exceptionDetails'] case final Map<String, dynamic> thrown) {
      throw StateError(
        '${(thrown['exception'] as Map?)?['description'] ?? thrown['text']}',
      );
    }
  }

  Future<void> reload(String target) async {
    final session = await _attach(target);
    await call('Page.enable', const {}, session);
    final loaded = _events.stream
        .where((event) =>
            event['sessionId'] == session &&
            event['method'] == 'Page.loadEventFired')
        .first
        .timeout(const Duration(seconds: 60));
    await call('Page.reload', const {}, session);
    await loaded;
  }

  Future<void> close() async {
    await _socket.close();
    await _events.close();
  }
}

final class _NetworkCut {
  _NetworkCut(this.scope, {required this.inboundOnly});

  final String scope;
  final bool inboundOnly;
  final table = 'icarus_web_cut_$pid';
  var _on = false;

  bool get on => _on;

  Future<void> _nft(List<String> args) async {
    final result = await Process.run('sudo', ['-n', 'nft', ...args]);
    if (result.exitCode != 0) {
      throw StateError('nft ${args.join(' ')} failed: ${result.stderr}');
    }
  }

  Future<void> apply() async {
    final shown = await Process.run('systemctl', [
      '--user',
      'show',
      '-p',
      'ControlGroup',
      '--value',
      '$scope.scope',
    ]);
    final group = '${shown.stdout}'.trim().replaceFirst(RegExp('^/'), '');
    if (group.isEmpty) throw StateError('$scope.scope has no cgroup');
    final level = '/'.allMatches(group).length + 1;
    _on = true;
    await _nft(['add', 'table', 'inet', table]);
    for (final (hook, device) in [
      ('input', 'iifname'),
      if (!inboundOnly) ('output', 'oifname'),
    ]) {
      await _nft([
        'add',
        'chain',
        'inet',
        table,
        hook,
        '{ type filter hook $hook priority -10; policy accept; }',
      ]);
      await _nft(['add', 'rule', 'inet', table, hook, device, 'lo', 'accept']);
      await _nft([
        'add',
        'rule',
        'inet',
        table,
        hook,
        'socket',
        'cgroupv2',
        'level',
        '$level',
        '"$group"',
        'drop',
      ]);
    }
  }

  String get removal => 'sudo nft delete table inet $table';

  Future<void> lift() async {
    if (!_on) return;
    try {
      await _nft(['delete', 'table', 'inet', table]);
    } finally {
      _on = await left();
    }
  }

  Future<bool> left() async {
    final result = await Process.run('sudo', ['-n', 'nft', 'list', 'tables']);
    if (result.exitCode != 0) {
      throw StateError('nft list tables failed: ${result.stderr}');
    }
    return RegExp('^table inet $table\$', multiLine: true)
        .hasMatch('${result.stdout}');
  }
}

Future<Duration?> _cpuQuotaOf(String scope) async {
  final until = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(until)) {
    final shown = await Process.run('systemctl', [
      '--user',
      'show',
      '-p',
      'CPUQuotaPerSecUSec',
      '--value',
      '$scope.scope',
    ]);
    final value = '${shown.stdout}'.trim();
    final parts = RegExp(r'^(\d+(?:\.\d+)?)(ms|s)$').firstMatch(value);
    if (parts != null) {
      final amount = double.parse(parts.group(1)!);
      return Duration(
        microseconds:
            (amount * (parts.group(2) == 's' ? 1000000 : 1000)).round(),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  return null;
}

List<Object?> _stepsOf(String script) {
  if (!File(script).existsSync()) throw UsageError('No script at $script');
  try {
    return jsonDecode(File(script).readAsStringSync()) as List<Object?>;
  } catch (error) {
    throw UsageError('$script is not a list of steps: $error');
  }
}

bool _failed(String line) =>
    RegExp(r' (FAIL|FLUTTER-ERROR|MISPLACED) ').hasMatch(line);

Future<int> _run(Map<String, String> options) async {
  final cpuQuota = cpuQuotaPercent(options['cpu-quota']);
  final cutDirection = switch (options['cut-network']) {
    null || 'both' || 'in' => options['cut-network'],
    final other =>
      throw UsageError('--cut-network is both or in, not "$other"'),
  };
  final scriptPath =
      options['script'] ?? (throw UsageError('run needs --script; see --help'));
  final timeout = int.tryParse(options['timeout-seconds'] ?? '900') ??
      (throw UsageError('--timeout-seconds takes a whole number'));
  final build = Directory(
      _absolute(options['build'] ?? p.join(_repo.path, 'build', 'drive-web')));
  final record = File(p.join(build.path, _buildRecord));
  if (!record.existsSync()) {
    throw UsageError(
      'No web driver build at ${build.path}; make one with: '
      'dart tool/drive/web.dart build --convex <preview url> --client-id <id>',
    );
  }
  final built = jsonDecode(record.readAsStringSync()) as Map<String, dynamic>;
  final deployment = previewDeployment(built['convex'] as String);
  final chrome = options['chrome'] ?? '/usr/bin/google-chrome';
  if (!File(chrome).existsSync()) throw UsageError('No Chrome at $chrome');
  final socket = p.join(
    Directory.systemTemp.path,
    'icwXXXXXX',
    'com.google.Chrome.XXXXXX',
    'SingletonSocket',
  );
  if (socket.length > 107) {
    throw UsageError(
      'Chrome puts a socket under TMPDIR, and ${Directory.systemTemp.path} '
      'is too long for one (${socket.length} of 107 bytes); give a shorter '
      'TMPDIR.',
    );
  }
  if (cutDirection != null) {
    final sudo = await Process.run('sudo', ['-n', 'nft', 'list', 'tables']);
    if (sudo.exitCode != 0) {
      throw UsageError('--cut-network needs passwordless sudo for nft');
    }
  }

  final secondTab = options['second-tab'];
  final instances = [
    WebInstance(
      'main',
      _absolute(scriptPath),
      email: options['account'],
      second: options['second-account'],
      afterReload: switch (options['after-reload']) {
        final String path => _absolute(path),
        null => null,
      },
    ),
    if (options['companion'] case final String companion)
      WebInstance(
        'companion',
        _absolute(companion),
        email: options['companion-account'] ?? options['account'],
      ),
    if (secondTab != null)
      WebInstance(
        'second-tab',
        _absolute(secondTab),
        email: options['account'],
        afterReload: switch (options['second-tab-after-reload']) {
          final String path => _absolute(path),
          null => null,
        },
        getsPasswords: false,
      ),
  ];
  final refusals = <String>[];
  final needsPassword = <String>{};
  for (final instance in instances) {
    for (final (index, script) in instance.scripts.indexed) {
      final steps = _stepsOf(script);
      final name = p.basename(script);
      refusals.addAll(webRefusalsFor(name, steps));
      if (!instance.getsPasswords || index > 0) continue;
      if (signsIn(steps)) {
        needsPassword.add(instance.email ??
            (throw UsageError(
              '$name signs in; give the account with --account '
              '(or --companion-account for the companion).',
            )));
      }
      if (signsInAsSecond(steps)) {
        needsPassword.add(instance.second ??
            (throw UsageError(
              '$name signs in to a second account; give it with '
              '--second-account.',
            )));
      }
    }
  }
  if (refusals.isNotEmpty) {
    stderr.writeln('Cannot run this on the web:');
    for (final refusal in refusals) {
      stderr.writeln('  $refusal');
    }
    return 2;
  }

  final passwords = {...await readPasswords(needsPassword, options)};
  final run = _hex(8);
  final out = Directory(
    _absolute(options['out'] ?? p.join(build.parent.path, 'drive-web-$run')),
  );
  out.createSync(recursive: true);
  try {
    File(p.join(out.path, 'run-id')).createSync(exclusive: true);
  } on FileSystemException {
    throw UsageError('${out.path} is not empty; give each run a new --out');
  }
  File(p.join(out.path, 'run-id')).writeAsStringSync(run);
  if (out.listSync().length != 1) {
    throw UsageError('${out.path} is not empty; give each run a new --out');
  }
  Directory(p.join(out.path, 'signals')).createSync();
  final harness = File(p.join(out.path, 'harness.log')).openWrite();
  void say(String line) {
    final stamped = '${DateTime.now().toIso8601String().substring(11, 23)} '
        '$line';
    stdout.writeln(stamped);
    harness.writeln(stamped);
  }

  DriveWebServer? serving;
  final cut = cutDirection == null
      ? null
      : _NetworkCut('icarus-web-cut-$run', inboundOnly: cutDirection == 'in');
  final browsers = <_Chrome>[];
  _DevTools? devTools;
  final problems = <String>[];
  final closed = <String>{};
  final reloaded = <String>{};
  Future<void> stopAll() async {
    await devTools?.close();
    devTools = null;
    await Future.wait([for (final browser in browsers) browser.stop()]);
    browsers.clear();
    if (cut != null) {
      for (var attempt = 1; attempt <= 3; attempt++) {
        try {
          await cut.lift();
          if (!await cut.left()) break;
        } on StateError catch (error) {
          say('lifting the network cut, try $attempt: ${error.message}');
        }
        if (attempt == 3) {
          final left = 'the nftables table ${cut.table} may be left, and it '
              'drops traffic on this machine; remove it with: ${cut.removal}';
          problems.add(left);
          stderr.writeln(left);
        }
      }
    }
    await serving?.close();
  }

  final stopping = [
    for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm])
      signal.watch().listen((_) async {
        stderr.writeln('stopping run $run');
        await stopAll();
        exit(1);
      }),
  ];
  var acting = Future<void>.value();
  try {
    final server = serving = await DriveWebServer.start(
      build: build,
      out: out,
      token: _hex(32),
      instances: instances,
      passwords: passwords,
    );
    passwords.clear();
    say('serving ${build.path} (preview $deployment) on '
        '${server.address.address}:${server.port}');
    Future<void> saveLogOf(String tab, String before) async {
      try {
        await devTools!.saveLog(tab);
        say('the main tab saved its log before $before');
      } on Object catch (error) {
        problems.add('the main tab did not save its log before $before, so '
            'what it logged since its last step is lost: $error');
      }
    }

    server.onSignal = (signal) {
      Future<void> act() async {
        switch (signal) {
          case 'ready' when cut != null:
            await cut.apply();
            say('cut: ${cut.inboundOnly ? 'nothing reaches' : 'nothing leaves or reaches'} '
                'the main Chrome (${cut.scope}) but 127.0.0.1');
            server.signal('cut', run);
          case 'restore' when cut != null:
            await cut.lift();
            say('restored');
            server.signal('restored', run);
          case 'open-second-tab' when secondTab != null:
            await devTools!
                .open(server.pageFor('second-tab', run: run));
            say('opened the second tab in the main Chrome');
          case 'close-first-tab' when secondTab != null:
            final first = await devTools!.pageOf('main');
            await saveLogOf(first, 'it was closed');
            await devTools!.closeTab(first);
            closed.add('main');
            server.end('main');
            say('closed the main tab');
            server.signal('first-tab-closed', run);
          case 'reload' when instances.first.afterReload != null:
            final first = await devTools!.pageOf('main');
            await saveLogOf(first, 'it was reloaded');
            await devTools!.reload(first);
            reloaded.add('main');
            say('reloaded the main tab, and its new page has loaded');
            server.signal('reloaded', run);
            if (cut != null && cut.on) {
              await cut.lift();
              say('restored, once the old page was gone');
              server.signal('restored', run);
            }
        }
      }

      acting = acting.then((_) => act()).catchError((Object error) {
        problems.add('acting on $signal: $error');
        say('could not act on $signal: $error');
      });
    };
    try {
      for (final instance in instances) {
        if (instance.name == 'second-tab') continue;
        final main = instance.name == 'main';
        final drives = secondTab != null || instance.afterReload != null;
        final scope = (main ? cut?.scope : null) ??
            (cpuQuota == null ? null : 'icarus-web-cpu-$run-${instance.name}');
        browsers.add(await _Chrome.launch(
          instance.name,
          chrome,
          server.pageFor(instance.name, run: run),
          out,
          server,
          scope: scope,
          cpuQuota: cpuQuota,
          devTools: main && drives,
        ));
        if (cpuQuota != null) {
          final taken = await _cpuQuotaOf(scope!);
          if (taken != Duration(milliseconds: cpuQuota * 10)) {
            throw StateError(
              '$scope.scope did not take $cpuQuota% of a core: it has '
              '${taken?.inMilliseconds ?? 'no'} ms of CPU each second',
            );
          }
          say('the ${instance.name} Chrome may use $cpuQuota% of one core '
              '($scope.scope: ${taken!.inMilliseconds} ms of CPU each second)');
        }
        if (main && drives) {
          devTools = await _DevTools.connect(browsers.last.profile);
        }
      }
    } on StateError catch (error) {
      problems.add('Chrome did not start as asked: ${error.message}');
    }
    final timedOut = <String>{};
    final exitedEarly = <String, int>{};
    if (problems.isEmpty) {
      await Future.wait([
        for (final instance in instances)
          Future.any([
            server.finished(instance.name),
            browsers
                .firstWhere((browser) =>
                    browser.name ==
                    (instance.name == 'second-tab' ? 'main' : instance.name))
                .process
                .exitCode
                .then((code) {
              exitedEarly[instance.name] = code;
            }),
          ]).timeout(
            Duration(seconds: timeout),
            onTimeout: () => timedOut.add(instance.name),
          ),
      ]);
    }
    await acting;
    await stopAll();
    var clean = problems.isEmpty;
    for (final problem in problems) {
      stdout.writeln('runner: $problem');
    }
    for (final instance in instances) {
      final name = instance.name;
      if (timedOut.contains(name)) {
        stdout.writeln('$name: timed out after $timeout s');
        clean = false;
      }
      for (var load = 1; load <= instance.scripts.length; load++) {
        final file = DriveWebServer.logFileOf(name, load);
        final log = File(p.join(out.path, file));
        final lines =
            log.existsSync() ? log.readAsLinesSync() : const <String>[];
        lines.where(_failed).forEach((line) => stdout.writeln('$file: $line'));
        final summary = lastSummary(lines);
        final last = load == instance.scripts.length;
        final ended = switch ((
          closed.contains(name),
          reloaded.contains(name),
          server.loadsOf(name) > load,
        )) {
          (true, _, _) when last => 'closed by its script before SUMMARY',
          (_, true, _) when !last => 'reloaded by its script before SUMMARY',
          (_, _, true) when !last => 'loaded itself again before SUMMARY',
          _ => null,
        };
        final ok = lines.isNotEmpty &&
            !lines.any(_failed) &&
            (ended != null
                ? summary == null
                : summary != null && isCleanSummary(summary));
        stdout.writeln(
          '$file: ${ended ?? summary ?? 'no SUMMARY (the script never finished)'}'
          '${ok ? '' : ' - not clean'}',
        );
        if (summary == null && ended == null) {
          if (exitedEarly[name] case final int code) {
            stdout
                .writeln('$name: Chrome quit before the script ended ($code)');
          }
          final console = File(p.join(
              out.path, '${name == 'second-tab' ? 'main' : name}-chrome.log'));
          if (console.existsSync()) {
            for (final line in console
                .readAsLinesSync()
                .where((line) =>
                    line.contains(':CONSOLE') ||
                    line.contains(':FATAL:') ||
                    line.contains('Uncaught'))
                .take(10)) {
              stdout.writeln('$name: the page said $line');
            }
          }
        }
        clean = ok && clean;
      }
    }
    stdout.writeln('logs and shots: ${out.path}');
    return clean ? 0 : 1;
  } finally {
    passwords.clear();
    for (final subscription in stopping) {
      await subscription.cancel();
    }
    await stopAll();
    await harness.close();
  }
}
