import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/dev/drive/drive.dart';
import 'package:icarus/dev/drive/drive_guard.dart';

import '../tool/drive/linux.dart';

void main() {
  test('both builds refuse the production deployment', () {
    expect(
      File('tool/drive/build.ps1').readAsStringSync(),
      contains(productionDeployment),
    );
    expect(
      () => convexDefines('https://$productionDeployment.convex.cloud'),
      throwsA(isA<UsageError>()),
    );
    expect(convexDefines('https://some-preview-12.convex.cloud'), [
      '--dart-define=ICARUS_CONVEX_DEPLOYMENT_URL=https://some-preview-12.convex.cloud',
      '--dart-define=ICARUS_CONVEX_CLIENT_ID=dev:some-preview-12',
    ]);
    expect(() => convexDefines('http://x.convex.cloud'),
        throwsA(isA<UsageError>()));
  });

  test('a driver build never starts against production', () {
    String? why(
      String convexUrl, {
      String environment = 'development',
      String authUrl = '',
      bool staysUp = false,
      bool debug = true,
    }) =>
        whyDriveBuildIsUnsafe(
          environment: environment,
          convexUrl: convexUrl,
          authUrl: authUrl,
          staysUp: staysUp,
          debug: debug,
        );
    const local = 'http://127.0.0.1:20001';
    const auth = 'http://127.0.0.1:20000';
    const preview = 'https://some-preview-12.convex.cloud';

    expect(why('https://$productionDeployment.convex.cloud'), isNotNull);
    expect(why(preview, environment: 'production'), isNotNull);
    expect(why(preview, debug: false), isNull);

    expect(why(local, authUrl: auth, staysUp: true), isNull);
    expect(why(preview, authUrl: auth, staysUp: true), isNotNull);
    expect(why(local, staysUp: true), isNotNull);
    expect(why(local, authUrl: auth, staysUp: true, debug: false), isNotNull);
  });

  testWidgets('a live session never types into a password field',
      (tester) async {
    appProviderContainer = ProviderContainer();
    addTearDown(() => appProviderContainer.dispose());
    final field = TextEditingController();
    addTearDown(field.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child:
              TextField(controller: field, obscureText: true, autofocus: true),
        ),
      ),
    );
    await tester.pump();

    for (final step in [
      {'typeText': 'secret'},
      {'typeInFocused': 'secret'},
      {'type': 'secret'},
      {'typetext': 'secret'},
      {
        'path': [
          [1, 1],
          {'typeText': 'secret'},
        ],
      },
    ]) {
      Map<String, Object?>? answer;
      unawaited(answerLive({'step': step}).then((given) => answer = given));
      await tester.pump();
      expect(answer?['failed'], contains('password field'));
      expect('$answer', isNot(contains('secret')));
    }
    expect(field.text, isEmpty);
  });

  test('a password is read from its own row only', () {
    const table = '| email | password | sign-in |\n'
        '| --- | --- | --- |\n'
        '| a@test.example | first | email |\n'
        '| aa@test.example | second | email |\n';
    expect(passwordFor('a@test.example', table), 'first');
    expect(passwordFor('aa@test.example', table), 'second');
    expect(passwordFor('b@test.example', table), isNull);
  });
}
