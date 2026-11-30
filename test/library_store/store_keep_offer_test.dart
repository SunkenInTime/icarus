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

KeepChoice _opened(List<ConflictRow> rows, [LastKeepAnswer? answer]) {
  final seen = const KeepChoice().seen(rows);
  return answer == null
      ? seen
      : KeepChoice(shown: seen.shown, lastAnswer: answer);
}

void main() {
  test('what the popover offers for each held change and each last answer', () {
    for (final (name, drawn, choice, gone, button, kinds, enabled, goTo, notes)
        in [
      (
        'a conflict on screen',
        [_row('a')],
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
        [_row('a', onScreen: false, pageId: 'p2')],
        _opened([_row('a', onScreen: false, pageId: 'p2')]),
        <String>{},
        KeepButton.none,
        <HeldKind>{},
        true,
        'p2',
        [KeepNote.onOtherPage],
      ),
      (
        'the page switched while the popover was open',
        [_row('a', onScreen: false)],
        _opened([_row('a')]),
        <String>{},
        KeepButton.none,
        <HeldKind>{},
        true,
        'p1',
        [KeepNote.onOtherPage],
      ),
      (
        'the item edited again while the popover was open',
        [_row('a', covered: true)],
        _opened([_row('a')]),
        <String>{},
        KeepButton.none,
        <HeldKind>{},
        true,
        null,
        [KeepNote.changedAgainAfter],
      ),
      (
        'a page restored while the popover was open',
        [_row('a', kind: HeldKind.pageBack)],
        _opened(const []),
        <String>{},
        KeepButton.sendMine,
        {HeldKind.pageBack},
        true,
        null,
        <KeepNote>[],
      ),
      (
        'a conflict whose item is gone',
        [_row('a')],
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
        [_row('a', kind: HeldKind.unsentConflict)],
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
        [_row('a', kind: HeldKind.pageBack)],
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
        [_row('a'), _row('b')],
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
        [
          _row('a'),
          _row('b',
              kind: HeldKind.unsentConflict, onScreen: false, pageId: 'p2'),
        ],
        _opened(const []),
        <String>{},
        KeepButton.putMineBack,
        {HeldKind.conflict},
        true,
        'p2',
        [KeepNote.someKeepable, KeepNote.onOtherPage],
      ),
      (
        'a conflict and an unsent change on screen: the stronger label',
        [_row('a'), _row('b', kind: HeldKind.unsentConflict)],
        _opened(const []),
        <String>{},
        KeepButton.putMineBack,
        {HeldKind.conflict, HeldKind.unsentConflict},
        true,
        null,
        <KeepNote>[],
      ),
      (
        'a page-back change and an unsent change: Send mine',
        [
          _row('a', kind: HeldKind.pageBack),
          _row('b', kind: HeldKind.unsentConflict),
        ],
        _opened(const []),
        <String>{},
        KeepButton.sendMine,
        {HeldKind.pageBack, HeldKind.unsentConflict},
        true,
        null,
        <KeepNote>[],
      ),
      (
        'waiting for the read',
        [_row('a')],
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
        [_row('a')],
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
        [_row('a')],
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
        [_row('a')],
        _opened([_row('a')], LastKeepAnswer.gone),
        <String>{},
        KeepButton.none,
        <HeldKind>{},
        true,
        null,
        [KeepNote.itemGone],
      ),
    ]) {
      final offer = keepOfferOf(drawn, choice, gone);
      expect(offer.button, button, reason: name);
      expect(offer.kinds, kinds, reason: name);
      expect(offer.enabled, enabled, reason: name);
      expect(offer.goToPage, goTo, reason: name);
      expect(offer.notes, notes, reason: name);
    }
  });

  test(
      'the version a press sends is the one frozen when the row first '
      'appeared, though a newer one is drawn now', () {
    final offer = keepOfferOf(
      [_row('a', shown: const Version(2))],
      _opened([_row('a', shown: const Version(1))]),
      const {},
    );
    expect(offer.rows.single.shown, const Version(1));
  });

  test(
      'after a gone answer, only the discard is offered, from the rows drawn '
      'now', () {
    final choice = _opened([_row('kept'), _row('gone')])
        .answered(const KeepGone(), connected: true);
    final offer = keepOfferOf([_row('gone')], choice, const {});
    expect(offer.button, KeepButton.none);
    expect(offer.notes, [KeepNote.itemGone]);
  });
}
