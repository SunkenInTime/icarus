import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_startup.dart';

final class _SlowClose extends LibraryStoreNotifier {
  final started = Completer<void>();
  final release = Completer<void>();
  var finished = false;

  @override
  Future<void> close() async {
    started.complete();
    await release.future;
    finished = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the close at exit returns only once the store has closed', () async {
    final slow = _SlowClose();
    final container = ProviderContainer(overrides: [
      libraryStoreProvider.overrideWith(() => slow),
    ]);
    addTearDown(container.dispose);

    var exitReturned = false;
    final exiting = storeClosesBeforeExit(container).then((_) {
      exitReturned = true;
    });
    await slow.started.future;
    await Future<void>.delayed(Duration.zero);
    expect(exitReturned, isFalse);

    slow.release.complete();
    await exiting;
    expect(slow.finished, isTrue);
    expect(exitReturned, isTrue);
  });
}
