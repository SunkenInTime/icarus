import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_cloud_migration.dart';
import 'package:icarus/strategy/store_page_structure.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:uuid/uuid.dart';

final class CaptureNotWritten implements Exception {
  const CaptureNotWritten(this.why);

  final String why;

  @override
  String toString() => 'The captured page was not saved: $why';
}

final class _CopiesOfReplayIds extends MovedItemIds {
  @override
  String cloudIdFor(String localId) => newStorableCopyId(localId);
}

Future<int?> appendCapturedPage(
  LibraryStore store,
  String strategyId,
  StrategyPage page,
) async {
  final items = <StrategyOp>[];
  appendMovedPageOps(
    items,
    page,
    cloudPageId: page.id,
    ids: _CopiesOfReplayIds(),
  );
  int? pages;
  for (final draft in [false, if (store.hasDraft(strategyId)) true]) {
    final StrategyContent read;
    switch (await store.readStrategy(strategyId, draft: draft)) {
      case Found(:final value):
        read = value;
      case NotFound():
        if (draft) continue;
        return null;
      case final notRead:
        throw CaptureNotWritten('${draft ? 'its draft' : 'it'} $notRead');
    }
    final header = read.strategy;
    if (header is! ReadableStrategy) {
      throw CaptureNotWritten('the strategy cannot be read');
    }
    final live = StorePageStructure.livePagesOf(read);
    final saved = await const LocalLibrary().commitFromOutsideAnEditor(
      strategyId,
      [
        PageAddOp(
          opId: const Uuid().v4(),
          pagePublicId: page.id,
          name: page.name,
          isAutoNamed: false,
          isAttack: page.isAttack,
          settings: decodePageSettings(page.settings.toJson()),
          sortIndex: live.isEmpty ? 0 : live.last.sortIndex + 1,
          expectedStrategyRevision: header.revision,
        ),
        ...items,
      ],
      draft: draft,
    );
    if (saved is! Saved) {
      throw CaptureNotWritten('${draft ? 'to its draft' : ''} $saved'.trim());
    }
    if (!draft) pages = live.length + 1;
  }
  return pages;
}
