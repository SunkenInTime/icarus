import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/strategy/store_choices.dart';

ConflictRow _row(
  String opId, {
  HeldKind kind = HeldKind.conflict,
  bool onScreen = true,
  bool covered = false,
  String pageId = 'p1',
}) =>
    (
      opId: opId,
      pageId: pageId,
      onScreen: onScreen,
      kind: kind,
      coveredByMine: covered,
      shown: null,
    );

void main() {
  test('what the popover offers for each held change and each last answer', () {
    for (final (name, choice, gone, button, enabled, goTo, notes, keep) in [
      (
        'a conflict on screen',
        KeepChoice([_row('a')]),
        <String>{},
        KeepButton.putMineBack,
        true,
        null,
        <KeepNote>[],
        1,
      ),
      (
        'a conflict on another page',
        KeepChoice([_row('a', onScreen: false, pageId: 'p2')]),
        <String>{},
        KeepButton.none,
        true,
        'p2',
        [KeepNote.onOtherPage],
        0,
      ),
      (
        'a conflict my later change is drawn over',
        KeepChoice([_row('a', covered: true)]),
        <String>{},
        KeepButton.none,
        true,
        null,
        [KeepNote.changedAgainAfter],
        0,
      ),
      (
        'a conflict whose item is gone',
        KeepChoice([_row('a')]),
        {'a'},
        KeepButton.none,
        true,
        null,
        [KeepNote.itemGone],
        0,
      ),
      (
        'a change that changed before it was sent',
        KeepChoice([_row('a', kind: HeldKind.unsentConflict)]),
        <String>{},
        KeepButton.sendMine,
        true,
        null,
        <KeepNote>[],
        1,
      ),
      (
        'a change on a page that came back',
        KeepChoice([_row('a', kind: HeldKind.pageBack)]),
        <String>{},
        KeepButton.sendMine,
        true,
        null,
        <KeepNote>[],
        1,
      ),
      (
        'one gone and one live',
        KeepChoice([_row('a'), _row('b')]),
        {'a'},
        KeepButton.putMineBack,
        true,
        null,
        [KeepNote.itemGone, KeepNote.someKeepable],
        1,
      ),
      (
        'one on screen and one on another page',
        KeepChoice([_row('a'), _row('b', onScreen: false, pageId: 'p2')]),
        <String>{},
        KeepButton.putMineBack,
        true,
        null,
        [KeepNote.someKeepable],
        1,
      ),
      (
        'a conflict and an unsent change on screen',
        KeepChoice([_row('a'), _row('b', kind: HeldKind.unsentConflict)]),
        <String>{},
        KeepButton.sendMine,
        true,
        null,
        <KeepNote>[],
        2,
      ),
      (
        'waiting for the read',
        KeepChoice([_row('a')], lastAnswer: LastKeepAnswer.notYet),
        <String>{},
        KeepButton.putMineBack,
        false,
        null,
        [KeepNote.notYet],
        1,
      ),
      (
        'waiting for the connection',
        KeepChoice([_row('a')], lastAnswer: LastKeepAnswer.notYetOffline),
        <String>{},
        KeepButton.putMineBack,
        false,
        null,
        [KeepNote.notYetOffline],
        1,
      ),
      (
        'changed again while choosing',
        KeepChoice([_row('a')], lastAnswer: LastKeepAnswer.changedAgain),
        <String>{},
        KeepButton.putMineBack,
        true,
        null,
        [KeepNote.changedAgain],
        1,
      ),
      (
        'answered gone before the gone set is read again',
        KeepChoice([_row('a')], lastAnswer: LastKeepAnswer.gone),
        <String>{},
        KeepButton.putMineBack,
        true,
        null,
        [KeepNote.itemGone],
        1,
      ),
    ]) {
      final offer = keepOfferOf(choice, gone);
      expect(offer.button, button, reason: name);
      expect(offer.enabled, enabled, reason: name);
      expect(offer.goToPage, goTo, reason: name);
      expect(offer.notes, notes, reason: name);
      expect(offer.rows, hasLength(keep), reason: name);
    }
  });
}
