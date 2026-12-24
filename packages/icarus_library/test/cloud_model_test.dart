import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/op_facts.dart';
import 'package:icarus_library/src/cloud/visible.dart'
    show contentKnown, restoringFrom, trashOffered;
import 'package:icarus_library/stamp_source.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_support.dart';
import 'seed_lanes.dart';
import 'support.dart';

final reached = <String, int>{};

String? subjectOf(ArrivedBase base) => switch (base) {
  HeaderRead() || StrategyGone() => null,
  PageRead(:final page) => page.publicId,
  PageGone(:final pagePublicId) => pagePublicId,
};

ResultPoint? pointOf(QueueEvent event) => switch (event) {
  BaseArrived(:final point) ||
  ResultRefused(:final point) ||
  OpAnswered(:final point) ||
  BatchRefused(:final point) ||
  ServerTimeHeld(:final point) ||
  EditAccessConfirmed(:final point) ||
  ReadRefusedForUpgrade(:final point) ||
  ReadRefusedForSignIn(:final point) ||
  ReadRefusedForAccess(:final point) ||
  BatchAccountMismatch(:final point) => point,
  _ => null,
};

int? labelOf(QueueEvent event) => switch (event) {
  BaseArrived(:final session) ||
  ResultRefused(:final session) ||
  ServerTimeHeld(:final session) ||
  EditAccessConfirmed(:final session) ||
  ReadRefusedForUpgrade(:final session) ||
  ReadRefusedForSignIn(:final session) ||
  ReadRefusedForAccess(:final session) => session,
  _ => null,
};

void count(String what, [int by = 1]) =>
    reached[what] = (reached[what] ?? 0) + by;

final class Model {
  Model(this.seed, {required this.teammates, required this.folding})
    : random = Random(seed),
      replacing = Random(seed * 7919 + 1),
      lateness = Random(seed * 104729 + 3),
      making = Random(seed * 15485863 + 5),
      widening = Random(seed * 49979687 + 11),
      forbidding = Random(seed * 86028121 + 13) {
    skew = Duration(milliseconds: random.nextInt(180001) - 90000);
  }

  final int seed;
  final bool teammates;
  final bool folding;
  final Random random;
  final Random widening;
  String? movedJustNow;
  String? draggedJustNow;
  final Random replacing;
  final Random lateness;
  final Random making;
  final Random forbidding;
  final readsInFlight = <(QueueEvent, String)>[];
  late final StampSource stamps;
  Generation? heldGeneration;
  int sessionNumber = 0;
  int labelsFrom = 0;
  bool lastAdmitted = false;
  int probes = 0;
  final mirrorTaken = <String?, ResultOrder>{};
  final mirrorRefused = <String?, ResultOrder>{};
  ResultOrder? mirrorFence;
  final delivered = <String?, Set<ResultOrder>>{};
  final gone = Object();

  void begin() {
    stamps = StampSource(
      Random(seed * 524287 + 11),
      from: const ResultPoint(client: 1, connection: 1, snapshot: 0),
      now: () => serverNow * 1000000,
    );
    client.queue = CloudQueue.start(build: client.queue.session.build);
    sessionNumber = client.queue.session.number;
    labelsFrom = client.queue.session.labelsFrom;
    heldGeneration = client.queue.session.generation;
    arrive(server.listed(), 'first read strategy', reliable: true);
    for (final page in server.rows.pages) {
      arrive(
        pageReadOf(server.rows, page.publicId),
        'first read ${page.publicId}',
        reliable: true,
      );
    }
  }

  final statesAt = <(int, int), Object>{};

  Object get serverState => server.exists ? server.rows : gone;

  ResultPoint stampOfState() {
    final state = serverState;
    while (true) {
      final point = stamps.at(state);
      final at = (point.client, point.snapshot);
      if (statesAt[at] case final held? when !identical(held, state)) {
        count('stamps drawn again so one snapshot holds one server state');
        continue;
      }
      statesAt[at] = state;
      return point;
    }
  }

  ResultPoint stampOfAnsweredBatch() {
    bool qualifies(ResultPoint point) =>
        point.connection == stamps.connection && point.serverTime != null;
    if (qualifies(stamps.current) &&
        identical(statesAt[(stamps.client, stamps.snapshot)], serverState)) {
      return stamps.answered;
    }
    while (true) {
      final point = stampOfState();
      if (qualifies(point)) return point;
    }
  }

  void openSession({required bool sameLabels}) {
    sessionNumber++;
    if (!sameLabels) labelsFrom = sessionNumber;
    mirrorTaken.clear();
    mirrorRefused.clear();
    mirrorFence = null;
  }

  bool labels(int label) =>
      label != 0 && label >= labelsFrom && label <= sessionNumber;

  void track(QueueEvent event) {
    lastAdmitted = false;
    switch (event) {
      case AppRestarted():
        heldGeneration = null;
        openSession(sameLabels: false);
        stamps.restart();
        statesAt.clear();
        readsInFlight.clear();
        return;
      case AccountChanged():
        heldGeneration = null;
        openSession(sameLabels: false);
        return;
      case ConnectionReturned(:final generation):
        final held = heldGeneration;
        if (generation.client < 1) return;
        if (held != null && (held == generation || generation.isBefore(held))) {
          return;
        }
        heldGeneration = generation;
        openSession(sameLabels: held != null);
        return;
      case _:
        break;
    }
    final point = pointOf(event);
    if (point == null) return;
    if (labelOf(event) case final label? when !labels(label)) {
      count('stamped events from a session the queue no longer labels');
      return;
    }
    final generation = point.generation;
    if (generation.client < 1) return;
    switch (heldGeneration) {
      case null:
        heldGeneration = generation;
      case final held when generation.isBefore(held):
        return;
      case final held when held.isBefore(generation):
        heldGeneration = generation;
        openSession(sameLabels: true);
        count('sessions opened by a stamp from a later connection');
      case _:
        break;
    }
    lastAdmitted = true;
  }

  final server = Server();
  final client = Client(deletesUnreadPagesAsTheStoreDoes: true);
  StrategyRowSet reference = initialRows();
  DateTime clock = now;
  String clientId = 'client-0';
  String build = 'build-0';
  int restarts = 0;
  String openPage = 'page-a';
  final inFlight = <(int, String, List<StrategyOp>, int?, int)>[];
  final held = <(String, List<StrategyOp>, int?)>[];
  Duration elapsed = Duration.zero;
  late Duration skew;
  final writtenAt = <String, int>{};
  final madeOrder = <String, int>{};
  final teammateWrote = <(Target, String), int>{};
  final refusedLate = <String>{};
  final livesSent = <String, int>{};
  final refusedOps = <String>{};
  final heldAtCommit = <String>{};
  StrategyRowSet? lastDrawn;
  final strategyLifeSent = <String, int>{};
  final strategyOpsSent = <String>{};
  Version? confirmedStrategy;
  final setAsideIds = <String>{};
  final refusedStrategyLives = <int>{};
  bool adoptedReplacement = false;

  bool namesAnotherStrategyLife(List<StrategyOp> ops) => ops.any(
    (op) => switch (strategyLifeSent[op.opId]) {
      final life? => life != createdAtOf(server.rows.strategy),
      null => false,
    },
  );

  int get serverNow => clock.millisecondsSinceEpoch + skew.inMilliseconds;

  void pass(Duration time) {
    clock = clock.add(time);
    elapsed += time;
  }

  List<OpAnswer>? receive(String owner, List<StrategyOp> ops, int? basis) {
    if (namesAnotherStrategyLife(ops)) {
      count('batches naming a replaced strategy life applied nothing');
      return [];
    }
    final at = serverNow;
    final unchecked = [
      for (final op in ops)
        if (uncheckedOnTheWire(op)) op,
    ];
    if (basis == null && unchecked.isNotEmpty) {
      throw StateError(
        'unchecked ${unchecked.map((op) => op.opId)} went out with no basis',
      );
    }
    if (basis != null && (basis > at || at - basis > 30000)) {
      count('batches refused outside the window');
      return null;
    }
    if (basis != null && at - basis > liveFor.inMilliseconds) {
      count('batches accepted 20 to 30 s after their basis');
    }
    final answers = <OpAnswer>[];
    for (final op in ops) {
      final answer = applyOwn(owner, op);
      answers.add(answer);
      if (!uncheckedOnTheWire(op) || answer is! AppliedAnswer) continue;
      count('unchecked ops applied');
      final late = at - writtenAt[op.opId]!;
      if (late > 30000) {
        throw StateError(
          'unchecked ${op.opId} applied ${late / 1000} s after it was written',
        );
      }
      final target = checkTargetOf(op);
      final fields = switch (op.toJson()) {
        {'merge': {'fields': final List<Object?> named}} => [
          ...named.map((f) => '$f'),
        ],
        _ => null,
      };
      final overwrote = teammateWrote.entries.any(
        (wrote) =>
            wrote.key.$1 == target &&
            wrote.value > writtenAt[op.opId]! &&
            (fields == null ||
                wrote.key.$2 == '*' ||
                fields.contains(wrote.key.$2)),
      );
      if (overwrote) {
        count(
          'unchecked ops applied over a teammate\'s newer write to their '
          'fields, in window',
        );
      }
    }
    return answers;
  }

  final late = <(int, OpAnswer, ResultPoint)>[];
  final inFlightLog = <String, String>{};
  final log = <String>[];
  bool teammateEdited = false;
  bool userRemoved = false;
  bool jumped = false;
  final seen = <Target, Set<int>>{};
  final produced = <Target, Set<int>>{};

  final seenDigest = <String, String>{};
  final everRead = <String>{};
  final restoresChecked = <String>{};
  final restoresDrawnFromTheirRecord = <String>{};
  final madeBehindARecordedRestore = <String>{};
  final history = <(Target, int?, int), Set<String>>{};

  void recordHistory() {
    for (final MapEntry(key: target, value: revision) in revisionsOf(
      server.rows,
    ).entries) {
      final row = rowOf(server.rows, target);
      if (row == null) continue;
      (history[(target, createdAtOf(row), revision)] ??= {}).add(
        target is StrategyTarget
            ? strategyDigest(server.rows.strategy, server.rows.pages)
            : rowDigest(row),
      );
    }
  }

  void checkNothingTakenGoesBack(
    CloudQueue before,
    CloudQueue after,
    String label,
  ) {
    if (after.session.number != before.session.number ||
        after.shown.fence != before.shown.fence) {
      return;
    }
    for (final subject in {
      null,
      ...before.shown.pages.keys,
      ...before.shown.pagesTaken.keys,
    }) {
      final held = before.shown.contentTakenOf(subject);
      if (held == null) continue;
      final now = after.shown.contentTakenOf(subject);
      if (now == null || now.isBefore(held)) {
        throw StateError(
          '$label moved ${subject ?? 'the page list'} back from content '
          'taken at $held to ${now ?? 'no taken content'}',
        );
      }
      count('taken content checked not to go back');
      if (subject != null && !before.shown.pages.containsKey(subject)) {
        count('taken content of a page not shown checked not to go back');
      }
    }
  }

  void checkJustified() {
    for (final work in client.queue.landed) {
      final produced = work.produced;
      if (produced == null) continue;
      final target = targetOf(work.op);
      final held = [
        for (final MapEntry(key: (row, life, revision), :value)
            in history.entries)
          if (row == target &&
              revision == produced.revision &&
              (produced.life == null || life == produced.life))
            ...value,
      ];
      final truth = held.contains(produced.digest)
          ? produced.digest
          : held.firstOrNull;
      if (truth == null) {
        throw StateError(
          '${work.op.opId} justified $target at ${produced.revision}, a '
          'revision the server never held',
        );
      }
      if (truth != produced.digest) {
        throw StateError(
          '${work.op.opId} justified $target at ${produced.revision} with '
          'content the server did not hold then',
        );
      }
      count('justified rows checked against the server');
    }
  }

  OpAnswer applyOwn(String owner, StrategyOp op) {
    recordHistory();
    final before = revisionsOf(server.rows);
    final beforeRow = rowOf(server.rows, checkTargetOf(op));
    final answer = server.apply(owner, op, expectedLife: livesSent[op.opId]);
    if (answer case RejectedAnswer(reason: RejectionReason.rowReplaced)) {
      count('ops refused as naming a row life that was replaced');
    }
    if (op is PageRestoreOp) {
      count('own restores answered ${answer.runtimeType}');
    }
    if (answer case AppliedAnswer()) {
      final target = checkTargetOf(op);
      final named = expectedOf(op);
      final asSeen =
          beforeRow != null &&
          seenDigest[op.opId] != null &&
          rowDigest(beforeRow) == seenDigest[op.opId];
      if (named != null &&
          !asSeen &&
          !(seen[target]?.contains(named) ?? false) &&
          !(produced[target]?.contains(named) ?? false)) {
        throw StateError(
          '${op.opId} landed on revision $named of $target, which the user '
          'never saw and no answer of this device produced',
        );
      }
      count('checked revisions verified');
      for (final MapEntry(:key, :value) in revisionsOf(server.rows).entries) {
        if (before[key] != value) (produced[key] ??= {}).add(value);
      }
    }
    recordHistory();
    return answer;
  }

  int drainHelps = 0;
  int nextId = 0;

  String fresh(String prefix) => '$prefix${nextId++}';

  String freshElementId() {
    final starting = {for (final row in initialRows().elements) row.publicId};
    var id = fresh('e');
    while (starting.contains(id)) {
      id = fresh('e');
    }
    return id;
  }

  T pick<T>(List<T> items) => items[random.nextInt(items.length)];

  Step apply(QueueEvent event, String label) {
    client.clock = clock;
    if (event case UserEdited(edit: Edit(:final op))) {
      writtenAt[op.opId] = serverNow;
      madeOrder[op.opId] = madeOrder.length;
    }
    if (event case UserKeptMine(:final replacement)) {
      madeOrder[replacement.opId] = madeOrder.length;
    }
    final before = client.queue;
    final sessionsBefore = sessionNumber;
    track(event);
    var result = transition(before, event, now: clock);
    if (!folding) result = unfolded(before, event, result);
    checkUndoOfAnUnsentDelete(before, event, result);
    final session = result.queue.session;
    final opened = session.number - before.session.number;
    if (opened != sessionNumber - sessionsBefore) {
      throw StateError(
        '$label opened $opened sessions in the queue where the model\'s '
        'admission opens ${sessionNumber - sessionsBefore}',
      );
    }
    if (session.labelsFrom != labelsFrom) {
      throw StateError(
        '$label left the queue labelling sessions from ${session.labelsFrom}, '
        'the model from $labelsFrom',
      );
    }
    if (session.generation != heldGeneration) {
      throw StateError(
        '$label left the queue holding ${session.generation}, the model '
        '$heldGeneration',
      );
    }
    if (opened > 0) count('sessions opened, checked against the model');
    checkNothingTakenGoesBack(before, result.queue, label);
    checkItemOrder(before, result);
    if (result case NotApplicable(:final queue)) client.queue = queue;
    log.add(
      '$label -> ${switch (result) {
        Stepped(:final effects) => effects.isEmpty ? 'ok' : effects.join(', '),
        NotApplicable(:final why) => 'not applicable: $why',
      }}',
    );
    if (result case Stepped(queue: final after, :final effects)) {
      if ((before.shown.strategy?.life, after.shown.strategy?.life) case (
        final was?,
        final now?,
      ) when now > was) {
        reference = server.rows;
        adoptedReplacement = true;
        if (after.shown.confirmedStrategy case final floor?
            when floor.lifeOnTheWire != now) {
          throw StateError(
            '$label adopted strategy life $now still holding the floor '
            '$floor of an earlier life',
          );
        }
        count('replaced strategies that start with no earlier floor');
      }
      checkRemovals(before, after, effects, event);
      client.queue = after;
      for (final entry in after.entries) {
        if (entry case PendingOp(
          refusal: RefusedWith(refusal: RejectedByServer()),
        )) {
          refusedOps.add(entry.id);
        }
      }
      if (after.strategy.setAside case SetAside(:final entries)) {
        setAsideIds.addAll([for (final entry in entries) entry.id]);
      }
      count(event.runtimeType.toString());
      if (event case OpAnswered(
        answer: NoopAnswer(replay: NoopReplay.notApplied),
      )) {
        count('nothing to do at another revision');
      }
      for (final effect in effects) {
        if (effect is StrategySetAside) {
          count('StrategySetAside');
        }
        if (effect case OpRemoved(:final opId, :final cause)) {
          count('removed ${cause.runtimeType}');
          if (cause case FoldedInto(opId: final into)) {
            for (final entry in before.entries) {
              if (entry case PendingOp(:final op) when entry.id == opId) {
                count('folded ${op.type.wireName}');
              }
            }
            final earlier = writtenAt[opId];
            if (earlier != null && earlier < (writtenAt[into] ?? earlier + 1)) {
              writtenAt[into] = earlier;
            }
          }
        }
      }
      if (event case OpAnswered(
        answer: RejectedAnswer() || FailedAnswer(),
      ) when !teammates && !userRemoved) {
        throw StateError(
          'refused with no teammate: ${switch (event.answer) {
            RejectedAnswer(:final opId, :final reason) => '$opId ${reason.wireName} sent ${inFlightLog[opId]}',
            FailedAnswer(:final opId, :final code) => '$opId $code',
            _ => '',
          }}',
        );
      }
    }
    if (event is OpAnswered) leftByTheAnswer(result);
    if (event case OpAnswered(
      answer: AppliedAnswer(:final opId),
    ) when madeBehindARecordedRestore.contains(opId)) {
      count('page edit authored behind such a restore, answered applied');
    }
    if (event case OpAnswered(
      answer: RejectedAnswer(:final opId, reason: RejectionReason.notFound),
    )) {
      for (final entry in before.entries) {
        if (entry case PendingOp(
          op: PageRestoreOp(:final pagePublicId),
        ) when entry.id == opId) {
          final visible = client.visible;
          final offered = trashOffered(
            client.queue.shown,
            visible.pages,
            clock,
          );
          if (visible.page(pagePublicId) is! LivePage &&
              !offered.any((page) => page.publicId == pagePublicId)) {
            count('own restores refused not_found, then not offered');
          }
        }
      }
    }
    if (event case OpAnswered(
      answer: AppliedAnswer(:final opId, :final revision, :final life) ||
          NoopAnswer(
            :final opId,
            :final revision,
            :final life,
            replay: NoopReplay.appliedWhenFirstReceived,
          ),
    ) when lastAdmitted &&
        stillHeld(before, opId) &&
        strategyOpsSent.contains(opId)) {
      if (event.answer is NoopAnswer) {
        count('strategy-level answers replayed as applied when first sent');
      }
      final confirmed = Version(revision, life: life);
      final was = confirmedStrategy;
      if (was == null || confirmed > was) confirmedStrategy = confirmed;
    }
    if (event is! BaseArrived) checkDrawnStrategyHolds(label);
    checkStates();
    checkJustified();
    checkNothingStalls();
    checkNoCircle();
    if (event is! BaseArrived) {
      checkRestoredContentWaitsForItsRead();
      checkItemsAgainstWhatIsKnown();
    }
    if (event is! BaseArrived) {
      restoresDrawnFromTheirRecord.addAll(restoresDrawnFromTheirRecordNow());
    }
    checkPageAddsKeptForTheirRead();
    if (event is! BaseArrived &&
        event is! ResultRefused &&
        event is! ReadRefusedForAccess) {
      checkTaken();
    }
    return result;
  }

  bool stillHeld(CloudQueue queue, String opId) => switch (queue.entry(opId)) {
    PendingOp(refusal: NotRefused()) => true,
    _ => false,
  };

  List<ArrivedBase> resultsFor(ResultSubject subject) {
    final rows = server.rows;
    ArrivedBase pageResult(String page) =>
        rows.page(page) == null ? PageGone(page) : pageReadOf(rows, page);
    return switch (subject) {
      PageListResult() => [server.listed()],
      PageResult(:final page) => [pageResult(page)],
      RowResult(target: StrategyTarget() || PageTarget() || SettingsTarget()) =>
        [server.listed()],
      RowResult(:final page?) => [pageResult(page)],
      RowResult() => [server.listed()],
    };
  }

  void leftByTheAnswer(Step step) {
    if (step is! Stepped) return;
    final left = pagesLeftBy(step.decisions);
    final held = client.queue.shown.content.keys.toSet();
    client.base = StrategyRowSet(
      strategy: client.base.strategy,
      pages: client.base.pages.where((page) => !left.contains(page.publicId)),
      settings: client.base.settings.where(
        (row) => !left.contains(row.pagePublicId),
      ),
      elements: client.base.elements.where(
        (row) => held.contains(row.pagePublicId),
      ),
      lineupGroups: client.base.lineupGroups.where(
        (row) => held.contains(row.pagePublicId),
      ),
    );
  }

  void checkItemOrder(CloudQueue before, Step result) {
    if (result is! Stepped) return;
    final sentBefore = {
      for (final attempt in before.attempts.values) ...attempt.opIds,
    };
    for (final effect in result.effects) {
      if (effect case SendBatch(:final ops)) {
        final sentNow = {for (final op in ops) op.opId};
        final lastPlace = <Target, int>{};
        for (final op in ops) {
          final target = targetOf(op);
          if (target is! ElementTarget && target is! LineupTarget) continue;
          final place = before.entry(op.opId)?.place;
          if (place == null) continue;
          if (lastPlace[target] case final earlier? when earlier > place) {
            throw StateError(
              '${op.opId} on $target was sent in one batch ahead of an edit '
              'made after it',
            );
          }
          lastPlace[target] = place;
        }
        for (final op in ops) {
          final target = targetOf(op);
          if (target is! ElementTarget && target is! LineupTarget) continue;
          final place = before.entry(op.opId)?.place;
          if (place == null) continue;
          for (final entry in before.entries.whereType<PendingOp>()) {
            if (targetOf(entry.op) == target &&
                entry.place < place &&
                !sentBefore.contains(entry.id) &&
                !sentNow.contains(entry.id)) {
              throw StateError(
                '${op.opId} on $target was sent before ${entry.id}, made '
                'earlier on the same item and never sent',
              );
            }
          }
        }
        count('sends checked for item order');
      }
    }
  }

  void checkDrawnStrategyHolds(String label) {
    final confirmed = confirmedStrategy;
    final drawn = client.visible.strategy;
    if (confirmed == null) return;
    final drawnAt = Version(drawn.revision, life: createdAtOf(drawn));
    final listed = Version(
      client.base.strategy.revision,
      life: createdAtOf(client.base.strategy),
    );
    if (listed.lifeOnTheWire == confirmed.lifeOnTheWire &&
        listed < confirmed &&
        client.queue.landed.every(
          (work) => checkTargetOf(work.op) is! StrategyTarget,
        )) {
      count('lists below the confirmed revision, nothing landed to raise it');
    }
    if (drawnAt < confirmed) {
      throw StateError(
        '$label drew the strategy at $drawnAt, below $confirmed, which the '
        'server confirmed to this client',
      );
    }
    count('drawn strategy revisions checked against one the server confirmed');
  }

  void checkRestoredContentWaitsForItsRead() {
    final drawn = [
      for (final work in client.queue.landed) work.op,
      for (final entry in client.queue.entries.whereType<PendingOp>())
        if (entry.refusal is! RefusedWith) entry.op,
    ];
    final own = {
      for (final op in [
        for (final entry in client.queue.entries.whereType<PendingOp>())
          entry.op,
        for (final work in client.queue.landed) work.op,
      ]) ...[
        targetOf(op),
        if (op case PageAddOp(:final pagePublicId))
          SettingsTarget(pagePublicId),
      ],
    };
    final visible = client.visible;
    for (final (at, op) in drawn.indexed) {
      if (op case PageRestoreOp(:final pagePublicId, :final opId)
          when !client.queue.shown.content.containsKey(pagePublicId) &&
              everRead.contains(pagePublicId)) {
        final deletedAgain = drawn
            .skip(at + 1)
            .any(
              (later) =>
                  later is PageDeleteOp && later.pagePublicId == pagePublicId,
            );
        final shown = client.queue.shown;
        final seenGone =
            (shown.pagesSeen[pagePublicId]?.gone ?? false) ||
            !shown.pages.containsKey(pagePublicId) &&
                !shown.trashed.containsKey(pagePublicId) &&
                !shown.trashListed.entries.any(
                  (page) => page.publicId == pagePublicId,
                );
        if (!deletedAgain &&
            !seenGone &&
            visible.page(pagePublicId) is! LivePage) {
          throw StateError('page $pagePublicId is restored but not drawn live');
        }
        for (final target in [
          for (final row in visible.elementsOn(pagePublicId))
            ElementTarget(row.publicId) as Target,
          for (final row in visible.lineupGroupsOn(pagePublicId))
            LineupTarget(row.publicId),
        ]) {
          if (!own.contains(target)) {
            throw StateError(
              'page $pagePublicId draws $target before its content is read',
            );
          }
        }
        if (visible.settingsOf(pagePublicId) case final drawnSettings?
            when versionOfRow(drawnSettings) !=
                    client.queue.shown.settings[pagePublicId]?.version &&
                !own.contains(SettingsTarget(pagePublicId))) {
          throw StateError(
            'page $pagePublicId draws settings no result or edit gave it',
          );
        }
        if (visible.page(pagePublicId) is LivePage) restoresChecked.add(opId);
      }
    }
  }

  Set<String> restoresDrawnFromTheirRecordNow() {
    final queue = client.queue;
    final recorded = {
      for (final work in queue.landed)
        if (work case LandedWork(
          op: PageRestoreOp(:final opId, :final pagePublicId),
          restoredRow: _?,
        ))
          opId: pagePublicId,
      for (final entry in queue.entries.whereType<PendingOp>())
        if (entry case PendingOp(
          op: PageRestoreOp(:final opId, :final pagePublicId),
          authored: AuthoredRow(restoredRow: _?),
        ))
          opId: pagePublicId,
    };
    if (recorded.isEmpty) return const {};
    final visible = client.visible;
    final live = {
      for (final MapEntry(key: opId, value: page) in recorded.entries)
        if (visible.page(page) is LivePage) opId: page,
    };
    if (live.isEmpty) return const {};
    final unrecorded = visibleOf(client.base, withoutRestoredRows(queue));
    return {
      for (final MapEntry(key: opId, value: page) in live.entries)
        if (unrecorded.page(page) is! LivePage) opId,
    };
  }

  void checkPageAddsKeptForTheirRead() {
    final shown = client.queue.shown;
    final strategyAt = shown.highest[const StrategyTarget()];
    for (final work in client.queue.landed) {
      if (work.op case PageAddOp(
        :final pagePublicId,
      ) when strategyAt != null && strategyAt >= work.version) {
        if (!work.own ||
            !shown.pages.containsKey(pagePublicId) ||
            shown.content.containsKey(pagePublicId)) {
          throw StateError(
            'the landed add of $pagePublicId is kept, though the page is '
            'read, gone, or not this device\'s',
          );
        }
        count('a landed page add kept for its page\'s read');
      }
    }
  }

  void checkItemsAgainstWhatIsKnown() {
    final queue = client.queue;
    final visible = client.visible;
    final queued = [
      for (final work in queue.landed) work.op,
      for (final entry in queue.entries.whereType<PendingOp>())
        if (entry.refusal is! RefusedWith) entry.op,
    ];
    Target? placedFresh(StrategyOp op) => switch (op) {
      ElementAddOp(expectedElementRevision: null, :final elementPublicId) =>
        ElementTarget(elementPublicId),
      LineupGroupAddOp(expectedLineupRevision: null, :final lineupPublicId) =>
        LineupTarget(lineupPublicId),
      _ => null,
    };
    for (final page in visible.pages) {
      if (page is! LivePage) continue;
      final pageId = page.publicId;
      final drawn = {
        for (final row in visible.elementsOn(pageId))
          ElementTarget(row.publicId) as Target: versionOfRow(row),
        for (final row in visible.lineupGroupsOn(pageId))
          LineupTarget(row.publicId): versionOfRow(row),
      };
      if (!contentKnown(queue, pageId)) {
        final held = [
          for (final work in queue.landed) work.op,
          for (final entry in queue.entries.whereType<PendingOp>()) entry.op,
        ];
        final fresh = {
          for (final op in held) ?placedFresh(op),
          for (final op in held)
            if (op case ElementAddOp(
              pagePublicId: final to,
              :final elementPublicId,
            ) when to == pageId)
              ElementTarget(elementPublicId)
            else if (op case LineupGroupAddOp(
              pagePublicId: final to,
              :final lineupPublicId,
            ) when to == pageId)
              LineupTarget(lineupPublicId),
          for (final op in held)
            if (op case ElementPatchOp(
              pagePublicId: final to?,
              :final elementPublicId,
            ) when to == pageId)
              ElementTarget(elementPublicId),
          for (final entry in queue.entries.whereType<PendingOp>())
            if (entry.authored case AuthoredRow(
              movedRow: ReadableElementRow(pagePublicId: final from) ||
                  ReadableLineupGroupRow(pagePublicId: final from),
            ) when from == pageId)
              targetOf(entry.op),
          for (final op in held)
            if (op case LineupGroupPatchOp(
              pagePublicId: final to?,
              :final lineupPublicId,
            ) when to == pageId)
              LineupTarget(lineupPublicId),
        };
        for (final MapEntry(key: target, value: version) in drawn.entries) {
          final known = switch (queue.shown.rows[target]) {
            final row? =>
              row.page != pageId || row.revision == version?.revisionOnTheWire,
            null => false,
          };
          final answered = queue.landed.any(
            (work) => targetOf(work.op) == target && work.version == version,
          );
          if (!known && !answered && !fresh.contains(target)) {
            throw StateError(
              'page $pageId, whose content is not known, draws $target at '
              '$version, a revision no result gave',
            );
          }
        }
        if (drawn.isNotEmpty) {
          count('pages whose content is not known, their items checked');
        }
        continue;
      }
      if (queue.shown.content.containsKey(pageId)) continue;
      for (final (at, op) in queued.indexed) {
        final (target, onPage) = switch (op) {
          ElementAddOp(:final elementPublicId, :final pagePublicId) => (
            ElementTarget(elementPublicId) as Target,
            pagePublicId,
          ),
          LineupGroupAddOp(:final lineupPublicId, :final pagePublicId) => (
            LineupTarget(lineupPublicId),
            pagePublicId,
          ),
          _ => (null, null),
        };
        if (target == null || onPage != pageId) continue;
        final authoredLife = switch (queue.entry(op.opId)) {
          final PendingOp entry => expectedLifeOf(entry),
          _ =>
            queue.landed
                .where((work) => work.op.opId == op.opId)
                .firstOrNull
                ?.life,
        };
        final drawnRow = switch (target) {
          ElementTarget(:final elementPublicId) => visible.element(
            elementPublicId,
          ),
          LineupTarget(:final lineupPublicId) => visible.lineupGroup(
            lineupPublicId,
          ),
          _ => null,
        };
        final drawnLife = drawnRow == null ? null : createdAtOf(drawnRow);
        if (authoredLife != null &&
            drawnLife != null &&
            authoredLife != drawnLife) {
          count('items held on pages made here for a life since replaced');
          continue;
        }
        final heldOn = switch (target) {
          ElementTarget(:final elementPublicId) =>
            visible.element(elementPublicId)?.pagePublicId,
          LineupTarget(:final lineupPublicId) =>
            visible.lineupGroup(lineupPublicId)?.pagePublicId,
          _ => null,
        };
        final movedByATeammate =
            placedFresh(op) != null &&
            heldOn != null &&
            heldOn != pageId &&
            queue.shown.rows[target]?.page == heldOn;
        if (movedByATeammate) {
          count('items added here and moved to another page by a teammate');
          continue;
        }
        final takenByAnEarlierDelete = queued
            .take(at)
            .any(
              (earlier) =>
                  earlier is PageDeleteOp &&
                  earlier.pagePublicId != pageId &&
                  earlier.pagePublicId == heldOn,
            );
        if (takenByAnEarlierDelete) continue;
        final touchedLater = queued
            .skip(at + 1)
            .any(
              (later) =>
                  targetOf(later) == target ||
                  later is PageDeleteOp && later.pagePublicId == pageId,
            );
        if (touchedLater) continue;
        if (!drawn.containsKey(target)) {
          throw StateError(
            'page $pageId, made here, does not draw $target the queue holds',
          );
        }
        count('items held on pages made here, checked drawn');
      }
    }
  }

  void checkUndoOfAnUnsentDelete(
    CloudQueue before,
    QueueEvent event,
    Step result,
  ) {
    if ((event, result) case (
      UserEdited(
        edit: Edit(op: PageRestoreOp(:final pagePublicId, :final opId)),
      ),
      Stepped(queue: final after, :final effects),
    )) {
      final sent = {
        for (final attempt in before.attempts.values) ...attempt.opIds,
      };
      final unsentDelete = before.entries
          .whereType<PendingOp>()
          .where(
            (entry) =>
                entry.op is PageDeleteOp &&
                (entry.op as PageDeleteOp).pagePublicId == pagePublicId &&
                entry.refusal is NotRefused &&
                !sent.contains(entry.id),
          )
          .lastOrNull;
      if (unsentDelete == null) return;
      if (effects.any((effect) => effect is OpRemoved)) {
        throw StateError('the undo of ${unsentDelete.id} removed queued work');
      }
      final restore = after.entry(opId);
      if (restore == null || restore.place < unsentDelete.place) {
        throw StateError('$opId is not queued after ${unsentDelete.id}');
      }
      count('own unsent page deletes sent with their undo');
    }
  }

  void checkNoCircle() {
    final views = entryViews(client.queue, clock);
    final behind = {
      for (final MapEntry(key: id, value: view) in views.entries)
        id: [
          for (final hold in view.holds)
            if (hold case BehindEntry(:final opId)) opId,
        ],
    };
    final done = <String>{};
    final path = <String>[];
    void visit(String id) {
      if (done.contains(id)) return;
      final at = path.indexOf(id);
      if (at != -1) {
        final circle = [...path.sublist(at), id];
        throw StateError(
          'entries wait on each other in a circle: ${[for (final each in circle) '$each ${switch (client.queue.entry(each)) {
              PendingOp(:final op) => op.type.wireName,
              _ => '?',
            }} ${views[each]?.holds}'].join(' -> ')}',
        );
      }
      path.add(id);
      for (final next in behind[id] ?? const <String>[]) {
        visit(next);
      }
      path.removeLast();
      done.add(id);
    }

    for (final id in behind.keys) {
      visit(id);
    }
    count('queues checked for a circle of holds');
  }

  void checkNothingStalls() {
    if (!server.exists) return;
    final queue = client.queue;
    List<AwaitingResult> awaitedIn(EntryView? view) =>
        [
          for (final hold in view?.holds ?? const <Hold>[])
            if (hold is AwaitingResult) hold,
        ]..sort(
          (a, b) => (a.subject is PageListResult ? 0 : 1).compareTo(
            b.subject is PageListResult ? 0 : 1,
          ),
        );
    for (final MapEntry(key: id, value: view) in entryViews(
      queue,
      clock,
    ).entries) {
      if (view.state is! Waiting) continue;
      final first = awaitedIn(view);
      if (first.isEmpty) continue;
      var read = queue;
      var awaited = first;
      for (var round = 0; round < 3 && awaited.isNotEmpty; round++) {
        for (final hold in awaited) {
          for (final base in resultsFor(hold.subject)) {
            if (transition(
                  read,
                  BaseArrived(
                    base,
                    session: read.session.number,
                    point: stamps.probe(++probes),
                  ),
                  now: clock,
                )
                case Stepped(:final queue)) {
              read = queue;
            }
          }
        }
        awaited = awaitedIn(entryViews(read, clock)[id]);
      }
      if (awaited.isNotEmpty) {
        final purgedPutBack = switch (queue.entry(id)) {
          PendingOp(
            op: ElementAddOp(
              :final elementPublicId,
              expectedElementRevision: _?,
            ),
          ) =>
            server.rows.element(elementPublicId) == null,
          _ => false,
        };
        final windowLater = entryViews(read, clock.add(resendWindow))[id];
        if (!purgedPutBack ||
            (windowLater?.state is Waiting &&
                awaitedIn(windowLater).isNotEmpty)) {
          throw StateError(
            '$id waits for ${[for (final hold in first) hold.subject]}, and '
            'neither three rounds of reading what it asks for nor the resend '
            'window ending leave it free of '
            '${[for (final hold in awaited) hold.subject]}',
          );
        }
        count('put-backs of a purged row that wait out their resend window');
        continue;
      }
      count('waits for a result that a read would settle', first.length);
    }
  }

  Step unfolded(CloudQueue before, QueueEvent event, Step result) {
    if ((event, result)
        case (UserEdited(:final edit, :final madeAs), Stepped(:final effects))
        when effects.any(
          (effect) => effect is OpRemoved && effect.cause is FoldedInto,
        )) {
      return Stepped(
        CloudQueue(
          entries: [
            ...before.entries,
            PendingOp(
              place: before.entries.last.place + 1,
              work: OpWork(edit.op),
              scope: edit.scope,
              authored: edit.authored,
              authoredIn: before.session.number,
              authoredAt: clock,
              refusal: const NotRefused(),
              retriedAfter: before.nextAttempt - 1,
              basis: before.session.basis,
              strategyLife: before.shown.strategy?.life,
              madeAs: madeAs,
            ),
          ],
          attempts: before.attempts,
          landed: before.landed,
          nextAttempt: before.nextAttempt,
          nextSession: before.nextSession,
          shown: before.shown,
          strategy: before.strategy,
          session: before.session,
        ),
        const [],
      );
    }
    return result;
  }

  Stepped must(QueueEvent event, String label) => switch (apply(event, label)) {
    final Stepped done => done,
    NotApplicable(:final why) => throw StateError('$label: $why'),
  };

  void checkRemovals(
    CloudQueue before,
    CloudQueue after,
    List<QueueEffect> effects,
    QueueEvent event,
  ) {
    final kept = {
      for (final entry in after.entries) entry.id,
      if (after.strategy.setAside case SetAside(:final entries))
        if (event is BaseArrived && event.base is HeaderRead)
          for (final entry in entries) entry.id,
    };
    final removed = {
      for (final effect in effects)
        if (effect case OpRemoved(:final opId, :final cause)) opId: cause,
    };
    for (final entry in before.entries) {
      if (kept.contains(entry.id)) continue;
      final cause = removed[entry.id];
      if (cause == null) throw StateError('${entry.id} vanished');
      final fits = switch (cause) {
        Delivered(how: Delivery.applied) =>
          event is OpAnswered && server.landed(entry.id),
        Delivered() => event is OpAnswered,
        FoldedInto(:final opId) =>
          event is UserEdited && event.edit.op.opId == opId,
        RemovedByUser() =>
          event is UserAction &&
              (event.opId == entry.id ||
                  switch ((before.entry(event.opId), entry)) {
                    (final PendingOp acted, final PendingOp later) =>
                      entityOf(acted.op) == entityOf(later.op) &&
                          acted.place < later.place,
                    _ => false,
                  }),
      };
      if (!fits) throw StateError('${entry.id} removed for $cause by $event');
      if (cause is RemovedByUser) userRemoved = true;
      if (cause is RemovedByUser &&
          event is UserAction &&
          event.opId != entry.id) {
        count('given up with its chain');
      }
    }
  }

  void checkStates() {
    final views = entryViews(client.queue, clock);
    final queue = client.queue;
    final rebuilt = CloudQueue(
      entries: queue.entries,
      attempts: queue.attempts,
      landed: queue.landed,
      nextAttempt: queue.nextAttempt,
      nextSession: queue.nextSession,
      shown: queue.shown,
      strategy: queue.strategy,
      session: queue.session,
    );
    if (!const MapEquality<String, EntryView>().equals(
          views,
          entryViews(rebuilt, clock),
        ) ||
        Tally.of(queue, clock) != Tally.of(rebuilt, clock)) {
      throw StateError(
        'the carried views differ from views derived afresh:\n'
        '${views.entries.where((e) => entryViews(rebuilt, clock)[e.key] != e.value).map((e) => '${e.key}: ${e.value.state} ${e.value.sendable} ${e.value.holds} vs ${entryViews(rebuilt, clock)[e.key]?.state} ${entryViews(rebuilt, clock)[e.key]?.sendable} ${entryViews(rebuilt, clock)[e.key]?.holds}').join('\n')}\n'
        '${Tally.of(queue, clock).toJson()} vs ${Tally.of(rebuilt, clock).toJson()}',
      );
    }
    for (final entry in client.queue.entries) {
      if (entry is! PendingOp) continue;
      final state = views[entry.id]!.state;
      final bad = switch (state) {
        Waiting() => server.landed(entry.id) || server.refused(entry.id),
        NeedsUser(
          reason: RefusedByServer(
            refusal: RejectedByServer() || FailedOnServer(),
          ),
        ) ||
        NeedsUser(reason: RefusedAsPageDeleted()) => server.landed(entry.id),
        _ => false,
      };
      if (bad) throw StateError('${entry.id} is $state against the server');
    }
    final sync = syncStateOf(
      OwnedBy(testAccount),
      Tally.of(client.queue, clock),
      network: Network.online,
      signedIn: SignedInAs(testAccount),
    );
    if (Tally.of(queue, clock).setAside != queue.strategy.setAside.count) {
      throw StateError('the tally does not count what was set aside');
    }
    final quiet =
        client.queue.strategy.setAside.count == 0 &&
        switch (standingOf(client.queue)) {
          Standing.deletedOnServer => client.queue.entries.isEmpty,
          Standing.upgradeRequired || Standing.held => false,
          Standing.editAccessLost =>
            client.queue.entries.isEmpty &&
                ![
                  client.queue.shown.list,
                  ...client.queue.shown.pageReads.values,
                ].any((read) => read is ReadOwed),
          _ =>
            client.queue.entries.isEmpty &&
                ![
                  client.queue.shown.list,
                  ...client.queue.shown.pageReads.values,
                ].any((read) => read is ReadRefused || read is ReadOwed),
        };
    if ((sync is AllSaved) != quiet) {
      throw StateError('sync $sync with ${client.queue.entries}');
    }
  }

  StrategyOp? editOp() {
    final rows = client.visible;
    final copying = {
      for (final entry in client.queue.entries)
        if (entry case PendingOp(
          op: PageAddOp(:final pagePublicId, copyContentFromPagePublicId: _?),
        ))
          pagePublicId,
    };
    final pages = [
      for (final page in rows.pages)
        if (page is LivePage && !copying.contains(page.publicId)) page.publicId,
    ];
    final live = [
      for (final row in rows.elements)
        if (row case LiveElement(
          :final pagePublicId,
        ) when pages.contains(pagePublicId))
          row,
    ];
    final opId = fresh('op');
    final roll = random.nextInt(20);
    if (roll < 7 && live.isNotEmpty) {
      final target = pick(live);
      final payload = agentPayload(target.publicId, {
        ...target.payload.data.toJson(),
        'position': {'dx': random.nextInt(1000), 'dy': 0},
      });
      final elsewhere = [
        for (final page in pages)
          if (page != target.pagePublicId) page,
      ];
      if (elsewhere.isNotEmpty && widening.nextInt(6) == 0) {
        count('own moves to another page');
        movedJustNow = target.publicId;
        return ElementPatchOp(
          opId: opId,
          elementPublicId: target.publicId,
          expectedElementRevision: target.revision,
          payload: payload,
          pagePublicId: pick(elsewhere),
          sortIndex: 0,
        );
      }
      final merge = switch (random.nextInt(3)) {
        0 => FieldMerge(
          fields: ['position'],
          base: {'position': target.payload.data['position']},
        ),
        1 => FieldMerge(fields: ['position']),
        _ => null,
      };
      if (merge?.base != null || merge == null) {
        draggedJustNow = target.publicId;
      }
      return ElementPatchOp(
        opId: opId,
        elementPublicId: target.publicId,
        expectedElementRevision: target.revision,
        payload: payload,
        sortIndex: target.sortIndex,
        merge: merge,
      );
    }
    if (roll < 9 && live.isNotEmpty) {
      final target = pick(live);
      return ElementReorderOp(
        opId: opId,
        elementPublicId: target.publicId,
        pagePublicId: target.pagePublicId,
        sortIndex: random.nextInt(3),
        expectedElementRevision: target.revision,
      );
    }
    if (roll < 11 && live.isNotEmpty) {
      final target = pick(live);
      return elementDelete(
        opId,
        elementId: target.publicId,
        pageId: target.pagePublicId,
        expected: target.revision,
      );
    }
    if (roll < 14 && pages.isNotEmpty) {
      return elementAdd(opId, elementId: freshElementId(), pageId: pick(pages));
    }
    if (roll == 14 && pages.length < 5) {
      return pageAdd(
        opId,
        fresh('page-'),
        expected: rows.strategy.revision,
        copyFrom: switch ([
          for (final page in pages)
            if (client.queue.shown.content.containsKey(page)) page,
        ]) {
          final read when read.isNotEmpty && random.nextBool() => pick(read),
          _ => null,
        },
        sortIndex: pages.length,
      );
    }
    if (roll == 15 && pages.length > 1) {
      return PageReorderOp(
        opId: opId,
        pagePublicId: pick(pages),
        sortIndex: random.nextInt(pages.length),
        expectedStrategyRevision: rows.strategy.revision,
      );
    }
    if (roll == 16 && pages.isNotEmpty) {
      final page = rows.page(pick(pages))! as LivePage;
      return PagePatchOp(
        opId: opId,
        pagePublicId: page.publicId,
        expectedPageRevision: page.revision,
        name: 'Renamed ${random.nextInt(100)}',
      );
    }
    if (roll == 18) {
      final trashed = [
        for (final page in rows.pages)
          if (page is TrashedPage) page.publicId,
      ];
      final listed = [
        for (final page in client.queue.shown.trashListed.entries)
          if (rows.page(page.publicId) == null) page.publicId,
      ];
      if (trashed.isEmpty && listed.isEmpty) return null;
      final fromTheList = listed.isNotEmpty;
      count(
        fromTheList
            ? 'restores made from the page list\'s trash'
            : 'restores made from a trashed row',
      );
      count('restores made');
      return PageRestoreOp(
        opId: opId,
        pagePublicId: pick(fromTheList || trashed.isEmpty ? listed : trashed),
      );
    }
    if (roll == 17 && pages.length > 2) {
      final page = pick(pages);
      if (client.queue.entries.whereType<PendingOp>().any(
        (entry) => entry.op is PageAddOp && pagesOf(entry).contains(page),
      )) {
        return null;
      }
      return pageDelete(opId, page, expected: rows.strategy.revision);
    }
    return null;
  }

  void deleteAndPutBack() {
    final rows = client.visible;
    final copying = {
      for (final entry in client.queue.entries)
        if (entry case PendingOp(
          op: PageAddOp(:final pagePublicId, copyContentFromPagePublicId: _?),
        ))
          pagePublicId,
    };
    final live = [
      for (final row in rows.elements)
        if (row case LiveElement(:final pagePublicId)
            when rows.page(pagePublicId) is LivePage &&
                !copying.contains(pagePublicId))
          row,
    ];
    if (live.isEmpty) return;
    final target = pick(live);
    final delete = elementDelete(
      fresh('op'),
      elementId: target.publicId,
      pageId: target.pagePublicId,
      expected: target.revision,
    );
    final applied = applyOp(rows, delete);
    if (applied is! OpApplied) return;
    final putBack = switch (buildUndo(
      rows.withRows(applied.rows),
      applied.undo,
      opId: fresh('op'),
      defaultSettings: defaultSettings,
    )) {
      UndoReady(op: final ElementAddOp op) => op,
      _ => null,
    };
    if (putBack == null) return;
    count('put-backs');
    edit(delete);
    edit(putBack);
  }

  void edit([StrategyOp? chosen]) {
    final op = chosen ?? editOp();
    if (op == null) return;
    final visible = client.visible;
    final onTop = onVisible(visible, op);
    final over = restoringFrom(visible, onTop, client.queue.shown);
    if (applyOp(over, onTop) is! OpApplied) return;
    final ops = switch (op) {
      PageAddOp(copyContentFromPagePublicId: _?) => switch (expandCopy(
        visible,
        op,
      )) {
        CopyExpanded(:final ops) => ops,
        CopyNotExpanded() => const <StrategyOp>[],
      },
      _ => [op],
    };
    final behindARecordedRestore = restoresDrawnFromTheirRecordNow().isNotEmpty;
    var stepped = ops.isNotEmpty;
    for (final each in ops) {
      if (behindARecordedRestore && each is PageAddOp) {
        madeBehindARecordedRestore.add(each.opId);
      }
      if (expectedOf(each) case final revision?) {
        (seen[checkTargetOf(each)] ??= {}).add(revision);
      }
      if (revisionsOf(client.base)[checkTargetOf(each)] case final shown?) {
        (seen[checkTargetOf(each)] ??= {}).add(shown);
      }
      if (rowOf(client.visible, checkTargetOf(each)) case final row?) {
        seenDigest[each.opId] = rowDigest(row);
      }
      stepped =
          apply(
                client.editEvent(each),
                'edit ${each.opId} ${each.type.wireName} ${targetOf(each)}',
              )
              is Stepped &&
          stepped;
    }
    if (!stepped) return;
    if (applyOp(reference, onVisible(reference, op))
        case final OpApplied done) {
      reference = bornWhereNew(reference, done.rows, addedLife);
    }
  }

  void madeEdit() {
    final current = client.visible;
    final drawn = teammates && making.nextBool()
        ? lastDrawn ?? current
        : current;
    lastDrawn = current;
    final copying = {
      for (final entry in client.queue.entries)
        if (entry case PendingOp(
          op: PageAddOp(:final pagePublicId, copyContentFromPagePublicId: _?),
        ))
          pagePublicId,
    };
    final live = [
      for (final row in drawn.elements)
        if (row case LiveElement(:final pagePublicId)
            when current.page(pagePublicId) is LivePage &&
                !copying.contains(pagePublicId) &&
                current.element(row.publicId) is LiveElement)
          row,
    ];
    final ownDeletes = {
      for (final op in [
        for (final entry in client.queue.entries.whereType<PendingOp>())
          entry.op,
        for (final work in client.queue.landed) work.op,
      ])
        if (op case ElementDeleteOp(:final elementPublicId)) elementPublicId,
    };
    final deleted = [
      for (final row in drawn.elements)
        if (row case LiveElement(:final pagePublicId)
            when current.page(pagePublicId) is LivePage &&
                !copying.contains(pagePublicId) &&
                !ownDeletes.contains(row.publicId) &&
                current.element(row.publicId) is DeletedElement)
          row,
    ];
    if (live.isEmpty && deleted.isEmpty) return;
    final replaced = [
      for (final row in live)
        if (createdAtOf(row) != createdAtOf(current.element(row.publicId)!))
          row,
    ];
    final target = deleted.isNotEmpty
        ? deleted[making.nextInt(deleted.length)]
        : replaced.isNotEmpty && making.nextBool()
        ? replaced[making.nextInt(replaced.length)]
        : live[making.nextInt(live.length)];
    final op = ElementPatchOp(
      opId: fresh('op'),
      elementPublicId: target.publicId,
      expectedElementRevision: target.revision,
      payload: agentPayload(target.publicId, {
        ...target.payload.data.toJson(),
        'position': {'dx': making.nextInt(1000), 'dy': 0},
      }),
      sortIndex: target.sortIndex,
      merge: FieldMerge(
        fields: ['position'],
        base: {'position': ?target.payload.data['position']},
      ),
    );
    final session = client.queue.session.number;
    final lives = {target.key: ?createdAtOf(target)};
    final made = switch (making.nextInt(4)) {
      0 || 1 => MadeLive(session, drawnLives: lives),
      2 => MadeLive(session - 1, drawnLives: lives),
      _ => MadeChecked(drawnLives: lives),
    };
    final at = client.atCommitOf(op, made);
    if (at case AppliedAs(
      op: final form,
    ) when applyOp(current, form) is! OpApplied) {
      return;
    }
    if (made is MadeLive && made.session != session) {
      count('made live in an ended session, made checked');
    }
    switch (at) {
      case AppliedAs(op: final form):
        if (form != op && applyOp(current, op) is OpRefused) {
          count('made live: a base the held row moved past, applied unchecked');
        }
      case HeldForUser(reason: RejectionReason.fieldConflict):
        count(
          'made checked: a base the held row moved past, held for the user',
        );
      case HeldForUser(reason: RejectionReason.deleted):
        count('a row deleted since the draw, held for the user');
      case HeldForUser():
        count('a row replaced since the draw, held for the user');
    }
    final row = rowOf(current, checkTargetOf(op))!;
    (seen[checkTargetOf(op)] ??= {}).add(target.revision);
    if (revisionsOf(client.base)[checkTargetOf(op)] case final shown?) {
      (seen[checkTargetOf(op)] ??= {}).add(shown);
    }
    seenDigest[op.opId] = rowDigest(row);
    if (apply(
          client.editEvent(op, made),
          'edit ${op.opId} made as ${made.runtimeType} ${targetOf(op)}',
        )
        is! Stepped) {
      return;
    }
    switch (at) {
      case AppliedAs(op: final form):
        if (applyOp(reference, onVisible(reference, withoutFieldBase(form)))
            case final OpApplied done) {
          reference = bornWhereNew(reference, done.rows, addedLife);
        }
      case HeldForUser():
        heldAtCommit.add(op.opId);
        if (rowDigest(rowOf(client.visible, checkTargetOf(op))!) !=
            rowDigest(row)) {
          throw StateError('${op.opId} was held at commit but drawn over');
        }
    }
  }

  void claim() {
    if (standingOf(client.queue) != Standing.good) return;
    final seen = look(client.queue, clock);
    client.queue = seen.queue;
    final views = seen.views;
    String? owner;
    PendingOp? first;
    final ids = <String>[];
    final most = 1 + random.nextInt(4);
    for (final entry in client.queue.entries) {
      if (ids.length == most) break;
      final view = views[entry.id];
      if (view == null || !view.sendable || entry is! PendingOp) continue;
      final mine = switch (view.state) {
        Unanswered(:final clientId) => clientId,
        _ => owner ?? clientId,
      };
      if (owner != null && mine != owner) continue;
      if (!fitsBatch(entry, first)) continue;
      owner = mine;
      first ??= entry;
      ids.add(entry.id);
    }
    if (ids.isEmpty) return;
    final entries = {
      for (final entry in client.queue.entries)
        if (entry is PendingOp) entry.id: entry,
    };
    final result = must(
      BatchClaimed(
        clientId: owner!,
        opIds: ids,
        at: clock,
        elapsed: () => elapsed,
      ),
      'claim $ids as $owner',
    );
    final sent = result.effects.whereType<SendBatch>().single;
    final restoresWaiting = {
      for (final entry in entries.values)
        if (entry.op case PageRestoreOp(:final pagePublicId))
          entry.id: pagePublicId,
    };
    final sentBefore = <String>{};
    for (final op in sent.ops) {
      for (final MapEntry(key: restoreId, value: page)
          in restoresWaiting.entries) {
        if (op.opId != restoreId &&
            !sentBefore.contains(restoreId) &&
            (madeOrder[op.opId] ?? -1) > (madeOrder[restoreId] ?? -1) &&
            pagesNeeded(op).contains(page)) {
          throw StateError(
            '${op.opId} on $page, made after $restoreId restored that page, '
            'was sent before it',
          );
        }
      }
      sentBefore.add(op.opId);
    }
    livesSent.addAll(sent.lives);
    for (final op in sent.ops) {
      if (checkTargetOf(op) is StrategyTarget) strategyOpsSent.add(op.opId);
      if (sent.strategyLife case final life?) strategyLifeSent[op.opId] = life;
      if (sent.strategyLife case final life?
          when refusedStrategyLives.contains(life)) {
        throw StateError(
          '${op.opId} was sent naming strategy life $life after the server '
          'refused that life',
        );
      }
      if (setAsideIds.contains(op.opId)) {
        throw StateError('${op.opId} was sent after it was set aside');
      }
      if (refusedOps.contains(op.opId)) {
        throw StateError(
          '${op.opId} was sent again after the server refused it',
        );
      }
      if (heldAtCommit.contains(op.opId)) {
        throw StateError('${op.opId} was sent after its commit held it');
      }
    }
    count('ops sent naming a row life', sent.lives.length);
    if (sent.strategyLife != null) count('batches naming the strategy life');
    int? oldest;
    for (final op in sent.ops) {
      inFlightLog[op.opId] = '${op.toJson()}';
      if (!uncheckedOnTheWire(op)) continue;
      if (entries[op.opId]!.madeAs == MadeAs.checked) {
        throw StateError('${op.opId} was made checked and went out unchecked');
      }
      count('unchecked sends');
      final basis = entries[op.opId]!.basis;
      if (basis == null) {
        throw StateError('${op.opId} went out unchecked with no basis');
      }
      if (elapsed - basis.heldAt > liveFor) {
        throw StateError(
          '${op.opId} went out unchecked on a basis '
          '${elapsed - basis.heldAt} old',
        );
      }
      if (refusedLate.contains(op.opId)) {
        throw StateError(
          '${op.opId} went out unchecked again after a late refusal',
        );
      }
      if (oldest == null || basis.serverTime < oldest) {
        oldest = basis.serverTime;
      }
    }
    if ({
          for (final op in sent.ops)
            if (uncheckedOnTheWire(op)) entries[op.opId]!.basis!.serverTime,
        }.length >
        1) {
      count('batches whose live ops carry different bases');
    }
    if (sent.basis != oldest) {
      throw StateError(
        'the batch carries basis ${sent.basis}, its oldest unchecked op '
        '$oldest',
      );
    }
    inFlight.add((
      sent.attempt,
      sent.clientId,
      sent.ops,
      sent.basis,
      client.queue.session.number,
    ));
  }

  void deliver({required bool reliable}) {
    if (inFlight.isEmpty) return;
    final (attempt, owner, ops, basis, session) = inFlight.removeAt(
      random.nextInt(inFlight.length),
    );
    final roll = reliable ? 0 : random.nextInt(12);
    if (!server.exists) {
      apply(
        BatchRefused(
          attempt,
          BatchRefusal.strategyDeleted,
          point: stamps.answered,
        ),
        'refused: gone',
      );
      return;
    }
    if (namesAnotherStrategyLife(ops)) {
      count('batches refused as the strategy was replaced');
      final refused = apply(
        BatchRefused(
          attempt,
          BatchRefusal.strategyReplaced,
          point: stamps.answered,
        ),
        'refused: the strategy was replaced',
      );
      if (!lastAdmitted) {
        count('refusals stamped on an ended connection, taken as lost');
        return;
      }
      if (refused is NotApplicable) {
        count('refusals of an attempt the queue had already ended');
        return;
      }
      refusedStrategyLives.addAll([
        for (final op in ops) ?strategyLifeSent[op.opId],
      ]);
      return;
    }
    if (roll == 11) {
      if (random.nextBool()) held.add((owner, ops, basis));
      apply(
        TransportFailed(attempt, TransportFailure.network, at: clock),
        'lost $attempt',
      );
      return;
    }
    if (roll == 10) {
      final refusal = pick(const [
        BatchRefusal.upgradeRequired,
        BatchRefusal.unauthenticated,
        BatchRefusal.editAccessRemoved,
      ]);
      apply(
        BatchRefused(attempt, refusal, point: stamps.answered),
        'refused whole ${refusal.name}',
      );
      return;
    }
    if (roll == 6) {
      pass(Duration(milliseconds: 20000 + random.nextInt(9000)));
      count('calls the transport held 20 to 29 s');
    }
    final received = receive(owner, ops, basis);
    if (received == null) {
      apply(
        BatchRefused(
          attempt,
          BatchRefusal.uncheckedTooLate,
          point: stamps.answered,
        ),
        'refused late $attempt',
      );
      if (!lastAdmitted) {
        count('refusals stamped on an ended connection, taken as lost');
        return;
      }
      refusedLate.addAll([for (final op in ops) op.opId]);
      return;
    }
    final answers = received;
    final point = stampOfAnsweredBatch();
    if (roll == 9) {
      apply(
        TransportFailed(attempt, TransportFailure.timeout, at: clock),
        'timed out $attempt',
      );
      if (random.nextBool()) {
        late.addAll([for (final answer in answers) (attempt, answer, point)]);
      }
      return;
    }
    final order = [
      for (final answer in answers)
        switch (answer) {
          NoopAnswer(
            :final opId,
            :final revision,
            replay: NoopReplay.appliedWhenFirstReceived,
          )
              when teammates && random.nextInt(4) == 0 =>
            () {
              count('replays answered without a life');
              return AnswerWithoutLife(opId, revision: revision);
            }(),
          _ => answer,
        },
    ];
    if (roll == 8) order.shuffle(random);
    for (final answer in order) {
      apply(OpAnswered(attempt, answer, point: point), 'answer ${answer.opId}');
      if (roll == 7) {
        apply(
          OpAnswered(attempt, answer, point: point),
          'again ${answer.opId}',
        );
      }
    }
    apply(
      ServerTimeHeld(
        serverNow,
        at: elapsed,
        session: session,
        point: stamps.current,
      ),
      'server time $serverNow from session $session',
    );
  }

  void ownerReplaces() {
    if (server.exists && lateness.nextBool()) {
      count('reads of a strategy life answered after it was replaced');
      for (final base in [
        server.listed(),
        for (final page in server.rows.pages.take(1))
          pageReadOf(server.rows, page.publicId),
      ]) {
        readsInFlight.add((
          BaseArrived(
            base,
            session: client.queue.session.number,
            point: stampOfState(),
          ),
          'read ${subjectOf(base) ?? 'strategy'} before it was replaced',
        ));
      }
    }
    server.reupload();
    count('the strategy is replaced');
    log.add('the strategy is replaced');
  }

  void teammateReplacesARow() {
    final busy = {
      for (final op in [
        for (final entry in client.queue.entries.whereType<PendingOp>())
          entry.op,
        for (final work in client.queue.landed) work.op,
        for (final (_, _, ops, _, _) in inFlight) ...ops,
        for (final (_, ops, _) in held) ...ops,
      ])
        for (final target in [targetOf(op), checkTargetOf(op)])
          if (target case ElementTarget(:final elementPublicId))
            elementPublicId,
    };
    final shown = [
      for (final row in client.visible.elements)
        if (row is LiveElement && !busy.contains(row.publicId))
          if (server.rows.element(row.publicId) case final LiveElement live)
            if (server.rows.page(live.pagePublicId) is LivePage) live,
    ];
    if (shown.isEmpty) return;
    final row = pick(shown);
    final before = fieldsOf(server.rows);
    final deleted = applyOp(
      server.rows,
      elementDelete(
        fresh('t'),
        elementId: row.publicId,
        pageId: row.pagePublicId,
        expected: row.revision,
      ),
    );
    if (deleted is! OpApplied) return;
    server.write(deleted);
    server.purgeTombstone(row.publicId);
    final back = applyOp(
      server.rows,
      ElementAddOp(
        opId: fresh('t'),
        elementPublicId: row.publicId,
        pagePublicId: row.pagePublicId,
        payload: agentPayload(row.publicId, {
          ...row.payload.data.toJson(),
          'rotation': 135,
        }),
        sortIndex: row.sortIndex,
      ),
    );
    if (back is! OpApplied) return;
    server.write(back);
    teammateEdited = true;
    recordHistory();
    final after = fieldsOf(server.rows);
    for (final key in {...before.keys, ...after.keys}) {
      if (before[key] != after[key]) teammateWrote[key] = serverNow;
    }
    count('teammate replaces a row this device shows');
    log.add('teammate replaces ${row.publicId}');
    if (replacing.nextBool()) editBeforeReading(row.publicId);
  }

  void editBeforeReading(String elementId) {
    if (standingOf(client.queue) != Standing.good) return;
    if (client.visible.element(elementId) case final LiveElement row) {
      final opId = fresh('op');
      edit(
        movePatch(
          opId,
          elementId: elementId,
          expected: row.revision,
          rotation: 60,
        ),
      );
      claim();
      deliver(reliable: false);
      if (server.landed(opId) || server.refused(opId)) {
        count('edits of a replaced row the server answered before a read');
      }
    }
  }

  void teammateWrites() {
    final before = fieldsOf(server.rows);
    teammate();
    final after = fieldsOf(server.rows);
    for (final key in {...before.keys, ...after.keys}) {
      if (before[key] != after[key]) teammateWrote[key] = serverNow;
    }
  }

  void deliverHeld() {
    if (held.isEmpty || !server.exists) return;
    final (owner, ops, basis) = held.removeAt(random.nextInt(held.length));
    count('held calls delivered');
    log.add(
      'transport delivers a held call ${ops.map((op) => op.opId)}: '
      '${receive(owner, ops, basis) == null ? 'refused' : 'received'}',
    );
  }

  void restart() {
    for (final (_, owner, ops, basis, _) in inFlight) {
      if (random.nextBool() && server.exists) {
        receive(owner, ops, basis);
      } else if (random.nextBool()) {
        held.add((owner, ops, basis));
      }
    }
    inFlight.clear();
    late.clear();
    elapsed = Duration.zero;
    clientId = 'client-${++restarts}';
    if (random.nextInt(3) == 0) build = 'build-$restarts';
    must(AppRestarted(build: build), 'restart as $clientId on $build');
  }

  bool atAStandingRowRefusal(ArrivedBase base, ResultPoint point) {
    final state = switch (subjectOf(base)) {
      null => client.queue.shown.list,
      final page => client.queue.shown.pageRead(page),
    };
    return switch (state) {
      ReadOwed(since: AfterRefusal(visibleAt: true, point: final refused)) ||
      ReadRefused(since: AfterRefusal(visibleAt: true, point: final refused)) =>
        point.generation == refused.generation &&
            point.snapshot >= refused.snapshot,
      _ => false,
    };
  }

  void arrive(ArrivedBase base, String label, {bool reliable = false}) {
    final read = BaseArrived(
      base,
      session: client.queue.session.number,
      point: stampOfState(),
    );
    if (atAStandingRowRefusal(base, read.point)) {
      count(
        'results at or after a row refusal\'s snapshot while its debt '
        'stood',
      );
    }
    if (!reliable &&
        (base is HeaderRead || base is PageRead) &&
        lateness.nextInt(20) == 0) {
      refuse(read, label, 'came back in rows this build cannot read');
      return;
    }
    if (!reliable && lateness.nextInt(16) == 0) {
      readsInFlight.add((read, label));
      count('reads held in flight');
      return;
    }
    deliverRead(read, label, late: false, reliable: reliable);
  }

  void deliverLateRead() {
    if (readsInFlight.isEmpty) return;
    final (event, label) = readsInFlight.removeAt(
      lateness.nextInt(readsInFlight.length),
    );
    switch (event) {
      case final BaseArrived read:
        deliverRead(read, 'late $label', late: true, reliable: false);
      case final ResultRefused refusal:
        deliverRefusal(refusal, 'late $label');
      case _:
        throw StateError('$label: $event was held in flight as a read');
    }
  }

  String notTaken(Step result) => switch (result) {
    NotApplicable(:final why) => '${why.runtimeType}',
    Stepped(tookResult: true) => 'taken again at the order it holds',
    Stepped() => 'deferred',
  };

  void deliverRead(
    BaseArrived read,
    String label, {
    required bool late,
    required bool reliable,
  }) {
    final subject = subjectOf(read.base);
    final sessionBefore = sessionNumber;
    final shownBefore = client.queue.shown;
    final result = apply(read, label);
    final opened = sessionNumber != sessionBefore;
    final before = opened ? null : shownBefore.contentTakenOf(subject);
    final fenceBefore = opened ? null : shownBefore.fence;
    final mine = mirrorTaken[subject];
    final order = mirrorRead(read);
    if (result case Stepped(
      :final effects,
    ) when effects.any((effect) => effect is PageResultDeferred)) {
      if (mine == null) {
        mirrorTaken.remove(subject);
      } else {
        mirrorTaken[subject] = mine;
      }
      count('page reads deferred, moving no order');
      if (read.base is PageGone) {
        count('page-gone results deferred behind a delete made here');
      }
    }
    final shown = client.queue.shown;
    final now = shown.contentTakenOf(subject);
    final taken = order != null && now == order && now != before;
    if (now != before && (now != order || mirrorTaken[subject] == mine)) {
      throw StateError(
        '$label: the queue took ${subject ?? 'the page list'} at $now, a '
        'result the model\'s order does not take over $before',
      );
    }
    if (shown.fence != fenceBefore) {
      if (!taken || read.base is! HeaderRead || shown.fence != order) {
        throw StateError(
          '$label: the queue fenced its results at ${shown.fence}, not at a '
          'page list result it took',
        );
      }
      mirrorFence = order;
      mirrorTaken.removeWhere((subject, _) => subject != null);
      mirrorRefused.clear();
      count('the model adopted another strategy life');
    }
    final kind = subject == null ? 'list' : 'page';
    if (late) {
      if (taken) {
        count('late reads taken');
      } else {
        count('late reads not taken: ${notTaken(result)}');
        count('late $kind reads not taken: ${notTaken(result)}');
      }
    } else if (!taken) {
      count('reads not taken on arrival: ${notTaken(result)}');
    }
    if (result case Stepped()) mirror(read.base, result);
    restoresDrawnFromTheirRecord.addAll(restoresDrawnFromTheirRecordNow());
    checkRestoredContentWaitsForItsRead();
    checkItemsAgainstWhatIsKnown();
    checkDrawnStrategyHolds(label);
    checkTaken();
    final queueTook = result is Stepped && result.tookResult;
    if (!queueTook && !reliable && lateness.nextInt(3) == 0) {
      refuse(read, label, 'the queue did not take it (${notTaken(result)})');
    }
  }

  ResultOrder? mirrorRead(BaseArrived read) {
    if (!lastAdmitted) return null;
    final subject = subjectOf(read.base);
    final order = ResultOrder(
      session: sessionNumber,
      client: read.point.client,
      snapshot: read.point.snapshot,
    );
    (delivered[subject] ??= {}).add(order);
    if (mirrorFence case final fence? when order.isBefore(fence)) {
      return order;
    }
    if (mirrorTaken[subject] case final last? when !last.isBefore(order)) {
      return order;
    }
    mirrorTaken[subject] = order;
    count('results the model took');
    return order;
  }

  void refuse(BaseArrived read, String label, String why) {
    final refusal = ResultRefused(
      page: subjectOf(read.base),
      problem: 'the read $why',
      session: read.session,
      point: read.point,
    );
    if (lateness.nextBool()) {
      readsInFlight.add((refusal, 'refusal of $label'));
      count('read refusals held in flight');
      return;
    }
    deliverRefusal(refusal, 'refusal of $label');
  }

  void deliverRefusal(ResultRefused refusal, String label) {
    final sessionBefore = sessionNumber;
    final shownBefore = client.queue.shown;
    apply(refusal, label);
    mirrorRefusal(
      refusal.page,
      refusal.point,
      shownBefore,
      opened: sessionNumber != sessionBefore,
    );
    checkTaken();
  }

  void mirrorRefusal(
    String? subject,
    ResultPoint point,
    Shown shownBefore, {
    required bool opened,
  }) {
    final content = opened ? null : shownBefore.contentTakenOf(subject);
    final fence = opened ? null : shownBefore.fence;
    final order = ResultOrder(
      session: sessionNumber,
      client: point.client,
      snapshot: point.snapshot,
    );
    final last = mirrorRefused[subject];
    if (!lastAdmitted) {
      count('read refusals not taken: from an ended connection');
    } else if (fence != null && order.isBefore(fence)) {
      count('read refusals not taken: from another strategy life');
    } else if (content != null && !content.isBefore(order)) {
      count('read refusals not taken: not newer than the content taken');
    } else if (last != null && order.isBefore(last)) {
      count('read refusals not taken: older than the last refusal taken');
    } else {
      mirrorRefused[subject] = order;
      count('read refusals taken');
    }
  }

  void checkTaken({bool exact = false}) {
    final shown = client.queue.shown;
    for (final subject in {
      null,
      ...shown.pagesTaken.keys,
      ...mirrorTaken.keys,
    }) {
      final taken = shown.contentTakenOf(subject);
      final mine = mirrorTaken[subject];
      final name = subject ?? 'the page list';
      if (taken != null && !(delivered[subject]?.contains(taken) ?? false)) {
        throw StateError(
          'the queue holds $name as taken at $taken, which no result the '
          'model delivered carried',
        );
      }
      if (taken != null && (mine == null || mine.isBefore(taken))) {
        throw StateError(
          'the queue took $name at $taken, newer than the newest result '
          'the model\'s order takes, $mine',
        );
      }
      if (exact && taken != mine) {
        throw StateError(
          'after a fresh read of everything the queue holds $name at '
          '$taken and the model at $mine',
        );
      }
    }
    for (final subject in {
      null,
      ...shown.pagesRefusedAt.keys,
      ...mirrorRefused.keys,
    }) {
      final held = shown.refusedAtOf(subject);
      if (held != mirrorRefused[subject]) {
        throw StateError(
          'the queue holds ${subject ?? 'the page list'} as refused at $held, '
          'the model at ${mirrorRefused[subject]}',
        );
      }
    }
  }

  void readEverything() {
    arrive(server.listed(), 'final read strategy', reliable: true);
    final pages = {
      for (final page in server.rows.pages) page.publicId,
      ...client.queue.shown.pagesTaken.keys,
      for (final subject in mirrorTaken.keys) ?subject,
    };
    for (final page in pages) {
      arrive(
        server.rows.page(page) == null
            ? PageGone(page)
            : pageReadOf(server.rows, page),
        'final read $page',
        reliable: true,
      );
    }
    checkTaken(exact: true);
    count('ends where the queue and the model took the same results');
  }

  void mirror(ArrivedBase base, Step step) {
    if (step case Stepped(tookResult: true)) {
      client.base = switch (base) {
        HeaderRead(
          strategy: final ReadableStrategy strategy,
          :final pages,
          :final settings,
        ) =>
          StrategyRowSet(
            strategy: strategy,
            pages: pages,
            settings: settings,
            elements: client.base.elements,
            lineupGroups: client.base.lineupGroups,
          ),
        PageRead(:final page, :final elements, :final lineupGroups) => () {
          everRead.add(page.publicId);
          return StrategyRowSet(
            strategy: client.base.strategy,
            pages: client.base.pages,
            settings: client.base.settings,
            elements: [
              ...client.base.elements.where(
                (row) => row.pagePublicId != page.publicId,
              ),
              ...elements,
            ],
            lineupGroups: [
              ...client.base.lineupGroups.where(
                (row) => row.pagePublicId != page.publicId,
              ),
              ...lineupGroups,
            ],
          );
        }(),
        HeaderRead() || PageGone() || StrategyGone() => client.base,
      };
    }
    final left = switch (step) {
      Stepped(:final decisions) => pagesLeftBy(decisions),
      NotApplicable() => const <String>{},
    };
    final held = client.queue.shown.content.keys.toSet();
    client.base = StrategyRowSet(
      strategy: client.base.strategy,
      pages: client.base.pages.where((page) => !left.contains(page.publicId)),
      settings: client.base.settings.where(
        (row) => client.queue.shown.settings.containsKey(row.pagePublicId),
      ),
      elements: client.base.elements.where(
        (row) => held.contains(row.pagePublicId),
      ),
      lineupGroups: client.base.lineupGroups.where(
        (row) => held.contains(row.pagePublicId),
      ),
    );
  }

  void readHeader() {
    if (!server.exists) {
      arrive(const StrategyGone(), 'read: gone');
      return;
    }
    final rows = server.rows;
    final kept = {for (final page in rows.pages) page.publicId};
    for (final page in client.base.pages) {
      if (!kept.contains(page.publicId)) {
        arrive(PageGone(page.publicId), 'read ${page.publicId}: gone');
      }
    }
    arrive(server.listed(), 'read strategy');
  }

  void readPage(String pageId) {
    if (!server.exists) return;
    final page = server.rows.page(pageId);
    if (page == null) {
      arrive(PageGone(pageId), 'read $pageId: gone');
      return;
    }
    arrive(pageReadOf(server.rows, pageId), 'read $pageId');
  }

  String? pageHolding(Target target) => switch (target) {
    ElementTarget(:final elementPublicId) =>
      client.visible.element(elementPublicId)?.pagePublicId,
    LineupTarget(:final lineupPublicId) =>
      client.visible.lineupGroup(lineupPublicId)?.pagePublicId,
    _ => null,
  };

  Set<String> pagesTheLaneReads() => {
    openPage,
    for (final subject in resultsNeeded(client.queue, clock))
      ?switch (subject) {
        RowResult(:final page?) => page,
        RowResult(:final target) => pageHolding(target),
        PageResult(:final page) => page,
        PageListResult() => null,
      },
    for (final work in client.queue.landed) ...[
      ...pagesNeeded(work.op),
      ?pageHolding(targetOf(work.op)),
    ],
  };

  void lane() {
    switch (standingOf(client.queue)) {
      case Standing.editAccessLost:
        final confirmed = EditAccessConfirmed(
          afterAttempt: client.queue.nextAttempt - 1,
          session: client.queue.session.number,
          point: stamps.at(serverState),
        );
        switch (apply(confirmed, 'access confirmed')) {
          case NotApplicable(why: FromAnEndedSession()):
            count('access confirmed on an ended connection, read again');
          case NotApplicable(:final why):
            throw StateError('access confirmed: $why');
          case Stepped():
            break;
        }
      case Standing.upgradeRequired:
        build = 'build-up-${restarts++}';
        late.clear();
        must(AppRestarted(build: build), 'upgraded to $build');
      case Standing.good || Standing.deletedOnServer || Standing.held:
        break;
    }
    readHeader();
    for (final page in pagesTheLaneReads()) {
      readPage(page);
      if (lateness.nextInt(3) == 0) deliverLateRead();
    }
    final quiet = Tally.of(client.queue, clock).unsentWork == 0;
    if (forbidding.nextInt(quiet ? 3 : 40) != 0) return;
    readRefusedForAccess();
    if (quiet && forbidding.nextBool()) return;
    final facts = client.queue.strategy;
    if (facts.accessLostAt <= facts.accessConfirmedAt) return;
    count(
      'a read refused for access, then a list that says this account edits',
    );
    switch (apply(
      EditAccessConfirmed(
        afterAttempt: client.queue.nextAttempt - 1,
        session: client.queue.session.number,
        point: stamps.at(serverState),
      ),
      'access confirmed after a refused read',
    )) {
      case NotApplicable(why: FromAnEndedSession() || ConnectionAlreadyEnded()):
        break;
      case NotApplicable(:final why):
        throw StateError('access confirmed after a refused read: $why');
      case Stepped():
        break;
    }
  }

  void readRefusedForAccess() {
    final shownBefore = client.queue.shown;
    final owedSubjects = [
      if (shownBefore.list is ReadOwed) null,
      for (final MapEntry(:key, :value) in shownBefore.pageReads.entries)
        if (value is ReadOwed) key,
    ];
    final sessionBefore = sessionNumber;
    final point = stamps.at(serverState);
    final result = apply(
      ReadRefusedForAccess(session: client.queue.session.number, point: point),
      'a read refused for access',
    );
    if (result is Stepped) {
      for (final subject in owedSubjects) {
        mirrorRefusal(
          subject,
          point,
          shownBefore,
          opened: sessionNumber != sessionBefore,
        );
      }
    }
    checkTaken();
    switch (result) {
      case NotApplicable(:final why):
        count('reads refused for access not taken: ${why.runtimeType}');
      case Stepped(queue: final after):
        count('reads refused for access taken');
        if (after.strategy.accessLostAt <= after.strategy.accessConfirmedAt) {
          throw StateError('a read refused for access left edit access');
        }
        if (owedReads(after).length != refusedReads(after)) {
          throw StateError('a read refused for access left a read owed');
        }
        final tally = Tally.of(after, clock);
        final unsent = tally.unsentWork > 0;
        final saved =
            syncStateOf(
                  OwnedBy(modelAccount),
                  tally,
                  network: Network.online,
                  signedIn: SignedInAs(modelAccount),
                )
                is AllSaved;
        if (unsent == saved) {
          throw StateError(
            'a read refused for access with ${unsent ? '' : 'nothing '}unsent '
            'left the strategy ${saved ? 'saved' : 'outstanding'}',
          );
        }
        if (!unsent) {
          count(
            'a strategy ends with nothing outstanding after a forbidden read '
            'and nothing unsent',
          );
        }
    }
  }

  void teammate() {
    if (!server.exists) return;
    final roll = random.nextInt(40);
    if (roll == 0) {
      final trashed = [
        for (final page in server.rows.pages)
          if (page is TrashedPage) page.publicId,
      ];
      if (trashed.isEmpty) return;
      server.rows = withoutPage(server.rows, pick(trashed));
    } else if (roll == 1 && random.nextInt(8) == 0) {
      server.exists = false;
    } else {
      final live = [
        for (final row in server.rows.elements)
          if (row is LiveElement) row,
      ];
      if (live.isEmpty) return;
      final target = pick(live);
      final livePages = [
        for (final page in server.rows.pages)
          if (page is LivePage) page.publicId,
      ];
      final kind = random.nextInt(14);
      final trashedPages = [
        for (final page in server.rows.pages)
          if (page is TrashedPage) page.publicId,
      ];
      final deleting = [
        for (final entry in client.queue.entries)
          if (entry case PendingOp(
            op: PageDeleteOp(:final pagePublicId),
          ) when server.rows.page(pagePublicId) is LivePage)
            pagePublicId,
      ];
      final madeHere = [
        for (final page in livePages)
          if (page.startsWith('page-')) page,
      ];
      final aimed = deleting.isNotEmpty
          ? pick(deleting)
          : madeHere.isNotEmpty
          ? pick(madeHere)
          : pick(livePages);
      final mine = [
        for (final entry in client.queue.entries)
          if (entry case PendingOp(
            op: final ElementPatchOp op,
          ) when server.rows.element(op.elementPublicId) is LiveElement)
            op,
      ];
      final StrategyOp op = switch (kind) {
        10 || 11 when mine.isNotEmpty => sameAsMine(pick(mine), kind == 11),
        12 => settingsOn(aimed),
        13 => elementAdd(fresh('t'), elementId: fresh('t'), pageId: aimed),
        0 || 1 => ElementReorderOp(
          opId: fresh('t'),
          elementPublicId: target.publicId,
          pagePublicId: target.pagePublicId,
          sortIndex: random.nextInt(3),
          expectedElementRevision: target.revision,
        ),
        2 => elementDelete(
          fresh('t'),
          elementId: target.publicId,
          pageId: target.pagePublicId,
          expected: target.revision,
        ),
        3 when livePages.length > 1 => ElementPatchOp(
          opId: fresh('t'),
          elementPublicId: target.publicId,
          expectedElementRevision: target.revision,
          pagePublicId: pick([
            for (final page in livePages)
              if (page != target.pagePublicId) page,
          ]),
          payload: target.payload,
          sortIndex: 0,
        ),
        4 when livePages.length > 2 => pageDelete(
          fresh('t'),
          pick(livePages),
          expected: server.rows.strategy.revision,
        ),
        5 when trashedPages.isNotEmpty => PageRestoreOp(
          opId: fresh('t'),
          pagePublicId: pick(trashedPages),
        ),
        _ => movePatch(
          fresh('t'),
          elementId: target.publicId,
          expected: target.revision,
          rotation: 30,
        ),
      };
      if (applyOp(server.rows, op) case final OpApplied done) {
        server.write(done);
        count('teammate ${op.type.wireName}');
      } else {
        return;
      }
    }
    teammateDeletesAPage();
    teammateEdited = true;
    log.add('teammate acts');
  }

  void purgeAndPutBack() {
    for (final (attempt, owner, ops, basis, _) in [...inFlight]) {
      if (random.nextBool()) receive(owner, ops, basis);
      apply(
        TransportFailed(attempt, TransportFailure.network, at: clock),
        'given up across 30 days $attempt',
      );
    }
    inFlight.clear();
    recordHistory();
    final purged = [
      for (final row in server.rows.elements)
        if (row is DeletedElement) row,
    ];
    if (purged.isEmpty) return;
    server.purgeAfterThirtyDays();
    count('tombstones purged');
    for (final row in purged) {
      if (!teammates || random.nextBool()) continue;
      if (server.rows.page(row.pagePublicId) is! LivePage) continue;
      final back = ElementAddOp(
        opId: fresh('t'),
        elementPublicId: row.publicId,
        pagePublicId: row.pagePublicId,
        payload: agentPayload(row.publicId, {
          ...row.payload.data.toJson(),
          'rotation': 135,
        }),
        sortIndex: row.sortIndex,
      );
      if (applyOp(server.rows, back) case final OpApplied done) {
        server.write(done);
        teammateEdited = true;
        count('teammate puts a purged element back at revision 1');
      }
    }
    recordHistory();
  }

  StrategyOp settingsOn(String page) {
    final current = server.rows.settingsOf(page)! as ReadablePageSettings;
    count('teammate changes a page\'s settings');
    return PageSettingsPatchOp(
      opId: fresh('t'),
      pagePublicId: page,
      settings: PageSettings(
        agentSize: 1.0 + random.nextInt(3),
        abilitySize: 1.0 + random.nextInt(3),
        useNeutralTeamColors: random.nextBool(),
      ),
      expectedPageSettingsRevision: current.revision,
    );
  }

  StrategyOp sameAsMine(ElementPatchOp mine, bool alsoRotated) {
    final row = server.rows.element(mine.elementPublicId)! as LiveElement;
    final payload = mine.payload ?? row.payload;
    count(
      alsoRotated
          ? 'teammate makes this device\'s change and rotates'
          : 'teammate makes this device\'s change',
    );
    return ElementPatchOp(
      opId: fresh('t'),
      elementPublicId: row.publicId,
      expectedElementRevision: row.revision,
      pagePublicId: mine.pagePublicId,
      payload: alsoRotated
          ? agentPayload(row.publicId, {
              ...payload.data.toJson(),
              'rotation': 45,
            })
          : payload,
      sortIndex: mine.sortIndex,
    );
  }

  void userActs({required bool draining}) {
    final seen = look(client.queue, clock);
    client.queue = seen.queue;
    final views = seen.views;
    if (client.queue.strategy.setAside.count > 0 &&
        (draining || random.nextBool())) {
      apply(const UserDiscardedReplaced(), 'user discards what was set aside');
    }
    for (final entry in client.queue.entries) {
      final view = views[entry.id];
      final UserAction? action = switch ((entry, view)) {
        (
          PendingOp(),
          EntryView(state: NeedsUser(reason: RetriesExhausted())),
        ) =>
          UserRetried(entry.id),
        (PendingOp(), EntryView(state: NeedsUser())) =>
          random.nextBool() ? UserUsedCloud(entry.id) : UserDiscarded(entry.id),
        (RetiredOp(), _) => UserDiscarded(entry.id),
        _
            when standingOf(client.queue) == Standing.deletedOnServer &&
                view?.state is! Sending =>
          UserDiscarded(entry.id),
        _ => null,
      };
      if (action == null) continue;
      final forgotten = switch ((view?.state, entry)) {
        (NeedsUser(reason: WindowClosed() || WrittenLongAgo()), _) => true,
        (
          NeedsUser(reason: ChangedUnseen()),
          PendingOp(op: ElementAddOp(expectedElementRevision: _?)),
        ) =>
          jumped,
        _ => false,
      };
      if (forgotten) count('forgotten answers handed to the user');
      if (view?.state case NeedsUser(reason: RefusedAsPageDeleted())) {
        count('refused as page deleted, handed to the user');
        if (entry case PendingOp(:final op) when widening.nextBool()) {
          if (bringBackAndKeep(entry.id, op)) return;
        }
      }
      final retriedAfterTheLadder = action is UserRetried;
      if (draining && retriedAfterTheLadder) {
        count('ladders run out by lost answers, retried in the drain');
      }
      final expected = forgotten || userRemoved || retriedAfterTheLadder;
      if (draining && !expected) drainHelps++;
      if (!teammates && action is! UserRetried && !expected) {
        throw StateError(
          'the user was asked $action for ${entry.id}: '
          '${view?.state}, ${view?.holds}',
        );
      }
      if (apply(action, 'user ${action.runtimeType} ${entry.id}') is Stepped) {
        return;
      }
      if (action is UserUsedCloud) {
        apply(UserDiscarded(entry.id), 'user discards ${entry.id}');
        return;
      }
    }
  }

  void dragOn(String elementId) {
    if (client.visible.element(elementId) case final LiveElement dragged) {
      count('drags carried on before the first move was sent');
      edit(
        ElementPatchOp(
          opId: fresh('op'),
          elementPublicId: dragged.publicId,
          expectedElementRevision: dragged.revision,
          payload: agentPayload(dragged.publicId, {
            ...dragged.payload.data.toJson(),
            'position': {'dx': widening.nextInt(1000), 'dy': 0},
          }),
          sortIndex: dragged.sortIndex,
          merge: FieldMerge(fields: ['position']),
        ),
      );
    }
  }

  void recolourAfterMove(String elementId) {
    if (client.visible.element(elementId) case final LiveElement moved) {
      count('recolours made right after a move');
      edit(
        ElementPatchOp(
          opId: fresh('op'),
          elementPublicId: moved.publicId,
          expectedElementRevision: moved.revision,
          payload: agentPayload(moved.publicId, {
            ...moved.payload.data.toJson(),
            'rotation': random.nextInt(360).toDouble(),
          }),
        ),
      );
    }
  }

  void deleteAndUndoAPageWithWork() {
    final visible = client.visible;
    final withWork = [
      for (final entry in client.queue.entries.whereType<PendingOp>())
        if (entry.op case ElementPatchOp(:final elementPublicId))
          if (visible.element(elementPublicId) case LiveElement(
            :final pagePublicId,
          ) when visible.page(pagePublicId) is LivePage)
            pagePublicId,
    ];
    final live = [
      for (final page in visible.pages)
        if (page is LivePage) page.publicId,
    ];
    if (withWork.isEmpty || live.length < 2) return;
    final page = pick(withWork);
    edit(pageDelete(fresh('op'), page, expected: visible.strategy.revision));
    if (client.visible.page(page) is! TrashedPage) return;
    edit(PageRestoreOp(opId: fresh('op'), pagePublicId: page));
    count('own page deletes undone with work on the page');
    if (teammates &&
        server.exists &&
        server.rows.page(page) is LivePage &&
        widening.nextBool()) {
      final op = pageDelete(
        fresh('t'),
        page,
        expected: server.rows.strategy.revision,
      );
      if (applyOp(server.rows, op) case final OpApplied done) {
        server.write(done);
        server.deletedAt[page] = server.now;
        count('the page also deleted on the server');
      }
    }
  }

  Set<String>? _pagesOfOp(StrategyOp op) => switch (op) {
    ElementPatchOp(:final pagePublicId?) => {pagePublicId},
    _ => null,
  };

  bool bringBackAndKeep(String id, StrategyOp op) {
    final visible = client.visible;
    final offered = {
      for (final page in client.queue.shown.trashListed.entries) page.publicId,
      for (final page in visible.pages)
        if (page is TrashedPage) page.publicId,
    };
    final gone = [
      for (final page in {
        ...pagesNeeded(op),
        ...?_pagesOfOp(op),
        ?client.queue.shown.rows[targetOf(op)]?.page,
      })
        if (visible.page(page) is! LivePage && offered.contains(page)) page,
    ];
    if (gone.isEmpty) return false;
    final restore = PageRestoreOp(opId: fresh('op'), pagePublicId: pick(gone));
    if (apply(
          client.editEvent(restore),
          'user brings back ${restore.pagePublicId} for $id',
        )
        is! Stepped) {
      return false;
    }
    final replacement = switch (StrategyOp.decode({
      ...op.toJson(),
      'opId': fresh('op'),
    })) {
      Read(:final value) => value,
      CouldNotRead(:final problem) => throw StateError(problem),
    };
    switch (apply(
      UserKeptMine(
        id,
        replacement,
        authored: const AuthoredNoRow(),
        shownVersion: null,
      ),
      'user keeps $id as ${replacement.opId}',
    )) {
      case Stepped():
        count('kept after bringing the page back');
      case NotApplicable(why: PageBeingRestored()):
        count('Keep Mine refused while its page is being restored');
      case NotApplicable():
        break;
    }
    return true;
  }

  void teammateDeletesAPage() {
    if (!server.exists || widening.nextInt(10) != 0) return;
    final live = [
      for (final page in server.rows.pages)
        if (page is LivePage) page.publicId,
    ];
    if (live.length < 2) return;
    final page = live[widening.nextInt(live.length)];
    final op = pageDelete(
      fresh('t'),
      page,
      expected: server.rows.strategy.revision,
    );
    if (applyOp(server.rows, op) case final OpApplied done) {
      server.write(done);
      server.deletedAt[page] = server.now;
      count('teammate page deletes added by the widening');
    }
  }

  void stepOnce() {
    final jump = random.nextInt(400) == 0;
    if (jump) {
      jumped = true;
      purgeAndPutBack();
    }
    pass(
      jump
          ? serverRemembersAnswersFor + const Duration(hours: 1)
          : Duration(milliseconds: random.nextInt(2000)),
    );
    if (jump) held.clear();
    switch (random.nextInt(24)) {
      case < 6:
        movedJustNow = null;
        draggedJustNow = null;
        edit();
        if (movedJustNow case final moved? when widening.nextBool()) {
          recolourAfterMove(moved);
        }
        if (draggedJustNow case final dragged? when widening.nextInt(3) == 0) {
          dragOn(dragged);
        }
        if (making.nextInt(4) == 0) madeEdit();
      case 6:
        deleteAndPutBack();
      case < 10:
        claim();
      case < 14:
        deliver(reliable: false);
      case 14:
        restart();
      case 15:
        lane();
      case 16:
        if (replacing.nextInt(30) == 0) {
          ownerReplaces();
        } else if (teammates && replacing.nextInt(6) == 0) {
          teammateReplacesARow();
        } else if (teammates) {
          teammateWrites();
        }
      case 22:
        final quiet = Duration(milliseconds: 10000 + random.nextInt(35000));
        if (random.nextBool()) {
          clock = clock.add(quiet);
          count('the device slept');
          log.add('the device slept $quiet: its monotonic clock did not move');
        } else {
          pass(quiet);
          log.add('a quiet spell');
        }
      case 23:
        if (random.nextInt(8) == 0) {
          clockBack();
        } else {
          deliverHeld();
        }
      case 17:
        userActs(draining: false);
      case 18:
        if (lateness.nextBool()) {
          deliverLateRead();
        } else if (late.isNotEmpty) {
          final (attempt, answer, point) = late.removeAt(
            random.nextInt(late.length),
          );
          apply(
            OpAnswered(attempt, answer, point: point),
            'late ${answer.opId}',
          );
        }
      case 19:
        if (widening.nextInt(4) == 0) {
          deleteAndUndoAPageWithWork();
        } else {
          final pages = [for (final page in client.base.pages) page.publicId];
          if (pages.isNotEmpty) openPage = pick(pages);
        }
      case _:
        if (random.nextBool()) {
          must(const ConnectionLost(), 'connection lost');
        } else {
          reconnect();
        }
    }
  }

  void reconnect() {
    final generation = stamps.random!.nextInt(6) == 0
        ? stamps.anotherClient()
        : stamps.reconnect();
    if (stamps.random!.nextInt(3) == 0) {
      count('stamps delivered ahead of their reconnect event');
      if (server.exists) {
        arrive(server.listed(), 'read strategy ahead of $generation');
      } else {
        arrive(const StrategyGone(), 'read: gone ahead of $generation');
      }
    }
    must(ConnectionReturned(generation), 'connection returned $generation');
  }

  void clockBack() {
    final back = pick(const [Duration(seconds: 1), Duration(days: 1)]);
    clock = clock.subtract(back);
    skew += back;
    count('backward clock steps');
    log.add('the device clock moves back $back');
  }

  void drain() {
    while (readsInFlight.isNotEmpty) {
      deliverLateRead();
    }
    var idle = 0;
    String? before;
    for (
      var round = 0;
      round < 300 && client.queue.entries.isNotEmpty;
      round++
    ) {
      final views = entryViews(client.queue, clock);
      final now = [
        for (final entry in client.queue.entries)
          '${entry.id} ${views[entry.id]?.state} ${views[entry.id]?.holds}',
      ].join('; ');
      idle = now == before ? idle + 1 : 0;
      before = now;
      if (idle > 0) count('drain rounds that waited out a deadline');
      pass(Duration(minutes: min(1 << min(idle, 11), 1440)));
      lane();
      userActs(draining: true);
      claim();
      while (inFlight.isNotEmpty) {
        deliver(reliable: true);
      }
    }
    if (client.queue.entries.isNotEmpty) {
      final views = entryViews(client.queue, clock);
      throw StateError(
        'did not drain: ${[for (final entry in client.queue.entries) '${entry.id} ${views[entry.id]?.state} ${views[entry.id]?.holds}'].join('; ')} '
        'landed ${client.queue.landed}',
      );
    }
    if (!teammates && drainHelps > 0) {
      throw StateError('the drain helped the user $drainHelps times');
    }
    if (server.exists) readEverything();
    if (!teammateEdited && !userRemoved && server.exists) {
      count(
        adoptedReplacement
            ? 'end content compared after a replacement'
            : 'end content compared without a replacement',
      );
      final want = liveContent(reference);
      final got = liveContent(server.rows);
      if (!const DeepCollectionEquality().equals(want, got)) {
        final keys = {...want.keys, ...got.keys}.where(
          (key) => !const DeepCollectionEquality().equals(want[key], got[key]),
        );
        throw StateError(
          'the server does not hold the user\'s edits: '
          '${[for (final key in keys) '$key: ${want[key]} vs ${got[key]}'].join('; ')}',
        );
      }
    }
  }
}

void runSeed(int seed, int steps, {required bool folding}) {
  final model = Model(seed, teammates: seed.isOdd, folding: folding);
  try {
    model.begin();
    for (var i = 0; i < steps; i++) {
      model.stepOnce();
    }
    model.drain();
    for (final MapEntry(:key, :value) in model.stamps.made.entries) {
      count(key, value);
    }
    count(
      folding ? 'ops received, folding' : 'ops received, no folding',
      model.server.received,
    );
    count(
      'distinct restores checked on a live unread page',
      model.restoresChecked.length,
    );
    count(
      'restore drawn from its recorded row after its page left',
      model.restoresDrawnFromTheirRecord.length,
    );
  } on StateError catch (error) {
    fail(
      'seed $seed (folding: $folding) failed: ${error.message}\n'
      'rerun with CLOUD_MODEL_SEED=$seed CLOUD_MODEL_STEPS=$steps\n'
      'steps:\n${model.log.join('\n')}',
    );
  }
}

Future<Map<String, int>> _runSeeds(List<int> seeds, int steps) async {
  reached.clear();
  for (final seed in seeds) {
    runSeed(seed, steps, folding: true);
    runSeed(seed, steps, folding: false);
  }
  return reached;
}

final modelAccount = Account('model-account');

const minimums = {
  'refused as page deleted, handed to the user': 4,
  'OpAnswered': 2000,
  'TransportFailed': 200,
  'AppRestarted': 200,
  'BatchRefused': 50,
  'UserUsedCloud': 5,
  'UserDiscarded': 5,
  'removed Delivered': 1500,
  'removed FoldedInto': 10,
  'folded element.patch': 10,
  'put-backs': 100,
  'given up with its chain': 5,
  'nothing to do at another revision': 20,
  'justified rows checked against the server': 100,
  'teammate makes this device\'s change': 20,
  'teammate makes this device\'s change and rotates': 20,
  'teammate puts a purged element back at revision 1': 6,
  'ops refused as naming a row life that was replaced': 38,
  'made live: a base the held row moved past, applied unchecked': 60,
  'made checked: a base the held row moved past, held for the user': 60,
  'made live in an ended session, made checked': 300,
  'a row replaced since the draw, held for the user': 1,
  'a row deleted since the draw, held for the user': 1,
  'page reads deferred, moving no order': 8,
  'taken content checked not to go back': 100000,
  'taken content of a page not shown checked not to go back': 4000,
  'teammate replaces a row this device shows': 70,
  'edits of a replaced row the server answered before a read': 10,
  'the strategy is replaced': 5,
  'end content compared after a replacement': 5,
  'end content compared without a replacement': 80,
  'batches refused as the strategy was replaced': 35,
  'StrategySetAside': 5,
  'reads held in flight': 500,
  'late reads taken': 300,
  'late page reads not taken: OlderResult': 80,
  'late list reads not taken: OlderResult': 40,
  'late reads not taken: StartedInAnotherLife': 1,
  'late reads not taken: FromAnEndedSession': 25,
  'UserDiscardedReplaced': 5,
  'replays answered without a life': 1,
  'teammate changes a page\'s settings': 50,
  'waits for a result that a read would settle': 200,
  'unchecked sends': 11,
  'unchecked ops applied': 6,
  'ServerTimeHeld': 5000,
  'batches refused outside the window': 4,
  'batches accepted 20 to 30 s after their basis': 2,
  'held calls delivered': 200,
  'the device slept': 100,
  'calls the transport held 20 to 29 s': 100,
  'backward clock steps': 50,
  'stamps delivered ahead of their reconnect event': 400,
  'results at or after a row refusal\'s snapshot while its debt stood': 14,
  'a stamp at the snapshot already held': 3000,
  'a stamp at the snapshot held from before a reconnect': 185,
  'a new snapshot at the same time': 1500,
  'an answer before any state was applied': 100,
  'a read before any state was applied': 240,
  'an answer stamped on the connection before a reconnect': 40,
  'time went back on a new connection': 8,
  'a second client in one run': 200,
  'refusals stamped on an ended connection, taken as lost': 4,
  'ends where the queue and the model took the same results': 300,
  'the model adopted another strategy life': 50,
  'results the model took': 10000,
  'sessions opened by a stamp from a later connection': 250,
  'sessions opened, checked against the model': 2400,
  'stamped events from a session the queue no longer labels': 5,
  'reads of a strategy life answered after it was replaced': 20,
  'read refusals taken': 350,
  'read refusals not taken: not newer than the content taken': 100,
  'read refusals not taken: older than the last refusal taken': 1,
  'read refusals not taken: from an ended connection': 12,
  'restores made': 100,
  'own restores answered AppliedAnswer': 30,
  'teammate page.restore': 2,
  'distinct restores checked on a live unread page': 30,
  'restores made from the page list\'s trash': 5,
  'restore drawn from its recorded row after its page left': 20,
  'page-gone results deferred behind a delete made here': 30,
  'own restores refused not_found, then not offered': 3,
  'own unsent page deletes sent with their undo': 300,
  'a landed page add kept for its page\'s read': 6000,
  'Keep Mine refused while its page is being restored': 12,
  'items held on pages made here, checked drawn': 20000,
  'pages whose content is not known, their items checked': 4000,
  'drawn strategy revisions checked against one the server confirmed': 20000,
  'strategy-level answers replayed as applied when first sent': 40,
  'reads refused for access taken': 150,
  'a strategy ends with nothing outstanding after a forbidden read and '
          'nothing unsent':
      10,
};

void main() {
  final environment = Platform.environment;
  final steps = int.tryParse(environment['CLOUD_MODEL_STEPS'] ?? '') ?? 150;
  final one = int.tryParse(environment['CLOUD_MODEL_SEED'] ?? '');
  final seeds = int.tryParse(environment['CLOUD_MODEL_SEEDS'] ?? '') ?? 200;
  test(
    'seed 7: after the device clock moves back a day, a retry waiting out its '
    'backoff goes, so the queue drains',
    () {
      runSeed(7, 150, folding: true);
      runSeed(7, 150, folding: false);
    },
  );

  test('seed 560: a page renamed after a page this user deleted reads as gone, '
      'the answer to the delete lost, is not asked about', () {
    reached.clear();
    runSeed(560, 150, folding: true);
    runSeed(560, 150, folding: false);
    expect(
      reached['page-gone results deferred behind a delete made here'],
      greaterThanOrEqualTo(1),
    );
  });

  test('the seeds past sweeps failed keep every edit and end where the '
      'user meant', () {
    reached.clear();
    for (final seed in const [
      12524,
      13710,
      72928,
      73591,
      73913,
      75805,
      79102,
      81670,
      82519,
      86692,
      92459,
      92913,
      93367,
      93819,
      96275,
      96707,
      98563,
      98769,
      99139,
      32125,
    ]) {
      runSeed(seed, 150, folding: true);
      runSeed(seed, 150, folding: false);
    }
    for (final what in const [
      'refusals of an attempt the queue had already ended',
      'items held on pages made here for a life since replaced',
      'items added here and moved to another page by a teammate',
    ]) {
      expect(reached[what], greaterThanOrEqualTo(1), reason: what);
    }
  });

  final sweepFrom = int.tryParse(environment['CLOUD_MODEL_FIRST_SEED'] ?? '');
  if (sweepFrom != null) {
    test('a sweep of $seeds seeds from $sweepFrom fails only where it is known '
        'to', () {
      final known = knownFailures();
      final unknown = <String>[];
      final fixed = <int>[];
      for (var seed = sweepFrom; seed < sweepFrom + seeds; seed++) {
        final failed = <String>[];
        for (final folding in [true, false]) {
          try {
            runSeed(seed, steps, folding: folding);
          } on TestFailure catch (failure) {
            failed.add((failure.message ?? '').split('\n').first.trim());
          }
        }
        switch ((known[seed], failed)) {
          case ((:final cause, failsWith: _)?, []):
            fixed.add(seed);
            stdout.writeln('SWEEP seed $seed passes, known for: $cause');
          case ((:final cause, failsWith: _)?, _):
            stdout.writeln('SWEEP seed $seed fails as known: $cause');
            for (final failure in failed) {
              stdout.writeln('SWEEP   $failure');
            }
          case (null, []):
            break;
          case (null, _):
            unknown.addAll(failed);
            for (final failure in failed) {
              stdout.writeln('SWEEP $failure');
            }
        }
      }
      expect(fixed, isEmpty, reason: 'remove these from $knownFailuresFile');
      expect(unknown, isEmpty);
    });
    return;
  }

  final known = knownFailures();
  for (final MapEntry(key: seed, value: (:cause, :failsWith))
      in known.entries) {
    test('seed $seed still fails as registered, for: $cause', () {
      final failed = <bool, String>{};
      for (final folding in [true, false]) {
        try {
          runSeed(seed, steps, folding: folding);
        } on TestFailure catch (failure) {
          failed[folding] = failure.message ?? '';
        }
      }
      expect(
        failed,
        isNotEmpty,
        reason:
            'seed $seed passes with and without folding: remove it from '
            '$knownFailuresFile',
      );
      for (final MapEntry(key: folding, value: message) in failed.entries) {
        expect(
          message,
          contains(failsWith),
          reason:
              'seed $seed (folding: $folding) fails otherwise than '
              'registered: register what it fails with now',
        );
      }
    });
  }

  test('smoke: random interleavings keep every edit and end where the user '
      'meant', () {
    for (final seed in const [1, 2, 3, 4]) {
      if (known.containsKey(seed)) continue;
      runSeed(seed, 80, folding: true);
      runSeed(seed, 80, folding: false);
    }
  });

  test('random interleavings keep every edit and end where the user '
      'meant', () async {
    final picked = one == null
        ? [
            for (var s = 1; s <= seeds; s++)
              if (!known.containsKey(s)) s,
          ]
        : [one];
    final reached = await runSeedsOnAllCores(picked, steps, _runSeeds);
    if (environment['CLOUD_MODEL_COUNTS'] == '1') {
      for (final MapEntry(:key, :value) in reached.entries) {
        stdout.writeln('$key: $value');
      }
    }
    if (one != null) return;
    expect([
      for (final MapEntry(key: what, value: least) in minimums.entries)
        if ((reached[what] ?? 0) < least)
          '$what: ${reached[what] ?? 0} of $least',
    ], isEmpty);
  }, timeout: const Timeout(Duration(minutes: 20)), tags: ['stress', 'queue-model']);
}

Set<String> pagesLeftBy(List<RowDecision> decisions) {
  final last = <String, RowDecision>{};
  for (final decision in decisions) {
    switch (decision) {
      case PageLeft(:final page):
        last[page] = decision;
      case RowTaken(row: PageRow(:final publicId)):
        last[publicId] = decision;
      case _:
        break;
    }
  }
  return {
    for (final MapEntry(:key, :value) in last.entries)
      if (value is PageLeft) key,
  };
}

CloudQueue withoutRestoredRows(CloudQueue queue) => CloudQueue(
  entries: [
    for (final entry in queue.entries)
      switch (entry) {
        PendingOp(authored: final AuthoredRow row) => entry.copyWith(
          authored: AuthoredRow(
            revision: row.revision,
            life: row.life,
            digest: row.digest,
            payloadVersion: row.payloadVersion,
            produces: row.produces,
            movedRow: row.movedRow,
          ),
        ),
        _ => entry,
      },
  ],
  attempts: queue.attempts,
  landed: [
    for (final work in queue.landed)
      LandedWork(
        attempt: work.attempt,
        position: work.position,
        op: work.op,
        revision: work.revision,
        life: work.life,
        shape: work.shape,
        own: work.own,
        firstSentAt: work.firstSentAt,
        produced: work.produced,
        movedRow: work.movedRow,
        shownWithout: work.shownWithout,
        answeredAt: work.answeredAt,
      ),
  ],
  nextAttempt: queue.nextAttempt,
  nextSession: queue.nextSession,
  shown: queue.shown,
  strategy: queue.strategy,
  session: queue.session,
);

const knownFailuresFile = 'test/cloud_model_known_failures.json';

typedef KnownFailure = ({String cause, String failsWith});

Map<int, KnownFailure> knownFailures() => {
  for (final entry
      in jsonDecode(File(knownFailuresFile).readAsStringSync()) as List)
    (entry as Map<String, Object?>)['seed']! as int: (
      cause: entry['cause']! as String,
      failsWith: entry['failsWith']! as String,
    ),
};

bool uncheckedOnTheWire(StrategyOp op) => switch (op.toJson()) {
  {
    'type': 'element.patch' || 'lineup.patch',
    'merge': final Map<String, Object?> merge,
  } =>
    !merge.containsKey('base'),
  {'type': 'element.delete' || 'lineup.delete', 'lastWriterWins': true} => true,
  _ => false,
};

Map<(Target, String), String> fieldsOf(StrategyRowSet rows) => {
  for (final (target, row) in [
    for (final row in rows.elements)
      (ElementTarget(row.publicId) as Target, row),
    for (final row in rows.lineupGroups) (LineupTarget(row.publicId), row),
  ]) ...{
    (target, '*'): '${row.runtimeType}',
    if (row.toJson() case {
      'payload': {'data': final Map<String, Object?> data},
    })
      for (final MapEntry(:key, :value) in data.entries)
        (target, key): '$value',
  },
};

Map<Target, int> revisionsOf(StrategyRowSet rows) => {
  const StrategyTarget(): rows.strategy.revision,
  for (final page in rows.pages)
    PageTarget(page.publicId): ?revisionOfRowForTest(page),
  for (final settings in rows.settings)
    SettingsTarget(settings.pagePublicId): ?revisionOfRowForTest(settings),
  for (final row in rows.elements)
    ElementTarget(row.publicId): ?revisionOfRowForTest(row),
  for (final row in rows.lineupGroups)
    LineupTarget(row.publicId): ?revisionOfRowForTest(row),
};

Row? rowOf(StrategyRows rows, Target target) => switch (target) {
  StrategyTarget() => rows.strategy,
  PageTarget(:final pagePublicId) => rows.page(pagePublicId),
  SettingsTarget(:final pagePublicId) => rows.settingsOf(pagePublicId),
  ElementTarget(:final elementPublicId) => rows.element(elementPublicId),
  LineupTarget(:final lineupPublicId) => rows.lineupGroup(lineupPublicId),
};
