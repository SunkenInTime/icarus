import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus_library/icarus_library.dart' show Version;

ConflictRow _row(
  String opId, {
  HeldKind kind = HeldKind.conflict,
  bool onScreen = true,
  bool covered = false,
  String pageId = 'p1',
  Version? shown,
}) =>
    (
      opId: opId,
      pageId: pageId,
      onScreen: onScreen,
      kind: kind,
      coveredByMine: covered,
      shown: shown,
    );

KeepChoice _opened(List<ConflictRow> rows, [LastKeepAnswer? answer]) =>
    KeepChoice(rows, lastAnswer: answer ?? LastKeepAnswer.none);

void main() {
  test('what the popover offers for each held change and each last answer', () {
    for (final (name, choice, gone, button, kinds, enabled, goTo, notes) in [
      (
        'a conflict on screen',
        _opened([_row('a')]),
        <String>{},
        KeepButton.putMineBack,
        {HeldKind.conflict},
        true,
        null,
        <KeepNote>[],
      ),
      (
        'a conflict on another page',
        _opened([_row('a', onScreen: false, pageId: 'p2')]),
        <String>{},
        KeepButton.none,
        <HeldKind>{},
        true,
        'p2',
        [KeepNote.onOtherPage],
      ),
      (
        'a conflict my later change is drawn over',
        _opened([_row('a', covered: true)]),
        <String>{},
        KeepButton.none,
        <HeldKind>{},
        true,
        null,
        [KeepNote.changedAgainAfter],
      ),
      (
        'a conflict whose item is gone',
        _opened([_row('a')]),
        {'a'},
        KeepButton.none,
        <HeldKind>{},
        true,
        null,
        [KeepNote.itemGone],
      ),
      (
        'a change that changed before it was sent',
        _opened([_row('a', kind: HeldKind.unsentConflict)]),
        <String>{},
        KeepButton.sendMine,
        {HeldKind.unsentConflict},
        true,
        null,
        <KeepNote>[],
      ),
      (
        'a change on a page that came back',
        _opened([_row('a', kind: HeldKind.pageBack)]),
        <String>{},
        KeepButton.sendMine,
        {HeldKind.pageBack},
        true,
        null,
        <KeepNote>[],
      ),
      (
        'one gone and one live',
        _opened([_row('a'), _row('b')]),
        {'a'},
        KeepButton.putMineBack,
        {HeldKind.conflict},
        true,
        null,
        [KeepNote.itemGone, KeepNote.someKeepable],
      ),
      (
        'a conflict on screen and an unsent change on another page',
        _opened([
          _row('a'),
          _row('b',
              kind: HeldKind.unsentConflict, onScreen: false, pageId: 'p2'),
        ]),
        <String>{},
        KeepButton.putMineBack,
        {HeldKind.conflict},
        true,
        'p2',
        [KeepNote.someKeepable, KeepNote.onOtherPage],
      ),
      (
        'a conflict and an unsent change on screen: the stronger label',
        _opened([_row('a'), _row('b', kind: HeldKind.unsentConflict)]),
        <String>{},
        KeepButton.putMineBack,
        {HeldKind.conflict, HeldKind.unsentConflict},
        true,
        null,
        <KeepNote>[],
      ),
      (
        'a page-back change and an unsent change: Send mine',
        _opened([
          _row('a', kind: HeldKind.pageBack),
          _row('b', kind: HeldKind.unsentConflict),
        ]),
        <String>{},
        KeepButton.sendMine,
        {HeldKind.pageBack, HeldKind.unsentConflict},
        true,
        null,
        <KeepNote>[],
      ),
      (
        'waiting for the read',
        _opened([_row('a')], LastKeepAnswer.notYet),
        <String>{},
        KeepButton.putMineBack,
        {HeldKind.conflict},
        false,
        null,
        [KeepNote.notYet],
      ),
      (
        'waiting for the connection',
        _opened([_row('a')], LastKeepAnswer.notYetOffline),
        <String>{},
        KeepButton.putMineBack,
        {HeldKind.conflict},
        false,
        null,
        [KeepNote.notYetOffline],
      ),
      (
        'changed again while choosing',
        _opened([_row('a')], LastKeepAnswer.changedAgain),
        <String>{},
        KeepButton.putMineBack,
        {HeldKind.conflict},
        true,
        null,
        [KeepNote.changedAgain],
      ),
      (
        'answered gone, though the gone set does not say so: only the discard',
        _opened([_row('a')], LastKeepAnswer.gone),
        <String>{},
        KeepButton.none,
        <HeldKind>{},
        true,
        null,
        [KeepNote.itemGone],
      ),
    ]) {
      final offer = keepOfferOf(choice, gone);
      expect(offer.button, button, reason: name);
      expect(offer.kinds, kinds, reason: name);
      expect(offer.enabled, enabled, reason: name);
      expect(offer.goToPage, goTo, reason: name);
      expect(offer.notes, notes, reason: name);
    }
  });

  test(
      'the popover still shows the rows it opened with only while the rows '
      'drawn now are the same', () {
    final opened = [_row('a', shown: const Version(1))];
    final choice = _opened(opened, LastKeepAnswer.notYet);
    for (final (name, drawn, shows) in [
      (
        'nothing about the rows changed',
        [_row('a', shown: const Version(1))],
        true,
      ),
      (
        'the page was switched',
        [_row('a', onScreen: false, shown: const Version(1))],
        false,
      ),
      (
        'the item was edited again',
        [_row('a', covered: true, shown: const Version(1))],
        false,
      ),
      (
        'a teammate changed it again, or the read after not yet arrived',
        [_row('a', shown: const Version(2))],
        false,
      ),
      (
        'a page was restored with a held change on it',
        [
          _row('a', shown: const Version(1)),
          _row('b', kind: HeldKind.pageBack),
        ],
        false,
      ),
    ]) {
      expect(choice.shows(drawn), shows, reason: name);
    }
  });
}
