import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_set_aside_test.dart' show replaced, setAsideIds;
import 'cloud_store_edit_made_test.dart'
    show drawnRows, moveFromDrawn, movedByTeammate;
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final class LandsThenLosesTheAnswer extends ForwardingLease {
  LandsThenLosesTheAnswer(super.inner, this.losing);

  final bool Function() losing;

  @override
  Future<Committing> commit(List<Change> changes) async {
    final committed = await super.commit(changes);
    if (!losing()) return committed;
    return const CommitUnknown(DeviceFailure('the reply was lost'));
  }
}

Future<AnsweredBatch> drag(
  LibraryStore store,
  StrategyOp op, {
  StrategyRead? seen,
}) async => store.commitEachAs(
  testAccount,
  strategyId,
  [op],
  seen: seen ?? await seenIn(store),
  made: MadeChecked(),
);

Matcher alreadyStored(String opId) =>
    isA<Saved<List<ChangeAnswer>, CommitRefusal>>().having(
      (saved) => saved.value.single,
      'answer',
      isA<ChangeAlreadyStored>().having((answer) => answer.opId, 'op', opId),
    );

void main() {
  test('a drag held for the player and sent again after its answer was lost '
      'is already stored, and held once', () async {
    final storage = MemoryStorage();
    var losing = false;
    var store = await openCloudStore(
      WrappingEngine(
        MemoryEngine(storage),
        (lease) => LandsThenLosesTheAnswer(lease, () => losing),
      ),
    );
    await addCloud(store, drawnRows());
    await readServer(store, movedByTeammate(), pages: ['page-a']);
    losing = true;
    expect(
      await drag(store, moveFromDrawn('drag')),
      isA<SaveInDoubt<List<ChangeAnswer>, CommitRefusal>>(),
    );
    losing = false;
    store = await openCloudStore(MemoryEngine(storage));
    await recordAll(store, [const AppRestarted(build: build)]);
    expect(
      [for (final entry in (await syncOf(store)).queue.entries) entry.id],
      ['drag'],
    );

    final again = await drag(store, moveFromDrawn('drag again'));
    expect(
      [for (final entry in (await syncOf(store)).queue.entries) entry.id],
      ['drag'],
    );
    expect(again, alreadyStored('drag again'));
  });

  test('a drag set aside when the strategy was replaced, sent again on the '
      'old view, is already stored, and set aside once', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    await recordAll(store, [const AppRestarted(build: build)]);
    final oldView = await seenIn(store);
    await recordAll(store, [
      await arrivalIn(store, headerReadOf(replaced(initialRows()))),
    ]);
    expect(
      await drag(store, movePatch('drag', x: 77), seen: oldView),
      isA<Refused<List<ChangeAnswer>, CommitRefusal>>().having(
        (refused) => refused.reason,
        'reason',
        isA<EditOfAReplacedStrategy>(),
      ),
    );

    final again = await drag(
      store,
      movePatch('drag again', x: 77),
      seen: oldView,
    );
    expect(setAsideIds((await syncOf(store)).queue), ['drag']);
    expect(again, alreadyStored('drag again'));
  });
}
