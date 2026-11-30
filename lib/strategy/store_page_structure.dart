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

final class OfferedPage {
  const OfferedPage(
    this.publicId,
    this.name, {
    required this.deletedAt,
    required this.restorableUntil,
    required this.deletedBy,
  });

  final String publicId;
  final String name;
  final DateTime? deletedAt;
  final DateTime? restorableUntil;
  final PageDeleter deletedBy;
}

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
      _commitOp((read) {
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

  Future<PageChange> delete(
    String pageId, {
    required ContentSeen? Function(PageContent stored) asDrawn,
  }) =>
      _commit((read, owned) async {
        final pages = livePagesOf(read);
        final revision = _strategyRevision(read);
        if (pages.length <= 1 ||
            revision == null ||
            !pages.any((page) => page.publicId == pageId)) {
          return null;
        }
        final seen =
            switch (await owned.store.readPage(owned.strategyId, pageId)) {
          Found(:final value) => switch (asDrawn(value)) {
              final content? => seenPageOf(value.page, content),
              null => null,
            },
          _ => null,
        };
        return (
          op: PageDeleteOp(
            opId: const Uuid().v4(),
            pagePublicId: pageId,
            expectedStrategyRevision: revision,
          ),
          made: seen == null ? null : MadeChecked(pagesAsSeen: {pageId: seen}),
        );
      });

  Future<PageChange> rename(String pageId, String name) => _commitOp((read) {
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

  Future<PageChange> reorder(
    String pageId, {
    required List<String> after,
  }) =>
      _commitOp((read) {
        final pages = livePagesOf(read);
        final revision = _strategyRevision(read);
        if (revision == null || !pages.any((page) => page.publicId == pageId)) {
          return null;
        }
        final others = [
          for (final page in pages)
            if (page.publicId != pageId) page.publicId,
        ];
        final anchor = after.where(others.contains).firstOrNull;
        return PageReorderOp(
          opId: const Uuid().v4(),
          pagePublicId: pageId,
          sortIndex: anchor == null ? 0 : others.indexOf(anchor) + 1,
          expectedStrategyRevision: revision,
        );
      });

  Future<StoreRestore> restorePage(
    String pageId,
  ) async =>
      switch (await _commitOp(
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

  Future<List<OfferedPage>?> offeredForRestore() async {
    final owned = _ref.read(storeOwnedProvider);
    if (owned == null) return null;
    final now = DateTime.now();
    return switch (await owned.store.readStrategy(owned.strategyId)) {
      Found(
        value: StrategyContent(:final pages, sync: final CloudStrategy cloud),
      ) =>
        offeredIn(cloud, pages, now),
      _ => null,
    };
  }

  static List<OfferedPage> offeredIn(
    CloudStrategy cloud,
    List<PageRow> drawn,
    DateTime now,
  ) {
    final listed = trashOffered(cloud.queue.shown, drawn, now);
    final listedIds = {for (final page in listed) page.publicId};
    return [
      for (final page in listed)
        OfferedPage(
          page.publicId,
          page.name,
          deletedAt: page.deletedAt,
          restorableUntil: page.restorableUntil,
          deletedBy: page.deletedBy,
        ),
      for (final page in drawn)
        if (page is TrashedPage && !listedIds.contains(page.publicId))
          OfferedPage(
            page.publicId,
            page.name,
            deletedAt: switch (page) {
              ConfirmedTrashedPage(:final deletedAt) => deletedAt,
              PendingTrashedPage() => null,
            },
            restorableUntil: switch (page) {
              ConfirmedTrashedPage(:final restorableUntil) => restorableUntil,
              PendingTrashedPage() => null,
            },
            deletedBy: switch (page) {
              ConfirmedTrashedPage(:final deletedBy) => deletedBy,
              PendingTrashedPage() => const DeletedByYou(),
            },
          ),
    ];
  }

  Future<PageChange> _commitOp(
          StrategyOp? Function(StrategyContent read) made) =>
      _commit((read, _) async => switch (made(read)) {
            final op? => (op: op, made: null),
            null => null,
          });

  Future<PageChange> _commit(
    Future<({StrategyOp op, HowMade? made})?> Function(
      StrategyContent read,
      StoreOwned owned,
    ) build,
  ) {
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
        final made = await build(seen, owned);
        if (ownership.session != session) return const PageChangeNotOwned();
        if (made == null) return const PageChangeNotMade();
        final op = made.op;
        final AnsweredBatch result;
        try {
          result = await owned.store.commitEachAs(
            owned.reader,
            owned.strategyId,
            [op],
            seen: seen,
            made: made.made,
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
