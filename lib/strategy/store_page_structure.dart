import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/strategy/local_draft.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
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

sealed class PageChangeStopped implements PageChange {}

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

final class PageChangeRefused extends PageChange implements PageChangeStopped {
  const PageChangeRefused(this.refusal);

  final CommitRefusal refusal;
}

final class PageChangeBlocked extends PageChange implements PageChangeStopped {
  const PageChangeBlocked(this.pagePublicId, this.why);

  final String pagePublicId;
  final PageBlock why;
}

final class PageChangeNotSaved extends PageChange implements PageChangeStopped {
  const PageChangeNotSaved();
}

final class PageChangeInDoubt extends PageChange implements PageChangeStopped {
  const PageChangeInDoubt();
}

final class PageChangeNotOwned extends PageChange implements PageChangeStopped {
  const PageChangeNotOwned();
}

final class PageChangeNotMade extends PageChange implements PageChangeStopped {
  const PageChangeNotMade();
}

sealed class EveryPageChange {
  const EveryPageChange();
}

final class EveryPageSaved extends EveryPageChange {
  EveryPageSaved({
    required Map<String, RejectionReason> held,
    required Iterable<String> missed,
  })  : held = Map.unmodifiable(held),
        missed = List.unmodifiable(missed);

  final Map<String, RejectionReason> held;
  final List<String> missed;
}

final class EveryPageNotChanged extends EveryPageChange {
  const EveryPageNotChanged(this.change);

  final PageChangeStopped change;
}

typedef LivePages = List<LivePage>;

enum RestoreOffer { offered, notKnownYet, gone }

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
      _commitOne((read, _) async {
        final pages = livePagesOf(read);
        final at = pages.indexWhere((page) => page.publicId == sourcePageId);
        final revision = _strategyRevision(read);
        if (at < 0 || revision == null) return null;
        final source = pages[at];
        final PageSettings settings;
        switch (read.settings[sourcePageId]) {
          case ReadablePageSettings(settings: final readable?):
            settings = readable;
          case UnreadablePageSettings():
            return _Refuse(CopySourceUnreadable(sourcePageId));
          case ReadablePageSettings() || null:
            settings = _shownSettings(StrategySettings());
        }
        return _Commit([
          PageAddOp(
            opId: const Uuid().v4(),
            pagePublicId: newPageId,
            sortIndex: at + 1,
            expectedStrategyRevision: revision,
            name: name ?? 'Page ${at + 2}',
            isAutoNamed: name == null,
            isAttack: source.isAttack,
            settings: settings,
            copyContentFromPagePublicId: sourcePageId,
          ),
        ]);
      });

  Future<PageChange> copyOnto(
    String pageId, {
    required TargetCheck check,
    required bool Function(PageContent page) holdsIt,
    required int Function(PageContent page) lastSortIndex,
    required StrategyOp? Function(int sortIndex) op,
  }) =>
      _commitOne((read, owned) async {
        if (!livePagesOf(read).any((page) => page.publicId == pageId)) {
          return null;
        }
        final PageContent target;
        switch (await owned.readPage(pageId)) {
          case Found(:final value):
            target = value;
          case NotFound():
            return null;
          case final unread:
            return _Unsaved('the store could not read $pageId: $unread');
        }
        if (target.content is ContentNotRead) {
          return _Block(pageId, PageBlock.notLoaded);
        }
        final madeHere = _madeHereUnsent(read, pageId);
        final ({bool holds, int last}) server;
        switch (check) {
          case CheckedOnServer(
                :final life,
                :final holdsIt,
                :final lastSortIndex
              )
              when madeHere || life == createdAtOf(target.page):
            server = (holds: holdsIt, last: lastSortIndex);
          case NotAsked() || NotOnServer() when madeHere:
            server = (holds: false, last: -1);
          case CheckedOnServer() || NotAsked() || NotOnServer() || NotChecked():
            return _Block(pageId, PageBlock.notChecked);
        }
        if (server.holds || holdsIt(target)) return _Commit(const []);
        final last = lastSortIndex(target);
        return switch (op((server.last > last ? server.last : last) + 1)) {
          final made? => _Commit([made]),
          null => _Unsaved('the copy of an item onto $pageId was not an op '
              'this build sends'),
        };
      });

  static bool _madeHereUnsent(StrategyContent read, String pageId) =>
      switch (read.sync) {
        CloudStrategy(:final queue) => queue.entries.any(
            (entry) =>
                entry is PendingOp &&
                entry.op is PageAddOp &&
                (entry.op as PageAddOp).pagePublicId == pageId,
          ),
        LocalStrategy() => true,
        CloudHeld() => false,
      };

  static int lastElementSortIndex(PageContent page) => page.elements
      .whereType<LiveElement>()
      .map((row) => row.sortIndex)
      .fold(-1, (a, b) => a > b ? a : b);

  static int lastLineupSortIndex(PageContent page) => page.lineupGroups
      .whereType<LiveLineupGroup>()
      .map((row) => row.sortIndex)
      .fold(-1, (a, b) => a > b ? a : b);

  Future<PageChange> delete(
    String pageId, {
    required ContentSeen? Function(PageContent stored) asDrawn,
  }) =>
      _commitOne((read, owned) async {
        final pages = livePagesOf(read);
        final revision = _strategyRevision(read);
        if (pages.length <= 1 ||
            revision == null ||
            !pages.any((page) => page.publicId == pageId)) {
          return null;
        }
        final seen =
            switch (await owned.readPage(pageId)) {
          Found(:final value) => switch (asDrawn(value)) {
              final content? => seenPageOf(value.page, content),
              null => null,
            },
          _ => null,
        };
        return _Commit([
          PageDeleteOp(
            opId: const Uuid().v4(),
            pagePublicId: pageId,
            expectedStrategyRevision: revision,
          ),
        ], seen == null ? null : MadeChecked(pagesAsSeen: {pageId: seen}));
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

  Future<PageChange> reorder(String pageId, {required List<String> after}) =>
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
        PageChangeBlocked() ||
        PageChangeNotOwned() ||
        PageChangeNotMade() =>
          const RestoreNotSaved(PageChangeNotSavedFace()),
        PageChangeInDoubt() => const RestoreInDoubt(),
      };

  Future<RestoreOffer> restoreOfferOf(String pageId) async {
    final owned = _ref.read(storeOwnedProvider);
    if (owned == null) return RestoreOffer.notKnownYet;
    return switch (await owned.readStrategy()) {
      Found(
        value: StrategyContent(:final pages, sync: final CloudStrategy cloud),
      ) =>
        _restoreOfferIn(cloud, pages, owned.reader, pageId),
      _ => RestoreOffer.notKnownYet,
    };
  }

  static RestoreOffer _restoreOfferIn(
    CloudStrategy cloud,
    List<PageRow> drawn,
    Account reader,
    String pageId,
  ) {
    if (drawn.any((page) => page is LivePage && page.publicId == pageId)) {
      return RestoreOffer.notKnownYet;
    }
    if (offeredIn(cloud, drawn, DateTime.now())
        .any((page) => page.publicId == pageId)) {
      return RestoreOffer.offered;
    }
    final readerIsSentTheTrash = cloud.editsAs(reader);
    return _restoreRefused(cloud).contains(pageId) ||
            readerIsSentTheTrash &&
                _trashReadSinceItLeft(cloud.queue.shown, pageId)
        ? RestoreOffer.gone
        : RestoreOffer.notKnownYet;
  }

  static bool _trashReadSinceItLeft(Shown shown, String pageId) {
    final trashAt = shown.trashAt;
    final leftAt = shown.leftAt[pageId];
    return shown.trashListed is TrashKnown &&
        trashAt != null &&
        leftAt != null &&
        !trashAt.isBefore(leftAt);
  }

  static Set<String> _restoreRefused(CloudStrategy cloud) => {
        for (final entry in cloud.queue.entries)
          if ((entry, cloud.views[entry.id]?.state)
              case (
                PendingOp(op: PageRestoreOp(:final pagePublicId)),
                NeedsUser()
              ))
            pagePublicId,
      };

  Future<List<OfferedPage>?> offeredForRestore() async {
    final owned = _ref.read(storeOwnedProvider);
    if (owned == null) return null;
    final now = DateTime.now();
    return switch (await owned.readStrategy()) {
      Found(
        value: StrategyContent(:final pages, sync: final CloudStrategy cloud),
      ) =>
        offeredIn(cloud, pages, now),
      Found(value: StrategyContent(:final pages, sync: LocalStrategy())) => [
          for (final page in pages)
            if (page case ConfirmedTrashedPage(restorableUntil: final until?)
                when now.isBefore(until))
              OfferedPage(
                page.publicId,
                page.name,
                deletedAt: page.deletedAt,
                restorableUntil: until,
                deletedBy: page.deletedBy,
              ),
        ],
      _ => null,
    };
  }

  static List<OfferedPage> offeredIn(
    CloudStrategy cloud,
    List<PageRow> drawn,
    DateTime now,
  ) {
    final refused = _restoreRefused(cloud);
    final listed = [
      for (final page in trashOffered(cloud.queue.shown, drawn, now))
        if (!refused.contains(page.publicId)) page,
    ];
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
        if (page is TrashedPage &&
            !listedIds.contains(page.publicId) &&
            !refused.contains(page.publicId))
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

  Future<PageChange> renameStrategy(String name) => _commitOp(
        (read) => switch (_strategyRevision(read)) {
          final revision? => StrategyPatchOp(
              opId: const Uuid().v4(),
              expectedStrategyRevision: revision,
              name: name,
            ),
          null => null,
        },
      );

  Future<EveryPageChange> sideOfEveryPage(
    bool isAttack, {
    required String? except,
  }) =>
      _commitEvery(
        (read, _) async => _Commit([
          for (final page in livePagesOf(read))
            if (page.publicId != except && page.isAttack != isAttack)
              PagePatchOp(
                opId: const Uuid().v4(),
                pagePublicId: page.publicId,
                expectedPageRevision: page.revision,
                isAttack: isAttack,
              ),
        ]),
        lacking: (owned) async =>
            switch (await owned.readStrategy()) {
          Found(:final value) => [
              for (final page in livePagesOf(value))
                if (page.publicId != except && page.isAttack != isAttack)
                  page.publicId,
            ],
          _ => const [],
        },
      );

  Future<EveryPageChange> neutralColoursOfEveryPage(
    bool useNeutralTeamColors, {
    required String? except,
  }) =>
      _settingsOfEveryPage(
        holds: (settings) =>
            settings.useNeutralTeamColors == useNeutralTeamColors,
        changed: (base) => PageSettings.keeping(
          agentSize: base.agentSize,
          abilitySize: base.abilitySize,
          useNeutralTeamColors: useNeutralTeamColors,
          unknownFields: base.unknownFields.toJson(),
        ),
        except: except,
      );

  Future<EveryPageChange> markerSizesOfEveryPage({
    required double agentSize,
    required double abilitySize,
    required String? except,
  }) =>
      _settingsOfEveryPage(
        holds: (settings) =>
            settings.agentSize == agentSize &&
            settings.abilitySize == abilitySize,
        changed: (base) => PageSettings.keeping(
          agentSize: agentSize,
          abilitySize: abilitySize,
          useNeutralTeamColors: base.useNeutralTeamColors,
          unknownFields: base.unknownFields.toJson(),
        ),
        except: except,
      );

  Future<EveryPageChange> _settingsOfEveryPage({
    required bool Function(PageSettings settings) holds,
    required PageSettings Function(PageSettings base) changed,
    required String? except,
  }) {
    Future<SettingsOnPage?> storedOn(StoreOwned owned, String pageId) async =>
        switch (await owned.readPage(pageId)) {
          Found(value: PageContent(:final settings)) => settings,
          NotFound() || NotRead() || InUnreadableStrategy() => null,
        };
    bool has(SettingsOnPage? stored) => switch (stored) {
          SettingsStored(
            row: ReadablePageSettings(settings: final settings?),
          ) =>
            holds(settings),
          SettingsStored() || NoSettingsStored() || null => false,
        };
    return _commitEvery(
      (read, owned) async {
        final ops = <StrategyOp>[];
        for (final page in livePagesOf(read)) {
          if (page.publicId == except) continue;
          final stored = await storedOn(owned, page.publicId);
          if (has(stored)) continue;
          switch (stored) {
            case SettingsStored(
                row: ReadablePageSettings(:final settings, :final revision),
              ):
              ops.add(PageSettingsPatchOp(
                opId: const Uuid().v4(),
                pagePublicId: page.publicId,
                settings: changed(
                  settings ??
                      const PageSettings(
                        agentSize: Settings.agentSize,
                        abilitySize: Settings.abilitySize,
                        useNeutralTeamColors: false,
                      ),
                ),
                expectedPageSettingsRevision: revision,
              ));
            case SettingsStored(row: UnreadablePageSettings()):
              return _Block(page.publicId, PageBlock.unreadable);
            case NoSettingsStored() || null:
              return _Block(page.publicId, PageBlock.notLoaded);
          }
        }
        return _Commit(ops);
      },
      lacking: (owned) async =>
          switch (await owned.readStrategy()) {
        Found(:final value) => [
            for (final page in livePagesOf(value))
              if (page.publicId != except &&
                  !has(await storedOn(owned, page.publicId)))
                page.publicId,
          ],
        _ => const [],
      },
    );
  }

  Future<EveryPageChange> _commitEvery(
    Future<_Build?> Function(StrategyContent read, StoreOwned owned) made, {
    required Future<List<String>> Function(StoreOwned owned) lacking,
  }) async {
    final pageOf = <String, String>{};
    Map<String, RejectionReason> heldIn(List<ChangeAnswer> answers) => {
          for (final answer in answers)
            if (answer case ChangeHeldForUser(:final opId, :final reason))
              if (pageOf[opId] case final page?) page: reason,
        };
    final turn = await _commit((read, owned) async {
      final built = await made(read, owned);
      switch (built) {
        case _Commit(:final ops, :final made):
          pageOf
            ..clear()
            ..addAll({
              for (final op in ops)
                if (pageIdOf(op) case final page?) op.opId: page,
            });
          return _Commit(
            ops,
            made,
            (owned, answers) async {
              final held = heldIn(answers);
              return [
                for (final page in await lacking(owned))
                  if (!held.containsKey(page)) page,
              ];
            },
          );
        case _Refuse() || _Block() || _Unsaved() || null:
          return built;
      }
    });
    return switch (turn) {
      _Stopped(:final change) => EveryPageNotChanged(change),
      _Answered(:final answers, :final missed) => EveryPageSaved(
          held: heldIn(answers),
          missed: missed,
        ),
    };
  }

  static String? pageIdOf(StrategyOp op) => switch (op) {
        PagePatchOp(:final pagePublicId) ||
        PageSettingsPatchOp(:final pagePublicId) =>
          pagePublicId,
        _ => null,
      };

  Future<PageChange> _commitOp(
    StrategyOp? Function(StrategyContent read) made,
  ) =>
      _commitOne(
        (read, _) async => switch (made(read)) {
          final op? => _Commit([op]),
          null => null,
        },
      );

  Future<PageChange> _commitOne(
    Future<_Build?> Function(StrategyContent read, StoreOwned owned) build,
  ) async =>
      switch (await _commit(build)) {
        _Stopped(:final change) => change,
        _Answered(answers: [ChangeWritten()]) => const PageChangeWritten(),
        _Answered(answers: [ChangeHeldForUser(:final reason)]) =>
          PageChangeHeld(
            reason,
          ),
        _Answered() => const PageChangeAlreadyStored(),
      };

  Future<_Turn> _commit(
    Future<_Build?> Function(StrategyContent read, StoreOwned owned) build,
  ) {
    final ownership = _ref.read(storeOwnedProvider.notifier);
    final session = ownership.session;
    return ownership.inTurn(() async {
      for (var tries = 0;; tries++) {
        final owned = _ref.read(storeOwnedProvider);
        if (owned == null || ownership.session != session) {
          return const _Stopped(PageChangeNotOwned());
        }
        final read = await owned.readStrategy();
        if (ownership.session != session) {
          return const _Stopped(PageChangeNotOwned());
        }
        final StrategyContent seen;
        switch (read) {
          case Found(:final value):
            seen = value;
          case NotFound() || NotRead() || InUnreadableStrategy():
            _report('The store could not read ${owned.strategyId}: $read.');
            return const _Stopped(PageChangeNotSaved());
        }
        final built = await build(seen, owned);
        if (ownership.session != session) {
          return const _Stopped(PageChangeNotOwned());
        }
        final List<StrategyOp> ops;
        final HowMade? how;
        final _Check? check;
        switch (built) {
          case _Commit(ops: final commit, :final made, check: final checking):
            ops = commit;
            how = made;
            check = checking;
          case _Refuse(:final refusal):
            _report('The pages of ${owned.strategyId} were not changed: '
                '$refusal.');
            return _Stopped(PageChangeRefused(refusal));
          case _Block(:final pagePublicId, :final why):
            _report('The pages of ${owned.strategyId} were not changed: '
                '$pagePublicId is ${why.name}.');
            return _Stopped(PageChangeBlocked(pagePublicId, why));
          case _Unsaved(:final why):
            _report('The pages of ${owned.strategyId} were not changed: '
                '$why.');
            return const _Stopped(PageChangeNotSaved());
          case null:
            return const _Stopped(PageChangeNotMade());
        }
        final List<ChangeAnswer> answers;
        if (ops.isEmpty) {
          answers = const [];
        } else {
          final what = ops.map((op) => op.type.name).toSet().join(', ');
          final AnsweredBatch result;
          try {
            result = await owned.commitEach(ops, seen: seen, made: how);
          } catch (error) {
            _report(
              'Committing $what to ${owned.strategyId} threw: $error.',
            );
            return const _Stopped(PageChangeInDoubt());
          }
          if (ownership.session != session) {
            return const _Stopped(PageChangeNotOwned());
          }
          switch (result) {
            case Refused(
                  reason: OpRefusal(
                    refusal: Rejected(reason: RejectionReason.revisionMismatch),
                  ),
                )
                when tries == 0:
              continue;
            case Saved(value: final saved):
              answers = saved;
            case NothingToSave():
              answers = const [];
            case Refused(reason: SettingsNeedContent(:final pagePublicId)):
              _report('The store refused $what on ${owned.strategyId}: '
                  '$pagePublicId has not loaded.');
              return _Stopped(
                PageChangeBlocked(pagePublicId, PageBlock.notLoaded),
              );
            case Refused(:final reason):
              _report(
                'The store refused $what on ${owned.strategyId}: $reason.',
              );
              return _Stopped(PageChangeRefused(reason));
            case NotSaved(:final failure):
              _report(
                'The store did not save $what on ${owned.strategyId}: '
                '$failure.',
              );
              return const _Stopped(PageChangeNotSaved());
            case SaveInDoubt(:final failure):
              _report(
                'The store lost the answer to $what on '
                '${owned.strategyId}: $failure.',
              );
              return const _Stopped(PageChangeInDoubt());
          }
        }
        if (check == null) return _Answered(answers);
        final missed = await check(owned, answers);
        if (ownership.session != session) {
          return const _Stopped(PageChangeNotOwned());
        }
        if (missed.isNotEmpty && tries == 0) continue;
        if (missed.isNotEmpty) {
          _report('After saving, ${missed.join(', ')} of ${owned.strategyId} '
              'still did not have the change.');
        }
        return _Answered(answers, missed: missed);
      }
    });
  }

  void _report(String message) =>
      AppErrorReporter.reportWarning(message, source: 'store_page_structure');
}

sealed class TargetCheck {
  const TargetCheck();
}

final class CheckedOnServer extends TargetCheck {
  const CheckedOnServer({
    required this.life,
    required this.holdsIt,
    required this.lastSortIndex,
  });

  final int? life;
  final bool holdsIt;
  final int lastSortIndex;
}

final class NotAsked extends TargetCheck {
  const NotAsked();
}

final class NotOnServer extends TargetCheck {
  const NotOnServer();
}

final class NotChecked extends TargetCheck {
  const NotChecked();
}

sealed class _Build {
  const _Build();
}

typedef _Check = Future<List<String>> Function(
  StoreOwned owned,
  List<ChangeAnswer> answers,
);

final class _Commit extends _Build {
  _Commit(List<StrategyOp> ops, [this.made, this.check])
      : ops = List.unmodifiable(ops);

  final List<StrategyOp> ops;
  final HowMade? made;
  final _Check? check;
}

final class _Refuse extends _Build {
  const _Refuse(this.refusal);

  final CommitRefusal refusal;
}

final class _Block extends _Build {
  const _Block(this.pagePublicId, this.why);

  final String pagePublicId;
  final PageBlock why;
}

final class _Unsaved extends _Build {
  const _Unsaved(this.why);

  final String why;
}

sealed class _Turn {
  const _Turn();
}

final class _Answered extends _Turn {
  _Answered(List<ChangeAnswer> answers, {List<String> missed = const []})
      : answers = List.unmodifiable(answers),
        missed = List.unmodifiable(missed);

  final List<ChangeAnswer> answers;
  final List<String> missed;
}

final class _Stopped extends _Turn {
  const _Stopped(this.change);

  final PageChangeStopped change;
}

PageSettings _shownSettings(StrategySettings shown) => PageSettings(
      agentSize: shown.agentSize,
      abilitySize: shown.abilitySize,
      useNeutralTeamColors: shown.useNeutralTeamColors,
    );
