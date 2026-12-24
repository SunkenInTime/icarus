import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
