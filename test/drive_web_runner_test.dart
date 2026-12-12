import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/dev/drive/drive_desktop_steps.dart';
import 'package:path/path.dart' as p;

import '../tool/drive/linux.dart' show UsageError;
import '../tool/drive/web.dart';

const _fake = 'fake-päss "word" /\\ 42';
const _email = 'someone@example.com';

bool _holds(List<int> bytes, String text) {
  final needle = utf8.encode(text);
  outer:
  for (var i = 0; i + needle.length <= bytes.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (bytes[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  test('the steps the web refuses are steps the driver has', () {
    final driver = [
      File('lib/dev/drive/drive.dart').readAsStringSync(),
      for (final file in Directory('lib/dev/drive/steps')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        file.readAsStringSync(),
    ].join('\n');
    for (final step in desktopOnlySteps) {
      expect(driver, contains("'$step': ("));
    }
    expect(
      webRefusalsFor('resize.json', [
        {'wait': 1},
        {
          'resize': [800, 600]
        },
      ]),
      ['resize.json uses resize, which runs only on desktop.'],
    );
  });

  test('a web build talks to a preview, never dev or production', () {
    expect(previewDeployment('https://hip-canary-469.convex.cloud'),
        'hip-canary-469');
    for (final refused in [
      'https://majestic-eel-413.convex.cloud',
      'https://basic-dove-69.convex.cloud',
      'http://hip-canary-469.convex.cloud',
    ]) {
      expect(() => previewDeployment(refused), throwsA(isA<UsageError>()));
    }
  });

  test('a CPU cap is a whole percent of one core, from 1% to 100%', () {
    for (final (given, percent) in [('1%', 1), ('20%', 20), ('100%', 100)]) {
      expect(cpuQuotaPercent(given), percent, reason: given);
    }
    expect(cpuQuotaPercent(null), isNull);
    for (final refused in ['0%', '101%', '20', '20.5%', '']) {
      expect(
        () => cpuQuotaPercent(refused),
        throwsA(isA<UsageError>()),
        reason: refused,
      );
    }
  });

  test('a reloaded page plays the after-reload script and logs apart',
      () async {
    final root = Directory.systemTemp.createTempSync('drive-web-test-');
    addTearDown(() => root.deleteSync(recursive: true));
    final out = Directory('${root.path}/out')..createSync();
    final before = File('${root.path}/before.json')..writeAsStringSync('[]');
    final after = File('${root.path}/after.json')..writeAsStringSync('[{}]');
    final server = await DriveWebServer.start(
      build: Directory(root.path),
      out: out,
      token: 't',
      instances: [WebInstance('main', before.path, afterReload: after.path)],
      passwords: const {},
    );
    addTearDown(server.close);
    final client = HttpClient();
    addTearDown(client.close);
    Future<(int, String)> call(String method, String path,
        [String? body]) async {
      final request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${server.port}/drive/t/main/$path'),
      );
      if (body != null) request.write(body);
      final response = await request.close();
      return (response.statusCode, await utf8.decodeStream(response));
    }

    final first = jsonDecode((await call('GET', 'script')).$2) as Map;
    expect((first['name'], first['load']), (before.path, 1));
    final second = jsonDecode((await call('GET', 'script')).$2) as Map;
    expect((second['name'], second['load']), (after.path, 2));
    expect((await call('GET', 'script')).$1, 410);
    expect((await call('PUT', 'log/1', 'one')).$1, 200);
    expect((await call('PUT', 'log/2', 'two')).$1, 200);
    expect((await call('PUT', 'log/3', 'three')).$1, 404);
    expect(File('${out.path}/main.log').readAsStringSync(), 'one');
    expect(File('${out.path}/main-reloaded.log').readAsStringSync(), 'two');
  });

  test(
      'a second tab that loads itself again plays its after-reload script, '
      'and the runner counts its loads', () async {
    final root = Directory.systemTemp.createTempSync('drive-web-test-');
    addTearDown(() => root.deleteSync(recursive: true));
    final out = Directory('${root.path}/out')..createSync();
    final main = File('${root.path}/main.json')..writeAsStringSync('[]');
    final waits = File('${root.path}/waits.json')..writeAsStringSync('[]');
    final wins = File('${root.path}/wins.json')..writeAsStringSync('[{}]');
    final server = await DriveWebServer.start(
      build: Directory(root.path),
      out: out,
      token: 't',
      instances: [
        WebInstance('main', main.path),
        WebInstance(
          'second-tab',
          waits.path,
          afterReload: wins.path,
          getsPasswords: false,
        ),
      ],
      passwords: const {},
    );
    addTearDown(server.close);
    final client = HttpClient();
    addTearDown(client.close);
    Future<(int, String)> call(String method, String path,
        [String? body]) async {
      final request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${server.port}/drive/t/second-tab/$path'),
      );
      if (body != null) request.write(body);
      final response = await request.close();
      return (response.statusCode, await utf8.decodeStream(response));
    }

    expect(server.loadsOf('second-tab'), 0);
    final first = jsonDecode((await call('GET', 'script')).$2) as Map;
    expect((first['name'], first['load']), (waits.path, 1));
    expect(server.loadsOf('second-tab'), 1);
    final second = jsonDecode((await call('GET', 'script')).$2) as Map;
    expect((second['name'], second['load']), (wins.path, 2));
    expect(server.loadsOf('second-tab'), 2);
    expect(server.loadsOf('main'), 0);
    expect((await call('PUT', 'log/2', 'won')).$1, 200);
    expect(
      File('${out.path}/second-tab-reloaded.log').readAsStringSync(),
      'won',
    );
  });

  test('a run hands out the password once and never writes it', () async {
    final root = Directory.systemTemp.createTempSync('drive-web-test-');
    addTearDown(() => root.deleteSync(recursive: true));
    final build = Directory('${root.path}/build')..createSync();
    File('${build.path}/index.html').writeAsStringSync('<p>app</p>');
    final out = Directory('${root.path}/out')..createSync();
    final script = File('${root.path}/scripts/web.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('[{"signIn": true}]');
    final server = await DriveWebServer.start(
      build: build,
      out: out,
      token: 'token123',
      instances: [
        WebInstance('main', script.path, email: _email),
        WebInstance('second-tab', script.path,
            email: _email, getsPasswords: false),
      ],
      passwords: {_email: _fake},
    );
    final client = HttpClient();
    addTearDown(client.close);
    Future<(int, List<int>)> call(
      String method,
      String path, {
      List<int>? body,
      String? host,
    }) async {
      final request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${server.port}$path'),
      );
      if (host != null) request.headers.host = host;
      if (body != null) request.add(body);
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (all, part) => all..addAll(part),
      );
      return (response.statusCode, bytes);
    }

    expect(server.address.isLoopback, isTrue);
    expect((await call('GET', '/')).$1, 200);
    expect((await call('GET', '/', host: 'localhost')).$1, 403);
    expect((await call('GET', '/drive/other/main/script')).$1, 404);
    expect((await call('POST', '/drive/other/main/password/first')).$1, 404);

    final (scriptStatus, scriptBody) =
        await call('GET', '/drive/token123/main/script');
    expect(scriptStatus, 200);
    expect(jsonDecode(utf8.decode(scriptBody))['email'], _email);
    expect(_holds(scriptBody, _fake), isFalse);

    final (first, answer) =
        await call('POST', '/drive/token123/main/password/first');
    expect(first, 200);
    expect(utf8.decode(answer), _fake);
    expect((await call('POST', '/drive/token123/main/password/first')).$1, 410);
    expect(
      (await call('POST', '/drive/token123/second-tab/password/first')).$1,
      410,
    );

    final leaked = utf8.encode(
      '00:00:00.000 ok ${jsonEncode({'typed': _fake})} $_fake '
      '${Uri.encodeComponent(_fake)}\n'
      '00:00:01.000 SUMMARY steps=1 failed=0 flutterErrors=0 misplaced=0 '
      'CLEAN\n',
    );
    expect((await call('PUT', '/drive/token123/main/log/1', body: leaked)).$1,
        200);
    await server.finished('main').timeout(const Duration(seconds: 5));
    expect(
      (await call('PUT', '/drive/token123/out/shots/a.png', body: leaked)).$1,
      200,
    );
    expect(
      (await call('PUT', '/drive/token123/signal/ready', body: leaked)).$1,
      200,
    );
    expect(
      (await call('PUT', '/drive/token123/out/..%2Fescaped', body: leaked)).$1,
      500,
    );
    expect(File('${root.path}/escaped').existsSync(), isFalse);
    await server.close();

    final written = out.listSync(recursive: true).whereType<File>().toList();
    expect(
      {
        for (final file in written)
          p.posix.joinAll(p.split(p.relative(file.path, from: out.path))),
      },
      {'main.log', 'shots/a.png', 'signals/ready'},
    );
    for (final file in written) {
      final bytes = file.readAsBytesSync();
      for (final form in [
        _fake,
        jsonEncode(_fake).substring(1, jsonEncode(_fake).length - 1),
        Uri.encodeComponent(_fake),
      ]) {
        expect(_holds(bytes, form), isFalse, reason: '${file.path} holds it');
      }
      expect(_holds(bytes, '[password]'), isTrue);
    }
    expect(
      lastSummaryOf(File('${out.path}/main.log')),
      contains('CLEAN'),
    );
  });

  test(
      "a password split across two chunks of Chrome's output is redacted "
      'whole, in each of its forms', () async {
    final root = Directory.systemTemp.createTempSync('drive-web-test-');
    addTearDown(() => root.deleteSync(recursive: true));
    final build = Directory('${root.path}/build')..createSync();
    final out = Directory('${root.path}/out')..createSync();
    final server = await DriveWebServer.start(
      build: build,
      out: out,
      token: 'token123',
      instances: const [],
      passwords: {_email: _fake},
    );
    addTearDown(server.close);
    for (final form in [
      _fake,
      jsonEncode(_fake).substring(1, jsonEncode(_fake).length - 1),
      Uri.encodeComponent(_fake),
    ]) {
      final said = utf8.encode('[CONSOLE] before $form after\nnext line\n');
      final split = utf8.encode('[CONSOLE] before ').length + 3;
      final redacted = <int>[
        for (final chunk in await server
            .redactLines(Stream.fromIterable(
                [said.sublist(0, split), said.sublist(split)]))
            .toList())
          ...chunk,
      ];
      expect(_holds(redacted, form), isFalse, reason: form);
      expect(_holds(redacted, '[password]'), isTrue, reason: form);
      expect(_holds(redacted, 'next line'), isTrue);
    }
  });
}

String lastSummaryOf(File log) =>
    log.readAsLinesSync().lastWhere((line) => line.contains('SUMMARY'));
