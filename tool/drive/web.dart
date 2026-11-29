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
      [--timeout-seconds N] [--cloud-store send] [--chrome FILE]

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
        --cloud-store send opens the page with cloud-store=send, so the
        store reads the open cloud strategy and sends its queue.

run exits 0 when every page finished its script with SUMMARY ... CLEAN
before the timeout (default 900 s), 1 when anything else happened, and 2
when the script cannot run on the web or the command was wrong.
''';

const developmentDeployment = 'majestic-eel-413';

const _buildRecord = 'drive-web-build.json';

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
          'cloud-store',
          'chrome',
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
    _absolute(options['out'] ?? '${repo.path}/build/drive-web'),
  );
  if (out.existsSync() &&
      out.listSync().isNotEmpty &&
      !File('${out.path}/$_buildRecord').existsSync()) {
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
  File('${out.path}/$_buildRecord').writeAsStringSync(jsonEncode({
    'convex': url,
    'clientId': clientId,
  }));
  stdout.writeln('built ${out.path} for $url');
  return 0;
}

final class WebInstance {
  WebInstance(this.name, this.script, {this.email, this.second});

  final String name;
  final String script;
  final String? email;
  final String? second;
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
        for (final instance in instances) ...{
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

  InternetAddress get address => _server.address;
  int get port => _server.port;

  Uri pageFor(String instance, {required String run, required bool send}) =>
      Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: port,
        path: '/',
        queryParameters: {
          'drive': _token,
          'drive-as': instance,
          'drive-run': run,
          if (send) 'cloud-store': 'send',
        },
      );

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
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({
          'name': instance.script,
          'steps': File(instance.script).readAsStringSync(),
          if (instance.email != null) 'email': instance.email,
          if (instance.second != null) 'email2': instance.second,
        }));
      case [final name, 'here', ...final rest] when method == 'GET':
        final instance = _instances[name];
        await _send(
          response,
          instance == null ? null : _inside(File(instance.script).parent, rest),
        );
      case [final name, 'log'] when method == 'PUT':
        if (!_instances.containsKey(name)) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        final text = await body();
        _write(File('${_out.path}/$name.log'), text);
        final lines = const LineSplitter().convert(utf8.decode(text));
        if (lastSummary(lines) != null) {
          final done = _finished.putIfAbsent(name, Completer.new);
          if (!done.isCompleted) done.complete();
        }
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
  _Chrome(this.name, this.process, this.profile, this._logged);

  final String name;
  final Process process;
  final Directory profile;
  final Future<void> _logged;

  static Future<_Chrome> launch(
    String name,
    String chrome,
    Uri page,
    Directory out,
    DriveWebServer server,
  ) async {
    final profile = Directory('${out.path}/chrome-$name')..createSync();
    final tmp = Directory('${out.path}/tmp-$name')..createSync();
    final process = await Process.start(
      'setsid',
      [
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
        '$page',
      ],
      environment: {'TMPDIR': tmp.path},
    );
    final console = File('${out.path}/$name-chrome.log').openWrite();
    final logged = Future.wait([
      for (final stream in [process.stdout, process.stderr])
        server.redactLines(stream).forEach(console.add),
    ]).then((_) => console.close());
    return _Chrome(name, process, profile, logged);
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
    final tmp = Directory('${profile.parent.path}/tmp-$name');
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  }
}

Future<int> _run(Map<String, String> options) async {
  final send = switch (options['cloud-store']) {
    null => false,
    'send' => true,
    final other => throw UsageError('--cloud-store is send, not "$other"'),
  };
  final scriptPath =
      options['script'] ?? (throw UsageError('run needs --script; see --help'));
  final timeout = int.tryParse(options['timeout-seconds'] ?? '900') ??
      (throw UsageError('--timeout-seconds takes a whole number'));
  final build =
      Directory(_absolute(options['build'] ?? '${_repo.path}/build/drive-web'));
  final record = File('${build.path}/$_buildRecord');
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

  final instances = [
    WebInstance(
      'main',
      _absolute(scriptPath),
      email: options['account'],
      second: options['second-account'],
    ),
    if (options['companion'] case final String companion)
      WebInstance(
        'companion',
        _absolute(companion),
        email: options['companion-account'] ?? options['account'],
      ),
  ];
  final refusals = <String>[];
  final needsPassword = <String>{};
  for (final instance in instances) {
    final file = File(instance.script);
    if (!file.existsSync()) throw UsageError('No script at ${instance.script}');
    final List<Object?> steps;
    try {
      steps = jsonDecode(file.readAsStringSync()) as List<Object?>;
    } catch (error) {
      throw UsageError('${instance.script} is not a list of steps: $error');
    }
    final name = p.basename(instance.script);
    refusals.addAll(webRefusalsFor(name, steps));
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
    _absolute(options['out'] ?? '${build.parent.path}/drive-web-$run'),
  );
  out.createSync(recursive: true);
  try {
    File('${out.path}/run-id').createSync(exclusive: true);
  } on FileSystemException {
    throw UsageError('${out.path} is not empty; give each run a new --out');
  }
  File('${out.path}/run-id').writeAsStringSync(run);
  if (out.listSync().length != 1) {
    throw UsageError('${out.path} is not empty; give each run a new --out');
  }
  Directory('${out.path}/signals').createSync();

  DriveWebServer? serving;
  final browsers = <_Chrome>[];
  Future<void> stopAll() async {
    await Future.wait([for (final browser in browsers) browser.stop()]);
    browsers.clear();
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
  try {
    final server = serving = await DriveWebServer.start(
      build: build,
      out: out,
      token: _hex(32),
      instances: instances,
      passwords: passwords,
    );
    passwords.clear();
    stdout.writeln('serving ${build.path} (preview $deployment) on '
        '${server.address.address}:${server.port}');
    for (final instance in instances) {
      browsers.add(await _Chrome.launch(
        instance.name,
        chrome,
        server.pageFor(instance.name, run: run, send: send),
        out,
        server,
      ));
    }
    final timedOut = <String>{};
    final exitedEarly = <String, int>{};
    await Future.wait([
      for (final browser in browsers)
        Future.any([
          server.finished(browser.name),
          browser.process.exitCode.then((code) {
            exitedEarly[browser.name] = code;
          }),
        ]).timeout(
          Duration(seconds: timeout),
          onTimeout: () => timedOut.add(browser.name),
        ),
    ]);
    await stopAll();
    var clean = true;
    for (final instance in instances) {
      final name = instance.name;
      final log = File('${out.path}/$name.log');
      final lines = log.existsSync() ? log.readAsLinesSync() : const <String>[];
      for (final line in lines) {
        if (RegExp(r' (FAIL|FLUTTER-ERROR|MISPLACED) ').hasMatch(line)) {
          stdout.writeln('$name: $line');
        }
      }
      final summary = lastSummary(lines);
      stdout.writeln(
        '$name: ${summary ?? 'no SUMMARY (the script never finished)'}',
      );
      if (timedOut.contains(name)) {
        stdout.writeln('$name: timed out after $timeout s');
      }
      if (exitedEarly[name] case final int code when summary == null) {
        stdout.writeln('$name: Chrome quit before the script ended ($code)');
      }
      if (summary == null) {
        final console = File('${out.path}/$name-chrome.log');
        if (console.existsSync()) {
          for (final line in console
              .readAsLinesSync()
              .where((line) =>
                  line.contains(':CONSOLE') || line.contains('Uncaught'))
              .take(10)) {
            stdout.writeln('$name: the page said $line');
          }
        }
      }
      clean = summary != null &&
          isCleanSummary(summary) &&
          !timedOut.contains(name) &&
          clean;
    }
    stdout.writeln('logs and shots: ${out.path}');
    return clean ? 0 : 1;
  } finally {
    passwords.clear();
    for (final subscription in stopping) {
      await subscription.cancel();
    }
    await stopAll();
  }
}
