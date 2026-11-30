import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:uuid/uuid.dart';

sealed class StoreRestore {
  const StoreRestore();
}

final class PageRestored extends StoreRestore {
  const PageRestored();
}

final class PageNotRestorable extends StoreRestore {
  const PageNotRestorable();
}

final class RestoreNotSaved extends StoreRestore {
  const RestoreNotSaved(this.face);

  final StoreCommitFace face;
}

final class RestoreInDoubt extends StoreRestore {
  const RestoreInDoubt();
}

sealed class PageChange {
  const PageChange();
}

final class PageChangeWritten extends PageChange {
  const PageChangeWritten();
}

final class PageChangeAlreadyStored extends PageChange {
  const PageChangeAlreadyStored();
}

final class PageChangeHeld extends PageChange {
  const PageChangeHeld(this.reason);

  final RejectionReason reason;
}

final class PageChangeRefused extends PageChange {
  const PageChangeRefused(this.refusal);

  final CommitRefusal refusal;
}

final class PageChangeNotSaved extends PageChange {
  const PageChangeNotSaved();
}

final class PageChangeInDoubt extends PageChange {
  const PageChangeInDoubt();
}

final class PageChangeNotOwned extends PageChange {
  const PageChangeNotOwned();
}

final class PageChangeNotMade extends PageChange {
  const PageChangeNotMade();
}

typedef LivePages = List<LivePage>;

final storePageStructureProvider = Provider<StorePageStructure>(
  StorePageStructure.new,
);

class StorePageStructure {
  StorePageStructure(this._ref);

  final Ref _ref;

  static LivePages livePagesOf(StrategyContent read) =>
      read.pages.whereType<LivePage>().toList()
        ..sort(
          (a, b) => switch (a.sortIndex.compareTo(b.sortIndex)) {
            0 => a.publicId.compareTo(b.publicId),
            final order => order,
          },
        );

  static int? _strategyRevision(StrategyContent read) =>
      switch (read.strategy) {
        ReadableStrategy(:final revision) => revision,
        UnreadableStrategy() => null,
      };

  Future<PageChange> addCopy({
    required String newPageId,
    required String sourcePageId,
    required String? name,
  }) =>
      _commit((read) {
        final pages = livePagesOf(read);
        final at = pages.indexWhere((page) => page.publicId == sourcePageId);
        final revision = _strategyRevision(read);
        if (at < 0 || revision == null) return null;
        final source = pages[at];
        return PageAddOp(
          opId: const Uuid().v4(),
          pagePublicId: newPageId,
          sortIndex: at + 1,
          expectedStrategyRevision: revision,
          name: name ?? 'Page ${at + 2}',
          isAutoNamed: name == null,
          isAttack: source.isAttack,
          settings: switch (read.settings[sourcePageId]) {
            ReadablePageSettings(:final settings) => settings,
            _ => null,
          },
          copyContentFromPagePublicId: sourcePageId,
        );
      });

  Future<PageChange> delete(String pageId) => _commit((read) {
        final pages = livePagesOf(read);
        final revision = _strategyRevision(read);
        if (pages.length <= 1 ||
            revision == null ||
            !pages.any((page) => page.publicId == pageId)) {
          return null;
        }
        return PageDeleteOp(
          opId: const Uuid().v4(),
          pagePublicId: pageId,
          expectedStrategyRevision: revision,
        );
      });

  Future<PageChange> rename(String pageId, String name) => _commit((read) {
        final page = livePagesOf(
          read,
        ).where((page) => page.publicId == pageId).firstOrNull;
        if (page == null) return null;
        return PagePatchOp(
          opId: const Uuid().v4(),
          pagePublicId: pageId,
          expectedPageRevision: page.revision,
          name: name,
          isAutoNamed: false,
        );
      });

  Future<PageChange> reorder(String pageId, int toIndex) => _commit((read) {
        final pages = livePagesOf(read);
        final revision = _strategyRevision(read);
        if (revision == null || !pages.any((page) => page.publicId == pageId)) {
          return null;
        }
        return PageReorderOp(
          opId: const Uuid().v4(),
          pagePublicId: pageId,
          sortIndex: toIndex.clamp(0, pages.length - 1),
          expectedStrategyRevision: revision,
        );
      });

  Future<StoreRestore> restorePage(
    String pageId,
  ) async =>
      switch (await _commit(
        (_) => PageRestoreOp(opId: const Uuid().v4(), pagePublicId: pageId),
      )) {
        PageChangeWritten() ||
        PageChangeAlreadyStored() =>
          const PageRestored(),
        PageChangeRefused(refusal: RestoreNotTaken()) =>
          const PageNotRestorable(),
        PageChangeRefused(:final refusal) => RestoreNotSaved(
            pageChangeFaceOf(refusal, nameOf: (id) => id),
          ),
        PageChangeHeld(:final reason) => RestoreNotSaved(faceOfHeld(reason)),
        PageChangeNotSaved() ||
        PageChangeNotOwned() ||
        PageChangeNotMade() =>
          const RestoreNotSaved(PageChangeNotSavedFace()),
        PageChangeInDoubt() => const RestoreInDoubt(),
      };

  Future<List<ConfirmedTrashedPage>?> trash() async {
    final owned = _ref.read(storeOwnedProvider);
    if (owned == null) return null;
    return switch (await owned.store.readStrategy(owned.strategyId)) {
      Found(
        value: StrategyContent(:final pages, sync: final CloudStrategy cloud),
      ) =>
        trashOffered(cloud.queue.shown, pages, DateTime.now()),
      _ => null,
    };
  }

  Future<PageChange> _commit(StrategyOp? Function(StrategyContent read) made) {
    final ownership = _ref.read(storeOwnedProvider.notifier);
    final session = ownership.session;
    return ownership.inTurn(() async {
      for (var tries = 0;; tries++) {
        final owned = _ref.read(storeOwnedProvider);
        if (owned == null || ownership.session != session) {
          return const PageChangeNotOwned();
        }
        final read = await owned.store.readStrategy(owned.strategyId);
        if (ownership.session != session) return const PageChangeNotOwned();
        final StrategyContent seen;
        switch (read) {
          case Found(:final value):
            seen = value;
          case NotFound() || NotRead() || InUnreadableStrategy():
            _report('The store could not read ${owned.strategyId}: $read.');
            return const PageChangeNotSaved();
        }
        final op = made(seen);
        if (op == null) return const PageChangeNotMade();
        final AnsweredBatch result;
        try {
          result = await owned.store.commitEachAs(
            owned.reader,
            owned.strategyId,
            [op],
            seen: seen,
          );
        } catch (error) {
          _report(
            'Committing ${op.type.name} to ${owned.strategyId} threw: '
            '$error.',
          );
          return const PageChangeInDoubt();
        }
        if (ownership.session != session) return const PageChangeNotOwned();
        switch (result) {
          case Refused(
                reason: OpRefusal(
                  refusal: Rejected(reason: RejectionReason.revisionMismatch),
                ),
              )
              when tries == 0:
            continue;
          case Saved(value: [ChangeWritten()]):
            return const PageChangeWritten();
          case Saved(value: [ChangeHeldForUser(:final reason)]):
            return PageChangeHeld(reason);
          case Saved() || NothingToSave():
            return const PageChangeAlreadyStored();
          case Refused(:final reason):
            _report(
              'The store refused ${op.type.name} on '
              '${owned.strategyId}: $reason.',
            );
            return PageChangeRefused(reason);
          case NotSaved(:final failure):
            _report(
              'The store did not save ${op.type.name} on '
              '${owned.strategyId}: $failure.',
            );
            return const PageChangeNotSaved();
          case SaveInDoubt(:final failure):
            _report(
              'The store lost the answer to ${op.type.name} on '
              '${owned.strategyId}: $failure.',
            );
            return const PageChangeInDoubt();
        }
      }
    });
  }

  void _report(String message) =>
      AppErrorReporter.reportWarning(message, source: 'store_page_structure');
}
