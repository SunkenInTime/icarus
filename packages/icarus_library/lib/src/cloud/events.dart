import 'package:collection/collection.dart';

import '../ops.dart';
import '../outcome.dart';
import '../rows.dart';
import 'pending.dart';
import 'pictures.dart';
import 'version.dart';

sealed class QueueEvent {
  const QueueEvent();
}

final class UserEdited extends QueueEvent {
  const UserEdited(
    this.edit, {
    this.madeOn,
    this.madeAs = MadeAs.unmarked,
    this.conflict,
  });

  final Edit edit;
  final int? madeOn;
  final MadeAs madeAs;
  final RejectionReason? conflict;
}

sealed class HowMade {
  HowMade({
    Map<String, SeenPage> pagesAsSeen = const {},
    Map<RowKey, int> drawnLives = const {},
  }) : pagesAsSeen = Map.unmodifiable(pagesAsSeen),
       drawnLives = Map.unmodifiable(drawnLives);

  final Map<String, SeenPage> pagesAsSeen;
  final Map<RowKey, int> drawnLives;
}

final class MadeLive extends HowMade {
  MadeLive(this.session, {super.pagesAsSeen, super.drawnLives});

  final int session;
}

final class MadeChecked extends HowMade {
  MadeChecked({super.pagesAsSeen, super.drawnLives});
}

final class MadeByAnOlderBuild extends HowMade {
  MadeByAnOlderBuild({
    super.pagesAsSeen,
    Map<String, SentByAnOlderBuild> sent = const {},
  }) : sent = Map.unmodifiable(sent);

  final Map<String, SentByAnOlderBuild> sent;
}

MadeAs madeAsIn(int session, HowMade? made) => switch (made) {
  null => MadeAs.unmarked,
  MadeLive(session: final drawn) when drawn == session => MadeAs.live,
  MadeLive() || MadeChecked() || MadeByAnOlderBuild() => MadeAs.checked,
};

sealed class Edit {
  const Edit();

  StrategyOp get op;

  Scope get scope;

  Authored get authored;
}

final class PlainEdit extends Edit {
  const PlainEdit._(this.op, this.scope, this.authored);

  @override
  final StrategyOp op;
  @override
  final Scope scope;
  @override
  final Authored authored;
}

final class PageDeleteEdit extends Edit {
  const PageDeleteEdit(this.op, this.seen, this.authored);

  @override
  final PageDeleteOp op;
  final SeenPage seen;
  @override
  final Authored authored;

  @override
  Scope get scope => OnPage(op.pagePublicId);
}

sealed class EditMaking {
  const EditMaking();
}

final class EditMade extends EditMaking {
  const EditMade(this.edit);

  final PlainEdit edit;
}

final class NeedsRowPage extends EditMaking {
  const NeedsRowPage(this.op);

  final StrategyOp op;
}

final class NeedsFieldBase extends EditMaking {
  const NeedsFieldBase(this.op);

  final StrategyOp op;
}

final class CopyMustBeExpanded extends EditMaking {
  const CopyMustBeExpanded(this.op);

  final PageAddOp op;
}

final class NeedsPageDeleteEdit extends EditMaking {
  const NeedsPageDeleteEdit(this.op);

  final PageDeleteOp op;
}

EditMaking editOf(
  StrategyOp op, {
  required Authored authored,
  String? rowPage,
}) => switch ((op, rowPage)) {
  (
    ElementPatchOp(merge: FieldMerge(base: null)) ||
        LineupGroupPatchOp(merge: FieldMerge(base: null)),
    _,
  ) =>
    NeedsFieldBase(op),
  (final PageAddOp copy && PageAddOp(copyContentFromPagePublicId: _?), _) =>
    CopyMustBeExpanded(copy),
  (StrategyPatchOp(), _) => EditMade(
    PlainEdit._(op, const StrategyWide(), authored),
  ),
  (final PageDeleteOp delete, _) => NeedsPageDeleteEdit(delete),
  (
    PageAddOp(:final pagePublicId) ||
        PagePatchOp(:final pagePublicId) ||
        PageReorderOp(:final pagePublicId) ||
        PageRestoreOp(:final pagePublicId) ||
        PageSettingsPatchOp(:final pagePublicId) ||
        ElementAddOp(:final pagePublicId) ||
        ElementDeleteOp(:final pagePublicId) ||
        ElementReorderOp(:final pagePublicId) ||
        LineupGroupAddOp(:final pagePublicId) ||
        LineupGroupDeleteOp(:final pagePublicId) ||
        LineupGroupReorderOp(:final pagePublicId),
    _,
  ) =>
    EditMade(PlainEdit._(op, OnPage(pagePublicId), authored)),
  (
    ElementPatchOp(pagePublicId: final to) ||
        LineupGroupPatchOp(pagePublicId: final to),
    final from?,
  ) =>
    EditMade(
      PlainEdit._(
        op,
        to == null || to == from ? OnPage(from) : Moving(from: from, to: to),
        authored,
      ),
    ),
  (ElementPatchOp() || LineupGroupPatchOp(), null) => NeedsRowPage(op),
};

Edit editOfAnotherLife(StrategyOp op) => PlainEdit._(op, switch (op) {
  StrategyPatchOp() => const StrategyWide(),
  PageAddOp(:final pagePublicId) ||
  PagePatchOp(:final pagePublicId) ||
  PageReorderOp(:final pagePublicId) ||
  PageSettingsPatchOp(:final pagePublicId) ||
  PageDeleteOp(:final pagePublicId) ||
  PageRestoreOp(:final pagePublicId) ||
  ElementAddOp(:final pagePublicId) ||
  ElementDeleteOp(:final pagePublicId) ||
  ElementReorderOp(:final pagePublicId) ||
  LineupGroupAddOp(:final pagePublicId) ||
  LineupGroupDeleteOp(:final pagePublicId) ||
  LineupGroupReorderOp(:final pagePublicId) => OnPage(pagePublicId),
  ElementPatchOp(pagePublicId: final page?) ||
  LineupGroupPatchOp(pagePublicId: final page?) => OnPage(page),
  ElementPatchOp(pagePublicId: null) ||
  LineupGroupPatchOp(pagePublicId: null) => const StrategyWide(),
}, const AuthoredNoRow());

final class SentByAnOlderBuild extends QueueEvent {
  const SentByAnOlderBuild(
    this.opId, {
    required this.clientId,
    required this.at,
  });

  final String opId;
  final String clientId;
  final DateTime at;
}

final class BatchClaimed extends QueueEvent {
  BatchClaimed({
    required this.clientId,
    required List<String> opIds,
    required this.at,
    this.elapsed,
  }) : opIds = List.unmodifiable(opIds);

  final String clientId;
  final List<String> opIds;
  final DateTime at;
  final Duration Function()? elapsed;
}

final class ServerTimeHeld extends QueueEvent {
  const ServerTimeHeld(
    this.serverTime, {
    required this.at,
    required this.session,
    required this.point,
  });

  final int serverTime;
  final Duration at;
  final int session;
  final ResultPoint point;
}

final class ClaimReleased extends QueueEvent {
  const ClaimReleased(this.attempt);

  final int attempt;
}

final class Generation {
  const Generation({required this.client, required this.connection});

  final int client;
  final int connection;

  bool isBefore(Generation other) =>
      client < other.client ||
      (client == other.client && connection < other.connection);

  @override
  bool operator ==(Object other) =>
      other is Generation &&
      other.client == client &&
      other.connection == connection;

  @override
  int get hashCode => Object.hash(client, connection);

  @override
  String toString() => 'client $client, connection $connection';
}

final class ResultPoint {
  const ResultPoint({
    required this.client,
    required this.connection,
    required this.snapshot,
    this.serverTime,
  });

  final int client;
  final int connection;
  final int snapshot;
  final int? serverTime;

  Generation get generation =>
      Generation(client: client, connection: connection);

  @override
  bool operator ==(Object other) =>
      other is ResultPoint &&
      other.client == client &&
      other.connection == connection &&
      other.snapshot == snapshot &&
      other.serverTime == serverTime;

  @override
  int get hashCode => Object.hash(client, connection, snapshot, serverTime);

  @override
  String toString() =>
      'client $client, connection $connection, snapshot $snapshot'
      '${serverTime == null ? '' : ', time $serverTime'}';
}

final class OpAnswered extends QueueEvent {
  const OpAnswered(this.attempt, this.answer, {required this.point});

  final int attempt;
  final OpAnswer answer;
  final ResultPoint point;
}

final class TransportFailed extends QueueEvent {
  const TransportFailed(this.attempt, this.failure, {required this.at});

  final int attempt;
  final TransportFailure failure;
  final DateTime at;
}

final class BatchRefused extends QueueEvent {
  const BatchRefused(
    this.attempt,
    this.refusal, {
    required this.point,
    this.at,
    this.currentLife,
  });

  final int attempt;
  final BatchRefusal refusal;
  final ResultPoint point;
  final DateTime? at;
  final int? currentLife;
}

final class AppRestarted extends QueueEvent {
  const AppRestarted({required this.build});

  final String build;
}

final class ConnectionLost extends QueueEvent {
  const ConnectionLost();
}

final class ConnectionReturned extends QueueEvent {
  const ConnectionReturned(this.generation);

  final Generation generation;
}

final class AccountChanged extends QueueEvent {
  const AccountChanged();
}

final class EditAccessConfirmed extends QueueEvent {
  const EditAccessConfirmed({
    required this.afterAttempt,
    required this.session,
    required this.point,
  });

  final int afterAttempt;
  final int session;
  final ResultPoint point;
}

sealed class UserAction extends QueueEvent {
  const UserAction(this.opId);

  final String opId;
}

final class UserRetried extends UserAction {
  const UserRetried(super.opId);
}

final class UserKeptMine extends UserAction {
  const UserKeptMine(
    super.opId,
    this.replacement, {
    required this.authored,
    required this.shownVersion,
  });

  final StrategyOp replacement;
  final Authored authored;
  final Version? shownVersion;
}

final class UserUsedCloud extends UserAction {
  const UserUsedCloud(super.opId);
}

final class UserDeletedAnyway extends UserAction {
  const UserDeletedAnyway(super.opId);
}

final class UserDiscarded extends UserAction {
  const UserDiscarded(super.opId);
}

final class UserDiscardedReplaced extends QueueEvent {
  const UserDiscardedReplaced();
}

final class ResultRefused extends QueueEvent {
  const ResultRefused({
    required this.page,
    required this.problem,
    required this.session,
    required this.point,
  });

  final String? page;
  final String problem;
  final int session;
  final ResultPoint point;
}

final class StampedRead<T extends ArrivedBase> {
  const StampedRead(this.base, this.point);

  final T base;
  final ResultPoint point;
}

final class BaseArrived extends QueueEvent {
  const BaseArrived(this.base, {required this.session, required this.point});

  final ArrivedBase base;
  final int session;
  final ResultPoint point;
}

final class EditOfAnotherLife extends QueueEvent {
  const EditOfAnotherLife(this.edit, {required this.madeOn});

  final Edit edit;
  final int? madeOn;
}

final class ReadRefusedForUpgrade extends QueueEvent {
  const ReadRefusedForUpgrade({
    required this.build,
    required this.session,
    required this.point,
  });

  final String build;
  final int session;
  final ResultPoint point;
}

final class ReadRefusedForAccess extends QueueEvent {
  const ReadRefusedForAccess({required this.session, required this.point});

  final int session;
  final ResultPoint point;
}

enum SignInRefusal { unauthenticated, accountMismatch }

final class ReadRefusedForSignIn extends QueueEvent {
  const ReadRefusedForSignIn(
    this.refusal, {
    required this.session,
    required this.point,
  });

  final SignInRefusal refusal;
  final int session;
  final ResultPoint point;
}

final class BatchAccountMismatch extends QueueEvent {
  const BatchAccountMismatch(this.attempt, {required this.point});

  final int attempt;
  final ResultPoint point;
}

sealed class OpAnswer {
  const OpAnswer(this.opId);

  final String opId;
}

final class AppliedAnswer extends OpAnswer {
  const AppliedAnswer(super.opId, {required this.revision, required this.life});

  final int revision;
  final int life;
}

final class NoopAnswer extends OpAnswer {
  const NoopAnswer(
    super.opId, {
    required this.revision,
    required this.replay,
    required this.life,
  });

  final int revision;
  final NoopReplay replay;
  final int life;
}

final class AnswerWithoutLife extends OpAnswer {
  const AnswerWithoutLife(super.opId, {required this.revision, this.replay});

  final int? revision;
  final NoopReplay? replay;
}

enum NoopReplay { appliedWhenFirstReceived, notApplied }

final class NoopWithoutRevision extends OpAnswer {
  const NoopWithoutRevision(super.opId);
}

final class RejectedAnswer extends OpAnswer {
  const RejectedAnswer(super.opId, this.reason, this.current);

  final RejectionReason reason;
  final ServerCopy current;
}

final class FailedAnswer extends OpAnswer {
  const FailedAnswer(super.opId, this.code, this.message);

  final ServerFailure code;
  final String message;
}

sealed class ArrivedBase {
  const ArrivedBase();
}

sealed class TrashListed {
  const TrashListed();

  List<ConfirmedTrashedPage> get entries => switch (this) {
    TrashKnown(:final pages) => pages,
    TrashNotKnown() || TrashUnreadable() => const [],
  };
}

final class TrashNotKnown extends TrashListed {
  const TrashNotKnown();

  @override
  bool operator ==(Object other) => other is TrashNotKnown;

  @override
  int get hashCode => (TrashNotKnown).hashCode;

  @override
  String toString() => 'trash not known';
}

final class TrashKnown extends TrashListed {
  TrashKnown(Iterable<ConfirmedTrashedPage> pages)
    : pages = List.unmodifiable(pages);

  final List<ConfirmedTrashedPage> pages;

  @override
  bool operator ==(Object other) =>
      other is TrashKnown &&
      const ListEquality<ConfirmedTrashedPage>().equals(other.pages, pages);

  @override
  int get hashCode => Object.hashAll(pages);

  @override
  String toString() => 'trash $pages';
}

final class TrashUnreadable extends TrashListed {
  const TrashUnreadable(this.problem);

  final String problem;

  @override
  bool operator ==(Object other) =>
      other is TrashUnreadable && other.problem == problem;

  @override
  int get hashCode => Object.hash(TrashUnreadable, problem);

  @override
  String toString() => 'trash unreadable: $problem';
}

final class HeaderRead extends ArrivedBase {
  HeaderRead({
    required this.strategy,
    required List<PageRow> pages,
    required List<PageSettingsRow> settings,
    this.role = const RoleUnknown(),
    this.trash = const TrashNotKnown(),
  }) : pages = List.unmodifiable(pages),
       settings = List.unmodifiable(settings);

  final StrategyRow strategy;
  final List<PageRow> pages;
  final List<PageSettingsRow> settings;
  final StrategyRole role;
  final TrashListed trash;
}

final class PageRead extends ArrivedBase {
  PageRead({
    required this.page,
    required List<ElementRow> elements,
    required List<LineupGroupRow> lineupGroups,
    Map<String, PictureAsset> pictures = const {},
    this.rowAwaitsList = false,
  }) : elements = List.unmodifiable(elements),
       lineupGroups = List.unmodifiable(lineupGroups),
       pictures = Map.unmodifiable(pictures);

  PageRead contentOnly() => PageRead(
    page: page,
    elements: elements,
    lineupGroups: lineupGroups,
    pictures: pictures,
    rowAwaitsList: true,
  );

  final bool rowAwaitsList;
  final PageRow page;
  final List<ElementRow> elements;
  final List<LineupGroupRow> lineupGroups;
  final Map<String, PictureAsset> pictures;
}

final class PageGone extends ArrivedBase {
  const PageGone(this.pagePublicId);

  final String pagePublicId;
}

final class StrategyGone extends ArrivedBase {
  const StrategyGone();
}

bool scopeFits(StrategyOp op, Scope scope) => switch (editOf(
  op,
  authored: const AuthoredNoRow(),
  rowPage: switch (scope) {
    OnPage(:final pagePublicId) => pagePublicId,
    Moving(:final from) => from,
    StrategyWide() => null,
  },
)) {
  EditMade(:final edit) => edit.scope == scope,
  NeedsPageDeleteEdit(:final op) => scope == OnPage(op.pagePublicId),
  NeedsRowPage() || NeedsFieldBase() || CopyMustBeExpanded() => false,
};
