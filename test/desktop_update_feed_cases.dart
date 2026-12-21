import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/settings.dart';

void main() {
  test('the updater reads the feed every shipped desktop build reads', () {
    expect(
      Settings.desktopUpdaterArchiveUrl.toString(),
      'https://sunkenintime.github.io/icarus/updates/windows/stable/app-archive.json',
    );
  });
}
