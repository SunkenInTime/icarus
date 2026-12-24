import 'dart:collection';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/bounding_box.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/strategy/cloud_page_rows.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';

const _strategyId = 'strategy';
const _pageId = 'page';
final _made = DateTime.utc(2026);

final class _CountsReads extends MapView<String, dynamic> {
  _CountsReads(super.payload);

  var reads = 0;

  @override
  dynamic operator [](Object? key) {
    if (key == 'data') reads++;
    return super[key];
  }
}

final class _Drawn extends RemoteEditorSnapshotNotifier {
  @override
  Future<RemoteEditorSnapshot?> build() async => null;

  void show(RemoteEditorSnapshot snapshot) => state = AsyncData(snapshot);
}

RemoteElement _row(Object item, int sortIndex, {int revision = 1}) {
  final envelope = localEnvelopeOf(item);
  return RemoteElement(
    publicId: envelope.publicId,
    strategyPublicId: _strategyId,
    pagePublicId: _pageId,
    elementType: envelope.kind.name,
    payload: _CountsReads(cloudElementPayload(
      kind: envelope.kind.name,
      data: envelope.payload,
    )),
    sortIndex: sortIndex,
    revision: revision,
    deleted: false,
  );
}

PlacedAgent _agent(double x) =>
    PlacedAgent(id: 'agent', type: AgentType.jett, position: Offset(x, 2));

List<Object> _items() => [
      _agent(1),
      PlacedAbility(
        id: 'ability',
        data: AgentData.agents[AgentType.harbor]!.abilities[1],
        position: const Offset(1, 2),
        wallPath: const [Offset(1, 2), Offset(3, 4)],
      ),
      FreeDrawing(
        id: 'stroke',
        colorValue: 0xFF112233,
        listOfPoints: const [Offset(1, 2), Offset(3, 4)],
        boundingBox:
            BoundingBox(min: const Offset(1, 2), max: const Offset(3, 4)),
        isDotted: false,
        hasArrow: false,
      ),
      PlacedText(id: 'text', position: const Offset(1, 2))..text = 'smoke',
      PlacedImage(
        id: 'image',
        position: const Offset(1, 2),
        aspectRatio: 1,
        scale: 100,
        fileExtension: '.png',
      ),
      PlacedUtility(
        id: 'utility',
        type: UtilityType.customRectangle,
        position: const Offset(1, 2),
      ),
    ];

String _written(StrategyEditorPageData page) => jsonEncode([
      for (final item in [
        ...page.agents,
        ...page.abilities,
        ...page.drawings,
        ...page.texts,
        ...page.images,
        ...page.utilities,
      ])
        localEnvelopeOf(item).payload,
    ]);

void main() {
  late ProviderContainer container;
  late StrategyEditorPageData Function(List<RemoteElement> rows) shown;

  setUp(() async {
    container = ProviderContainer(
      overrides: [remoteEditorSnapshotProvider.overrideWith(_Drawn.new)],
    );
    addTearDown(container.dispose);
    await container.read(remoteEditorSnapshotProvider.future);
    final source = Provider((ref) => CloudStrategyPageSource(
          ref,
          strategyId: _strategyId,
          activePageId: () => _pageId,
        ));
    final page = RemotePage(
      publicId: _pageId,
      strategyPublicId: _strategyId,
      name: 'Page 1',
      sortIndex: 0,
      isAttack: true,
      revision: 1,
      createdAt: _made,
      updatedAt: _made,
    );
    shown = (rows) {
      (container.read(remoteEditorSnapshotProvider.notifier) as _Drawn).show(
        RemoteEditorSnapshot(
          shell: RemoteStrategyShell(
            header: RemoteStrategyHeader(
              publicId: _strategyId,
              name: 'Strategy',
              mapData: 'ascent',
              revision: 1,
              createdAt: _made,
              updatedAt: _made,
            ),
            pages: [page],
          ),
          activePage: RemotePageSnapshot(
            page: page,
            content: RemotePageContent(
              revision: 1,
              createdAt: _made,
              updatedAt: _made,
            ),
            elements: rows,
            lineups: const [],
            assetsById: const {},
          ),
        ),
      );
      return container.read(source).shownPageData(_pageId);
    };
  });

  test('a teammate\'s change to one item reads that item and no other', () {
    final rows = [
      for (final (index, item) in _items().indexed) _row(item, index),
    ];
    int reads() => [
          for (final row in rows) (row.payload as _CountsReads).reads,
        ].fold(0, (sum, reads) => sum + reads);
    shown(rows);
    final before = reads();

    final moved = _row(_agent(50), 0, revision: 2);
    final page = shown([moved, ...rows.skip(1)]);

    expect(page.agents.single.position, const Offset(50, 2));
    expect(page.abilities, hasLength(1));
    expect(page.drawings, hasLength(1));
    expect(reads(), before);
  });

  test('changing an item on the canvas does not change the next read of it',
      () {
    final rows = [
      for (final (index, item) in _items().indexed) _row(item, index),
    ];
    final first = shown(rows);
    final asSaved = _written(first);

    for (final item in <PlacedWidget>[
      ...first.agents,
      ...first.abilities,
      ...first.texts,
      ...first.images,
      ...first.utilities,
    ]) {
      item
        ..updatePosition(const Offset(900, 900))
        ..isDeleted = true;
    }
    first.abilities.single
      ..wallPath!.add(const Offset(9, 9))
      ..armLengthsMeters[0] = 1;
    (first.drawings.single as FreeDrawing)
      ..appendPoint(const Offset(9, 9))
      ..boundingBox = null;

    expect(_written(shown(rows)), asSaved);
  });
}
