import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/page_transition/transition_planner.dart';

const _occurrence = '0f8fad5b-d9cb-469f-a165-70867728950e';

PlacedAgent _agent(String id, Offset position) =>
    PlacedAgent(id: id, type: AgentType.jett, position: position);

Map<String, PlacedWidget> _page(List<PlacedWidget> widgets) =>
    {for (final widget in widgets) widget.id: widget};

void main() {
  group('pageCopyRoot', () {
    test('an id that is no copy is its own root', () {
      expect(pageCopyRoot('agent-1'), 'agent-1');
      expect(pageCopyRoot('replay-player-3'), 'replay-player-3');
    });

    test('a copy names the item it was copied from', () {
      expect(pageCopyRoot('agent-1~cp1~$_occurrence'), 'agent-1');
      expect(
        pageCopyRoot('replay-player-3~cp1~$_occurrence'),
        'replay-player-3',
      );
    });

    test('only the mark with a canonical uuid after it makes a copy', () {
      expect(pageCopyRoot('a~cp1~not-a-uuid'), 'a~cp1~not-a-uuid');
      expect(pageCopyRoot('a~cp1~${_occurrence.toUpperCase()}'),
          'a~cp1~${_occurrence.toUpperCase()}');
      expect(pageCopyRoot('~cp1~$_occurrence'), '~cp1~$_occurrence');
      expect(pageCopyRoot('a~cp2~$_occurrence'), 'a~cp2~$_occurrence');
    });
  });

  group('newPageCopyId', () {
    test('a copy of a copy keeps the first root, so ids never nest', () {
      final first = newPageCopyId('agent-1');
      final second = newPageCopyId(first);
      expect(pageCopyRoot(first), 'agent-1');
      expect(pageCopyRoot(second), 'agent-1');
      expect(second, isNot(first));
      expect('~cp1~'.allMatches(second), hasLength(1));
    });
  });

  group('TransitionPlanner.diff pairs copies by the item they came from', () {
    test('a copy glides from its original', () {
      final original = _agent('agent-1', const Offset(10, 10));
      final copy = _agent('agent-1~cp1~$_occurrence', const Offset(90, 90));

      final entries = TransitionPlanner.diff(
        _page([original]),
        _page([copy]),
      );

      final move = entries.single;
      expect(move.kind, TransitionKind.move);
      expect(move.from, original);
      expect(move.to, copy);
    });

    test('the same id still pairs first, with a copy closer than it', () {
      final original = _agent('agent-1', const Offset(10, 10));
      final moved = _agent('agent-1', const Offset(50, 50));
      final copy = _agent('agent-1~cp1~$_occurrence', original.position);

      final entries = TransitionPlanner.diff(
        _page([original]),
        _page([moved, copy]),
      );

      expect(
        entries.map((e) => (e.kind, e.id)),
        unorderedEquals([
          (TransitionKind.move, 'agent-1'),
          (TransitionKind.appear, copy.id),
        ]),
      );
    });

    const other = '1b4e28ba-2fa1-41d2-883f-0016d3cca427';
    List<(TransitionKind, Offset?, Offset?)> shown(
      List<PlacedWidget> prev,
      List<PlacedWidget> next,
    ) =>
        [
          for (final entry in TransitionPlanner.diff(_page(prev), _page(next)))
            (entry.kind, entry.from?.position, entry.to?.position),
        ];

    test(
        'an item and a copy pasted beside it, as a paste made them before '
        '#1190, each move to their own copy on a copied page', () {
      const down = Offset(0, 80);
      final original = _agent('agent-1', const Offset(10, 10));
      final pasted = _agent('agent-1~cp1~$_occurrence', const Offset(60, 10));
      final copies = [
        _agent('agent-1~cp1~$other', pasted.position + down),
        _agent(
          'agent-1~cp1~6f1c0a52-9d3e-4b7a-8c15-2e4f6a8b0c1d',
          original.position + down,
        ),
      ];

      final there = shown([original, pasted], copies);
      final back = shown(copies, [pasted, original]);

      expect(
        there,
        unorderedEquals([
          (TransitionKind.move, original.position, original.position + down),
          (TransitionKind.move, pasted.position, pasted.position + down),
        ]),
      );
      expect(
        back,
        unorderedEquals([
          (TransitionKind.move, original.position + down, original.position),
          (TransitionKind.move, pasted.position + down, pasted.position),
        ]),
      );
    });

    test(
        'two close together, both moved the same way by more than the gap '
        'between them: each moves to its own, not the nearer to the nearer',
        () {
      const along = Offset(200, 0);
      final left = _agent('agent-1', const Offset(0, 10));
      final right = _agent('agent-1~cp1~$_occurrence', const Offset(100, 10));
      final copies = [
        _agent('agent-1~cp1~$other', left.position + along),
        _agent(
          'agent-1~cp1~6f1c0a52-9d3e-4b7a-8c15-2e4f6a8b0c1d',
          right.position + along,
        ),
      ];

      expect(
        shown([left, right], copies),
        unorderedEquals([
          (TransitionKind.move, left.position, left.position + along),
          (TransitionKind.move, right.position, right.position + along),
        ]),
      );
      expect(
        shown(copies, [right, left]),
        unorderedEquals([
          (TransitionKind.move, left.position + along, left.position),
          (TransitionKind.move, right.position + along, right.position),
        ]),
      );
    });

    test(
        'a root on one page once and on the next twice: the closer copy is '
        'paired, a guess, and the other appears', () {
      final original = _agent('agent-1', const Offset(10, 10));
      final far = _agent('agent-1~cp1~$_occurrence', const Offset(90, 90));
      final near = _agent('agent-1~cp1~$other', const Offset(50, 50));

      expect(
        shown([original], [far, near]),
        unorderedEquals([
          (TransitionKind.move, original.position, near.position),
          (TransitionKind.appear, null, far.position),
        ]),
      );
      expect(
        shown([far, near], [original]),
        unorderedEquals([
          (TransitionKind.move, near.position, original.position),
          (TransitionKind.disappear, far.position, null),
        ]),
      );
    });

    test('two on one spot and their copies on it: nothing appears or goes', () {
      const spot = Offset(10, 10);
      final first = _agent('agent-1', spot);
      final second = _agent('agent-1~cp1~$_occurrence', spot);
      final firstCopy = _agent('agent-1~cp1~$other', spot);
      final secondCopy = _agent(
        'agent-1~cp1~6f1c0a52-9d3e-4b7a-8c15-2e4f6a8b0c1d',
        spot,
      );

      final entries = TransitionPlanner.diff(
        _page([first, second]),
        _page([firstCopy, secondCopy]),
      );

      expect(
        [for (final entry in entries) entry.kind],
        [TransitionKind.none, TransitionKind.none],
      );
    });

    test('items of different kinds never pair', () {
      final agent = _agent('item', const Offset(10, 10));
      final text = PlacedText(
        id: 'item~cp1~$_occurrence',
        position: const Offset(90, 90),
      );

      final entries = TransitionPlanner.diff(_page([agent]), _page([text]));

      expect(
        entries.map((e) => e.kind),
        unorderedEquals([TransitionKind.appear, TransitionKind.disappear]),
      );
    });

    test('a player glides to its copy whether alive or dead', () {
      final alive = PlacedViewConeAgent(
        id: 'player',
        type: AgentType.jett,
        position: const Offset(10, 10),
        presetType: UtilityType.viewCone180,
        rotation: 0,
        length: 100,
      );
      final dead = PlacedAgent(
        id: 'player~cp1~$_occurrence',
        type: AgentType.jett,
        position: const Offset(90, 90),
        state: AgentState.dead,
      );

      final entries = TransitionPlanner.diff(_page([alive]), _page([dead]));

      expect(entries.single.kind, TransitionKind.move);
    });

    test('two copies of one item glide between themselves', () {
      final onPage2 = _agent('agent-1~cp1~$_occurrence', const Offset(10, 10));
      final onPage3 = _agent(
        'agent-1~cp1~1b4e28ba-2fa1-41d2-883f-0016d3cca427',
        const Offset(90, 90),
      );

      final move = TransitionPlanner.diff(
        _page([onPage2]),
        _page([onPage3]),
      ).single;

      expect(move.kind, TransitionKind.move);
      expect(move.from, onPage2);
      expect(move.to, onPage3);
    });
  });

  group('drawings between pages', () {
    Line stroke(String id, {Offset end = const Offset(100, 100)}) => Line(
          id: id,
          lineStart: const Offset(10, 10),
          lineEnd: end,
          colorValue: 0xFFFFFFFF,
          isDotted: false,
          hasArrow: false,
        );

    test('a copied stroke counts as its original', () {
      expect(
        TransitionPlanner.drawingsChanged(
          [stroke('stroke-1')],
          [stroke('stroke-1~cp1~$_occurrence')],
        ),
        isFalse,
      );
    });

    test('a copied stroke that moved, or another stroke, is a change', () {
      expect(
        TransitionPlanner.drawingsChanged(
          [stroke('stroke-1')],
          [stroke('stroke-1~cp1~$_occurrence', end: const Offset(200, 50))],
        ),
        isTrue,
      );
      expect(
        TransitionPlanner.drawingsChanged(
          [stroke('stroke-1')],
          [stroke('stroke-2')],
        ),
        isTrue,
      );
    });
  });
}
