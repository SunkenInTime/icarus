import 'package:collection/collection.dart';

import '../digest.dart';
import '../json.dart';
import '../ops.dart';
import '../outcome.dart';
import '../rows.dart';
import '../wire.dart';
import 'account.dart';
import 'events.dart';
import 'op_facts.dart';
import 'pending.dart';
import 'pictures.dart';
import 'shown.dart';
import 'version.dart';

const cloudRowVersion = 1;

const shownResultsVersion = 2;

T? _named<T extends Enum>(JsonFields fields, String key, List<T> values) {
  final found = values.asNameMap()[fields.json[key]];
  if (found == null) fields.reject('expected "$key" to be a known name');
  return found;
}

void _versioned(JsonFields fields, String what) {
  if (fields.whole('version') != cloudRowVersion) {
    fields.reject('a $what version this build does not read');
  }
}

int _millis(DateTime time) => time.millisecondsSinceEpoch;

const _latestStoredTime = latestTime - 366 * Duration.millisecondsPerDay;

bool _isTime(Object? raw) =>
    raw is num && isSafeWhole(raw) && raw.abs() <= _latestStoredTime;

DateTime _timeAt(JsonFields fields, String key) => switch (fields.json[key]) {
  final num raw when _isTime(raw) => _time(raw),
  _ => () {
    fields.reject('a time out of range for "$key"');
    return DateTime.utc(1970);
  }(),
};

DateTime _time(num value) =>
    DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true);

Map<String, Object?> entryToJson(QueueEntry entry) => switch (entry) {
  PendingOp() => {
    'version': cloudRowVersion,
    'kind': 'op',
    'op': entry.op.toJson(),
    'scope': switch (entry.scope) {
      StrategyWide() => {'strategy': true},
      OnPage(:final pagePublicId) => {'page': pagePublicId},
      Moving(:final from, :final to) => {'from': from, 'to': to},
    },
    'authored': switch (entry.authored) {
      final AuthoredRow row => _rowToJson(row),
      KeptOverServer(:final revision, :final life) => {
        'keptOverServer': revision,
        'life': ?life,
      },
      AuthoredNoRow(:final produces) => {
        'noRow': true,
        if (produces != null) 'produces': _producedToJson(produces),
      },
      AuthoredUnreadable() => {'unreadable': true},
    },
    'authoredIn': entry.authoredIn,
    'authoredAt': _millis(entry.authoredAt),
    'retriedAfter': entry.retriedAfter,
    'work': switch (entry.work) {
      OpWork() => 'op',
      CheckedDelete(:final seen) => {'checkedDelete': _seenToJson(seen)},
    },
    'refusal': switch (entry.refusal) {
      NotRefused() => null,
      RefusedWith(:final refusal) => _refusalToJson(refusal),
      ConflictedAtCommit(:final reason) => {'atCommit': reason.wireName},
    },
    if (entry.window is WindowPassed) 'windowPassed': true,
    if (entry.behindOwn) 'behindOwn': true,
    if (entry.basis case final basis?)
      'basis': {
        'serverTime': _timeToJson(basis.serverTime),
        'heldAtMicros': basis.heldAt.inMicroseconds,
      },
    'strategyLife': ?entry.strategyLife,
    if (entry.madeAs != MadeAs.unmarked) 'madeAs': entry.madeAs.name,
  },
  RetiredOp(:final opId, :final clientId, :final landing, :final stored) => {
    'version': cloudRowVersion,
    'kind': 'retired',
    'opId': opId,
    'clientId': clientId,
    'landing': landing.name,
    'stored': plainJson(stored),
  },
};

Map<String, Object?> _seenToJson(SeenPage seen) => {
  'pageDigest': seen.pageDigest,
  'pageRevision': seen.pageRevision,
  'content': switch (seen.content) {
    ContentNeverRead() => null,
    ContentSeen(:final digests) => [
      for (final MapEntry(:key, :value) in digests.entries) ['$key', value],
    ],
  },
};

int? _lifeOf(JsonFields fields) =>
    fields.has('life') ? fields.whole('life') : null;

Map<String, Object?> _rowToJson(AuthoredRow row) => {
  'revision': row.revision,
  'life': ?row.life,
  'digest': row.digest,
  'payloadVersion': ?row.payloadVersion,
  if (row.produces case final produces?) 'produces': _producedToJson(produces),
  if (row.movedRow case final moved?) 'movedRow': moved.toJson(),
  if (row.restoredRow case final restored?) 'restoredRow': restored.toJson(),
};

Row? Function() _movedRowOf(JsonFields fields) {
  if (!fields.has('movedRow')) return () => null;
  final everywhere = RowSpot(names: (_) => true);
  final admitted = admit(canonicalJson(fields.json['movedRow']));
  final Row? row = switch (ElementRow.parse(
    admitted,
    spot: everywhere,
    page: everywhere,
    canRead: (_) => true,
  )) {
    Placed(row: final LiveElement row) => row,
    _ => switch (LineupGroupRow.parse(
      admitted,
      spot: everywhere,
      page: everywhere,
      strategy: everywhere,
      canRead: (_) => true,
    )) {
      Placed(row: final LiveLineupGroup row) => row,
      _ => null,
    },
  };
  if (row == null) fields.reject('an unreadable moved row');
  return () => row;
}

TrashedPage? Function() _restoredRowOf(JsonFields fields) {
  if (!fields.has('restoredRow')) return () => null;
  final everywhere = RowSpot(names: (_) => true);
  final row = switch (PageRow.parse(
    admit(canonicalJson(fields.json['restoredRow'])),
    spot: everywhere,
    strategy: everywhere,
  )) {
    Placed(row: final TrashedPage row) => row,
    _ => null,
  };
  if (row == null) fields.reject('an unreadable restored row');
  return () => row;
}

Map<String, Object?> _producedToJson(ProducedRow row) => {
  'page': ?row.page,
  'revision': row.revision,
  'life': ?row.life,
  'digest': row.digest,
  if (!row.justifies) 'justifies': false,
};

Decoded<ProducedRow> _producedRow(Object? json) =>
    JsonFields.read(json, 'produced row', (fields) {
      final page = switch (fields.json['page']) {
        null => null,
        final String page => page,
        _ => () {
          fields.reject('an unreadable page');
          return null;
        }(),
      };
      final revision = fields.whole('revision');
      if (revision < 1) fields.reject('revisions start at 1');
      final digest = fields.string('digest');
      final life = _lifeOf(fields);
      final justifies = switch (fields.json['justifies']) {
        null => true,
        false => false,
        _ => () {
          fields.reject('an unreadable flag');
          return true;
        }(),
      };
      return () => ProducedRow(
        page: page,
        revision: revision,
        life: life,
        digest: digest,
        justifies: justifies,
      );
    });

ProducedRow? Function() _producesOfKey(JsonFields fields, String key) {
  if (!fields.has(key)) return () => null;
  final produces = fields.decoded(key, _producedRow);
  return () => produces;
}

Map<String, Object?> _refusalToJson(ServerRefusal refusal) => switch (refusal) {
  RejectedByServer(:final reason, :final current) => {
    'rejected': reason.wireName,
    if (current case ServerSnapshot(
      :final target,
      :final revision,
      :final life,
      :final value,
    ))
      'current': {
        'target': target.name,
        'revision': revision,
        'life': ?life,
        'value': value.toJson(),
      },
  },
  AnsweredWithoutLife(:final revision) => {'withoutLife': revision ?? true},
  FailedOnServer(:final code, :final message) => {
    'failed': '$code',
    'message': message,
  },
};

Decoded<QueueEntry> decodeEntry(
  int place,
  Object? json, {
  required bool sendable,
}) => JsonFields.read(json, 'pending entry', (fields) {
  _versioned(fields, 'entry');
  switch (fields.json['kind']) {
    case 'retired':
      final opId = fields.string('opId');
      final clientId = fields.string('clientId');
      final landing = _named(fields, 'landing', Landing.values);
      final stored = fields.json['stored'];
      return () => RetiredOp(
        place: place,
        opId: opId,
        clientId: clientId,
        landing: landing!,
        stored: plainJson(stored),
      );
    case 'op':
      final op = fields.decoded('op', StrategyOp.decode);
      final scope = fields.decoded('scope', _scope);
      final authored = fields.decoded('authored', _authored);
      final authoredIn = fields.whole('authoredIn');
      final authoredAt = _timeAt(fields, 'authoredAt');
      if (authoredIn < 0) fields.reject('a negative session number');
      final retriedAfter = fields.whole('retriedAfter');
      if (retriedAfter < 0) fields.reject('a negative attempt number');
      final refused = fields.json['refusal'] == null
          ? const NotRefused()
          : fields.decoded('refusal', _refusal);
      final windowPassed = switch (fields.json['windowPassed']) {
        null => false,
        true => true,
        _ => () {
          fields.reject('an unreadable window');
          return false;
        }(),
      };
      final Work? work = switch ((fields.json['work'], op)) {
        ('op', final op?) => OpWork(op),
        ({'checkedDelete': final Object? check}, final PageDeleteOp delete) =>
          switch (_seen(adoptJson(check))) {
            Read(:final value) => CheckedDelete(delete, value),
            CouldNotRead() => null,
          },
        _ => null,
      };
      if (work == null) fields.reject('work that does not fit its op');
      if (sendable && op != null && scope != null && !scopeFits(op, scope)) {
        fields.reject('a scope or field base that does not fit its op');
      }
      final strategyLife = fields.has('strategyLife')
          ? fields.whole('strategyLife')
          : null;
      final madeAs = fields.has('madeAs')
          ? _named(fields, 'madeAs', MadeAs.values)
          : MadeAs.unmarked;
      final behindOwn = switch (fields.json['behindOwn']) {
        null => false,
        true => true,
        _ => () {
          fields.reject('an unreadable flag');
          return false;
        }(),
      };
      final basis = switch (fields.json['basis']) {
        null => null,
        {
          'serverTime': final Object serverTime,
          'heldAtMicros': final int heldAt,
        }
            when _timeFrom(serverTime) != null =>
          ServerTimeBasis(
            _timeFrom(serverTime)!,
            heldAt: Duration(microseconds: heldAt),
          ),
        _ => () {
          fields.reject('an unreadable basis');
          return null;
        }(),
      };
      return () => PendingOp(
        basis: basis,
        behindOwn: behindOwn,
        place: place,
        work: work!,
        scope: scope!,
        authored: authored!,
        authoredIn: authoredIn,
        authoredAt: authoredAt,
        refusal: refused!,
        retriedAfter: retriedAfter,
        window: windowPassed ? const WindowPassed() : const WindowOpen(),
        strategyLife: strategyLife,
        madeAs: madeAs!,
      );
    default:
      fields.reject('an entry kind this build does not read');
      return () => throw StateError('rejected');
  }
});

Decoded<Scope> _scope(Object? json) => JsonFields.read(json, 'scope', (fields) {
  if (fields.has('page')) {
    final page = fields.string('page');
    return () => OnPage(page);
  }
  if (fields.has('from')) {
    final from = fields.string('from');
    final to = fields.string('to');
    return () => Moving(from: from, to: to);
  }
  if (fields.json['strategy'] != true) fields.reject('expected a scope');
  return () => const StrategyWide();
});

Decoded<Authored> _authored(Object? json) =>
    JsonFields.read(json, 'authored', (fields) {
      if (fields.json['noRow'] == true) {
        final produces = _producesOfKey(fields, 'produces');
        return () => AuthoredNoRow(produces: produces());
      }
      if (fields.json['unreadable'] == true) {
        return () => const AuthoredUnreadable();
      }
      if (fields.has('keptOverServer')) {
        final revision = fields.whole('keptOverServer');
        if (revision < 1) fields.reject('revisions start at 1');
        final life = _lifeOf(fields);
        return () => KeptOverServer(revision, life: life);
      }
      return _authoredRowOf(fields);
    });

AuthoredRow Function() _authoredRowOf(JsonFields fields) {
  final revision = fields.whole('revision');
  final life = _lifeOf(fields);
  final digest = fields.string('digest');
  final payloadVersion = fields.has('payloadVersion')
      ? fields.whole('payloadVersion')
      : null;
  final produces = _producesOfKey(fields, 'produces');
  final movedRow = _movedRowOf(fields);
  final restoredRow = _restoredRowOf(fields);
  return () => AuthoredRow(
    revision: revision,
    life: life,
    digest: digest,
    payloadVersion: payloadVersion,
    produces: produces(),
    movedRow: movedRow(),
    restoredRow: restoredRow(),
  );
}

SeenPart? _part(Object? name) => switch (name) {
  'settings' => const SeenSettings(),
  final String name when name.startsWith('element:') => SeenElement(
    name.substring('element:'.length),
  ),
  final String name when name.startsWith('lineup:') => SeenLineupGroup(
    name.substring('lineup:'.length),
  ),
  _ => null,
};

Map<SeenPart, String>? _digests(Object? raw) {
  if (raw is! List<Object?>) return null;
  final digests = <SeenPart, String>{};
  for (final pair in raw) {
    if (pair case [final Object? name, final String digest]) {
      final part = _part(name);
      if (part == null || digests.containsKey(part)) return null;
      digests[part] = digest;
    } else {
      return null;
    }
  }
  return digests;
}

Decoded<SeenPage> _seen(Object? json) => JsonFields.read(json, 'seen page', (
  fields,
) {
  final pageDigest = fields.string('pageDigest');
  final pageRevision = fields.whole('pageRevision');
  final content = fields.json['content'];
  final digests = content == null ? null : _digests(content);
  if (content != null && digests == null) {
    fields.reject('unreadable seen content');
  }
  return () => SeenPage(
    pageDigest: pageDigest,
    pageRevision: pageRevision,
    content: digests == null ? const ContentNeverRead() : ContentSeen(digests),
  );
});

Decoded<RefusalRecord> _refusal(Object? json) =>
    JsonFields.read(json, 'refusal', (fields) {
      if (fields.has('atCommit')) {
        final reason = RejectionReason.values
            .where((reason) => reason.wireName == fields.json['atCommit'])
            .firstOrNull;
        if (reason == null) fields.reject('an unknown conflict');
        return () => ConflictedAtCommit(reason!);
      }
      if (fields.has('rejected')) {
        final reason = RejectionReason.values
            .where((reason) => reason.wireName == fields.json['rejected'])
            .firstOrNull;
        if (reason == null) fields.reject('an unknown rejection');
        final ServerCopy current = switch (fields.json['current']) {
          {
                    'target': final String target,
                    'revision': final num revision,
                    'value': final Map<String, Object?> value,
                  } &&
                  final copy
              when isSafeWhole(revision) &&
                  SnapshotTarget.values.asNameMap().containsKey(target) &&
                  (copy['life'] == null || isSafeWhole(copy['life'])) =>
            ServerSnapshot(
              target: SnapshotTarget.values.asNameMap()[target]!,
              revision: revision.toInt(),
              life: (copy['life'] as num?)?.toInt(),
              value: value,
            ),
          null => const NoServerCopy(),
          _ => () {
            fields.reject('an unreadable server copy');
            return const NoServerCopy();
          }(),
        };
        return () => RefusedWith(RejectedByServer(reason!, current));
      }
      if (fields.has('withoutLife')) {
        final revision = switch (fields.json['withoutLife']) {
          true => null,
          _ => fields.whole('withoutLife'),
        };
        return () => RefusedWith(AnsweredWithoutLife(revision));
      }
      final code = fields.string('failed');
      final message = fields.string('message');
      return () => RefusedWith(
        FailedOnServer(switch (FailureCode.values
            .where((known) => known.wireName == code)
            .firstOrNull) {
          final known? => KnownFailure(known),
          null => OtherFailure(code),
        }, message),
      );
    });

sealed class EntriesReading {
  const EntriesReading();
}

final class EntriesRead extends EntriesReading {
  EntriesRead(List<QueueEntry> entries) : entries = List.unmodifiable(entries);

  final List<QueueEntry> entries;
}

final class EntriesUnreadable extends EntriesReading {
  const EntriesUnreadable(this.place, this.problem);

  final int place;
  final String problem;
}

EntriesReading entriesFrom(Iterable<(int, String)> stored) {
  final seen = <String>{};
  final entries = <QueueEntry>[];
  for (final (place, text) in [
    ...stored,
  ]..sort((a, b) => a.$1.compareTo(b.$1))) {
    final reading = _fromText(
      text,
      (json) => decodeEntry(place, json, sendable: true),
    );
    switch (reading) {
      case CloudRowRead(value: final entry) when seen.add(entry.id):
        entries.add(entry);
      case CloudRowRead():
        return EntriesUnreadable(place, 'an op id another entry already holds');
      case CloudRowUnreadable(:final problem):
        return EntriesUnreadable(place, problem);
    }
  }
  return EntriesRead(entries);
}

Map<String, Object?> attemptToJson(AttemptFact attempt) => {
  'version': cloudRowVersion,
  'clientId': attempt.clientId,
  'build': attempt.build,
  'at': _millis(attempt.at),
  'ops': [for (final op in attempt.ops) op.toJson()],
  'outcome': switch (attempt.outcome) {
    AttemptOpen() => 'open',
    AttemptReleased() => 'released',
    AttemptFailed(:final cause, :final at) => {
      'failed': switch (cause) {
        TransportCut(:final failure) => failure.name,
        AppClosedWhileSending() => 'appClosed',
      },
      'at': _millis(at),
    },
    AttemptRefusedWhole(:final refusal, :final at) => {
      'refused': refusal.name,
      'at': ?switch (at) {
        final at? => _millis(at),
        null => null,
      },
    },
  },
};

sealed class CloudRowReading<T> {
  const CloudRowReading();
}

final class CloudRowRead<T> extends CloudRowReading<T> {
  const CloudRowRead(this.value);

  final T value;
}

final class CloudRowUnreadable<T> extends CloudRowReading<T> {
  const CloudRowUnreadable(this.problem);

  final String problem;
}

CloudRowReading<T> _fromText<T>(
  String text,
  Decoded<T> Function(Object? json) decode,
) => switch (admit(text)) {
  NotAdmitted(:final problem) => CloudRowUnreadable(problem),
  Admitted(:final json) => switch (decode(json)) {
    Read(:final value) => CloudRowRead(value),
    CouldNotRead(:final problem) => CloudRowUnreadable(problem),
  },
};

AttemptOutcome? _outcome(Object? raw) => switch (raw) {
  'open' => const AttemptOpen(),
  'released' => const AttemptReleased(),
  {'failed': 'appClosed', 'at': final num at} when _isTime(at) => AttemptFailed(
    const AppClosedWhileSending(),
    _time(at),
  ),
  {'failed': final String name, 'at': final num at}
      when _isTime(at) &&
          TransportFailure.values.asNameMap().containsKey(name) =>
    AttemptFailed(
      TransportCut(TransportFailure.values.asNameMap()[name]!),
      _time(at),
    ),
  {'refused': final String name, 'at': final num at}
      when BatchRefusal.values.asNameMap().containsKey(name) && _isTime(at) =>
    AttemptRefusedWhole(BatchRefusal.values.asNameMap()[name]!, at: _time(at)),
  {'refused': final String name}
      when BatchRefusal.values.asNameMap().containsKey(name) =>
    AttemptRefusedWhole(BatchRefusal.values.asNameMap()[name]!),
  _ => null,
};

CloudRowReading<AttemptFact> attemptFromText(int number, String text) =>
    _fromText(
      text,
      (json) => JsonFields.read(json, 'attempt', (fields) {
        _versioned(fields, 'attempt');
        if (number < 1) fields.reject('attempts are numbered from 1');
        final clientId = fields.string('clientId');
        final build = fields.string('build');
        final at = _timeAt(fields, 'at');
        final ops = <StrategyOp>[];
        final ids = <String>{};
        if (fields.json['ops'] case final List<Object?> list
            when list.isNotEmpty) {
          for (final raw in list) {
            switch (StrategyOp.decode(adoptJson(raw))) {
              case Read(:final value) when ids.add(value.opId):
                ops.add(value);
              case Read():
                fields.reject('an op sent twice in one attempt');
              case CouldNotRead(:final problem):
                fields.reject(problem);
            }
          }
        } else {
          fields.reject('expected the ops it sent');
        }
        final outcome = _outcome(fields.json['outcome']);
        if (outcome == null) {
          fields.reject('an attempt outcome this build does not read');
        }
        return () => AttemptFact(
          number: number,
          clientId: clientId,
          build: build,
          at: at,
          ops: ops,
          outcome: outcome!,
        );
      }),
    );

final class CloudFacts {
  const CloudFacts(this.owner, this.facts, {this.role = const RoleUnknown()});

  final Account owner;
  final StrategyFacts facts;
  final StrategyRole role;

  @override
  bool operator ==(Object other) =>
      other is CloudFacts &&
      other.owner == owner &&
      other.facts == facts &&
      other.role == role;

  @override
  int get hashCode => Object.hash(owner, facts, role);
}

Map<String, Object?> factsToJson(
  Account owner,
  StrategyFacts facts, {
  StrategyRole role = const RoleUnknown(),
}) => {
  'version': cloudRowVersion,
  'account': owner.subject,
  if (role case RoleKnown(:final role)) 'role': role.name,
  'presence': facts.presence.name,
  'accessLostAt': facts.accessLostAt,
  'accessConfirmedAt': facts.accessConfirmedAt,
  if (facts.upgradeTold case UpgradeToldTo(:final build, :final attempt))
    'upgradeTold': {'build': build, 'attempt': attempt},
  if (facts.setAside case SetAside(:final generations))
    'setAside': [
      for (final SetAsideGeneration(:writtenIn, :replacedBy, :entries)
          in generations)
        {
          'writtenIn': ?writtenIn,
          'replacedBy': replacedBy,
          'entries': [
            for (final entry in entries)
              {'place': entry.place, 'entry': entryToJson(entry)},
          ],
        },
    ],
};

CloudOwner ownerFromText(String text) => switch (admit(text)) {
  NotAdmitted() => const OwnerUnreadable(),
  Admitted(:final json) => switch (JsonFields.read(json, 'cloud facts', (
    fields,
  ) {
    final account = fields.string('account');
    if (account.isEmpty) fields.reject('expected the account the work is for');
    return () => account;
  })) {
    Read(:final value) => OwnedBy(Account(value)),
    CouldNotRead() => const OwnerUnreadable(),
  },
};

CloudRowReading<CloudFacts> factsFromText(String text) => _fromText(
  text,
  (json) => JsonFields.read(json, 'cloud facts', (fields) {
    _versioned(fields, 'cloud facts');
    final account = fields.string('account');
    if (account.isEmpty) fields.reject('expected the account the work is for');
    final presence = _named(fields, 'presence', Presence.values);
    final lost = fields.whole('accessLostAt');
    final confirmed = fields.whole('accessConfirmedAt');
    if (lost < 0 || confirmed < 0) fields.reject('a negative attempt number');
    final UpgradeTold upgrade = switch (fields.json['upgradeTold']) {
      null => const NoUpgradeTold(),
      {'build': final String build, 'attempt': final num attempt}
          when isSafeWhole(attempt) && attempt >= 0 =>
        UpgradeToldTo(build, attempt: attempt.toInt()),
      _ => () {
        fields.reject('an unreadable upgrade request');
        return const NoUpgradeTold();
      }(),
    };
    final setAside = switch (fields.json['setAside']) {
      null => const NothingSetAside(),
      final Object raw => _setAside(raw),
    };
    if (setAside == null) fields.reject('an unreadable set-aside record');
    final role = StrategyRole.ofWire(fields.json['role']);
    return () => CloudFacts(
      Account(account),
      StrategyFacts(
        presence: presence!,
        accessLostAt: lost,
        accessConfirmedAt: confirmed,
        upgradeTold: upgrade,
        setAside: setAside!,
      ),
      role: role,
    );
  }),
);

SetAside? _setAside(Object raw) {
  if (raw is! List<Object?> || raw.isEmpty) return null;
  final generations = <SetAsideGeneration>[];
  for (final each in raw) {
    final generation = each == null ? null : _generation(each);
    if (generation == null) return null;
    generations.add(generation);
  }
  return SetAside(generations);
}

SetAsideGeneration? _generation(Object raw) {
  if (raw case {
    'replacedBy': final num replacedBy,
    'entries': final List<Object?> stored,
  } when isSafeWhole(replacedBy)) {
    final writtenIn = raw['writtenIn'];
    if (writtenIn != null && !isSafeWhole(writtenIn)) return null;
    final entries = <QueueEntry>[];
    for (final each in stored) {
      if (each case {
        'place': final num place,
        'entry': final Object? json,
      } when isSafeWhole(place)) {
        switch (decodeEntry(place.toInt(), json, sendable: false)) {
          case Read(:final value):
            entries.add(value);
          case CouldNotRead():
            return null;
        }
      } else {
        return null;
      }
    }
    return SetAsideGeneration(
      writtenIn: (writtenIn as num?)?.toInt(),
      replacedBy: replacedBy.toInt(),
      entries: entries,
    );
  }
  return null;
}

final class StoredPictures {
  StoredPictures(this.page, Map<String, PictureAsset> pictures)
    : pictures = Map.unmodifiable(pictures);

  final String page;
  final Map<String, PictureAsset> pictures;

  @override
  bool operator ==(Object other) =>
      other is StoredPictures &&
      other.page == page &&
      samePictures(other.pictures, pictures);

  @override
  int get hashCode => Object.hash(page, pictures.length);
}

Map<String, Object?> picturesToJson(StoredPictures stored) => {
  'version': cloudRowVersion,
  'page': stored.page,
  'pictures': {
    for (final MapEntry(key: id, value: picture) in stored.pictures.entries)
      id: {
        'provider': picture.provider,
        'uploadStatus': picture.uploadStatus,
        'fileExtension': picture.fileExtension,
        'mimeType': ?picture.mimeType,
        'width': ?picture.width,
        'height': ?picture.height,
        'byteSize': ?picture.byteSize,
        'uploadedAt': ?picture.uploadedAt?.millisecondsSinceEpoch,
        'url': ?picture.url,
        'legacyStoragePath': ?picture.legacyStoragePath,
      },
  },
};

CloudRowReading<StoredPictures> picturesFromText(String text) => _fromText(
  text,
  (json) => JsonFields.read(json, 'pictures', (fields) {
    _versioned(fields, 'pictures');
    final page = fields.string('page');
    final pictures = <String, PictureAsset>{};
    if (fields.json['pictures'] case final Map<String, Object?> stored) {
      for (final MapEntry(key: id, value: raw) in stored.entries) {
        switch (JsonFields.read(raw, 'picture $id', _picture)) {
          case Read(:final value):
            pictures[id] = value;
          case CouldNotRead(:final problem):
            fields.reject(problem);
        }
      }
    } else {
      fields.reject('expected the pictures of the page');
    }
    return () => StoredPictures(page, pictures);
  }),
);

PictureAsset Function() _picture(JsonFields fields) {
  final provider = fields.string('provider');
  final uploadStatus = fields.string('uploadStatus');
  final fileExtension = fields.string('fileExtension');
  final mimeType = fields.optionalString('mimeType');
  final width = fields.optionalWhole('width');
  final height = fields.optionalWhole('height');
  final byteSize = fields.optionalWhole('byteSize');
  final uploadedAt = fields.optionalTime('uploadedAt');
  final url = fields.optionalString('url');
  final legacyStoragePath = fields.optionalString('legacyStoragePath');
  return () => PictureAsset(
    provider: provider,
    uploadStatus: uploadStatus,
    fileExtension: fileExtension,
    mimeType: mimeType,
    width: width,
    height: height,
    byteSize: byteSize,
    uploadedAt: uploadedAt,
    url: url,
    legacyStoragePath: legacyStoragePath,
  );
}

final class Counters {
  const Counters({required this.nextAttempt, required this.nextSession});

  final int nextAttempt;
  final int nextSession;

  @override
  bool operator ==(Object other) =>
      other is Counters &&
      other.nextAttempt == nextAttempt &&
      other.nextSession == nextSession;

  @override
  int get hashCode => Object.hash(nextAttempt, nextSession);
}

Map<String, Object?> countersToJson(Counters counters) => {
  'version': cloudRowVersion,
  'nextAttempt': counters.nextAttempt,
  'nextSession': counters.nextSession,
};

CloudRowReading<Counters> countersFromText(String text) => _fromText(
  text,
  (json) => JsonFields.read(json, 'counters', (fields) {
    _versioned(fields, 'counters');
    final nextAttempt = fields.whole('nextAttempt');
    final nextSession = fields.whole('nextSession');
    if (nextAttempt < 1 || nextSession < 1) {
      fields.reject('counters start at 1');
    }
    return () => Counters(nextAttempt: nextAttempt, nextSession: nextSession);
  }),
);

Map<String, Object?> landedToJson(LandedWork work) => {
  'version': cloudRowVersion,
  'op': work.op.toJson(),
  'revision': work.revision,
  'life': ?work.life,
  'shape': work.shape.name,
  'own': work.own,
  'firstSentAt': _millis(work.firstSentAt),
  if (work.produced case final produced?) 'produced': _producedToJson(produced),
  if (work.movedRow case final moved?) 'movedRow': moved.toJson(),
  if (work.restoredRow case final restored?) 'restoredRow': restored.toJson(),
  if (work.shownWithout) 'shownWithout': true,
  if (work.answeredAt != LandedWork.answeredBeforeAnyResult)
    'answeredAt': _answerToJson(work.answeredAt),
};

CloudRowReading<LandedWork> landedFromText(
  int attempt,
  int position,
  String text,
) => _fromText(
  text,
  (json) => JsonFields.read(json, 'landed work', (fields) {
    _versioned(fields, 'landed work');
    if (attempt < 1 || position < 0) fields.reject('an impossible landing');
    final op = fields.decoded('op', StrategyOp.decode);
    final revision = fields.whole('revision');
    if (revision < 1) fields.reject('revisions start at 1');
    final life = _lifeOf(fields);
    final shape = _named(fields, 'shape', LandedShape.values);
    final own = switch (fields.json['own']) {
      final bool own => own,
      _ => () {
        fields.reject('expected whether the write was this device\'s');
        return false;
      }(),
    };
    final firstSentAt = _timeAt(fields, 'firstSentAt');
    final movedRow = _movedRowOf(fields);
    final restoredRow = _restoredRowOf(fields);
    final produced = _producesOfKey(fields, 'produced');
    final shownWithout = switch (fields.json['shownWithout']) {
      null => false,
      true => true,
      _ => () {
        fields.reject('an unreadable flag');
        return false;
      }(),
    };
    final answeredAt = fields.has('answeredAt')
        ? _answerFrom(fields.json['answeredAt'])
        : LandedWork.answeredBeforeAnyResult;
    if (answeredAt == null) fields.reject('an unreadable answer point');
    return () => LandedWork(
      answeredAt: answeredAt!,
      own: own,
      firstSentAt: firstSentAt,
      movedRow: movedRow(),
      restoredRow: restoredRow(),
      produced: produced(),
      shownWithout: shownWithout,
      attempt: attempt,
      position: position,
      op: op!,
      revision: revision,
      life: life,
      shape: shape!,
    );
  }),
);

String _targetKey(Target target) => switch (target) {
  StrategyTarget() => 'strategy',
  PageTarget(:final pagePublicId) => 'page:$pagePublicId',
  SettingsTarget(:final pagePublicId) => 'settings:$pagePublicId',
  ElementTarget(:final elementPublicId) => 'element:$elementPublicId',
  LineupTarget(:final lineupPublicId) => 'lineup:$lineupPublicId',
};

Target? _target(Object? key) => switch (key) {
  'strategy' => const StrategyTarget(),
  final String key when key.startsWith('page:') => PageTarget(
    key.substring('page:'.length),
  ),
  final String key when key.startsWith('settings:') => SettingsTarget(
    key.substring('settings:'.length),
  ),
  final String key when key.startsWith('element:') => ElementTarget(
    key.substring('element:'.length),
  ),
  final String key when key.startsWith('lineup:') => LineupTarget(
    key.substring('lineup:'.length),
  ),
  _ => null,
};

List<Object?> _shownRow(String key, ShownRow row) => [
  key,
  row.page,
  row.revision,
  row.digest,
];

(String, ShownRow)? _shownRowFrom(Object? raw) => switch (raw) {
  [
    final String key,
    final String page,
    final Object? revision,
    final String digest,
  ]
      when revision == null || (revision is num && isSafeWhole(revision)) =>
    (
      key,
      ShownRow(
        page: page,
        revision: (revision as num?)?.toInt(),
        digest: digest,
      ),
    ),
  _ => null,
};

Map<String, int> _livesOf(Map<String, ShownRow> rows) => {
  for (final MapEntry(:key, :value) in rows.entries) key: ?value.life,
};

Map<String, int>? _livesFrom(Object? raw) => switch (raw) {
  null => const {},
  final Map<String, Object?> lives
      when lives.values.every((life) => life is num && isSafeWhole(life)) =>
    {
      for (final MapEntry(:key, :value) in lives.entries)
        key: (value! as num).toInt(),
    },
  _ => null,
};

Map<String, ShownRow> _withLives(
  Map<String, ShownRow> rows,
  Map<String, int> lives,
) => {
  for (final MapEntry(:key, :value) in rows.entries)
    key: ShownRow(
      page: value.page,
      revision: value.revision,
      digest: value.digest,
      life: lives[key],
    ),
};

sealed class ShownPiece {
  const ShownPiece();
}

final class ListPiece extends ShownPiece {
  const ListPiece();

  @override
  bool operator ==(Object other) => other is ListPiece;

  @override
  int get hashCode => (ListPiece).hashCode;

  @override
  String toString() => 'the page list';
}

final class PagePiece extends ShownPiece {
  const PagePiece(this.page);

  final String page;

  @override
  bool operator ==(Object other) => other is PagePiece && other.page == page;

  @override
  int get hashCode => Object.hash(PagePiece, page);

  @override
  String toString() => 'page $page';
}

final class ItemsPiece extends ShownPiece {
  const ItemsPiece(this.piece);

  final String piece;

  @override
  bool operator ==(Object other) => other is ItemsPiece && other.piece == piece;

  @override
  int get hashCode => Object.hash(ItemsPiece, piece);

  @override
  String toString() => 'items $piece';
}

const shownPieceDigits = 2;

ItemsPiece _pieceOf(Target item) =>
    ItemsPiece(digestOf(_targetKey(item)).substring(0, shownPieceDigits));

typedef ShownPieces = ({
  Map<ShownPiece, Map<String, Object?>?> pieces,
  Map<ItemsPiece, Set<Target>> members,
});

Map<ShownPiece, Map<String, Object?>> shownToGroups(Shown shown) => {
  for (final MapEntry(:key, :value) in shownPiecesOf(shown).pieces.entries)
    key: value!,
};

ShownPieces shownPiecesOf(Shown shown) {
  final members = <ItemsPiece, Set<Target>>{};
  for (final item in {
    for (final target in shown.rows.keys)
      if (_isItem(target)) target,
    for (final target in shown.highest.keys)
      if (_isItem(target)) target,
    for (final content in shown.content.values)
      for (final part in content.keys) ?_itemOf(part),
  }) {
    (members[_pieceOf(item)] ??= {}).add(item);
  }
  final contentOf = <Target, List<(String, String)>>{};
  for (final MapEntry(key: page, value: content) in shown.content.entries) {
    for (final MapEntry(key: part, value: digest) in content.entries) {
      if (_itemOf(part) case final item?) {
        (contentOf[item] ??= []).add((page, digest));
      }
    }
  }
  return (
    pieces: {
      const ListPiece(): _headerGroup(shown, members.keys),
      for (final page in _groupPages(shown))
        PagePiece(page): _pageGroup(shown, page),
      for (final MapEntry(key: piece, value: items) in members.entries)
        piece: _itemsPiece(shown, items, (item) => contentOf[item] ?? const []),
    },
    members: members,
  );
}

ShownPieces shownPiecesSince(
  Shown before,
  Shown after,
  Map<ItemsPiece, Set<Target>> members,
) {
  final pagesBefore = _groupPages(before);
  final pagesAfter = _groupPages(after);
  final changed = <Target>{};
  void differing<V>(Map<Target, V> was, Map<Target, V> now) {
    if (identical(was, now)) return;
    shownWork.itemsCompared += now.length + was.length;
    for (final MapEntry(:key, :value) in now.entries) {
      if (!_isItem(key)) continue;
      final held = was[key];
      if (!identical(held, value) && held != value) changed.add(key);
    }
    for (final key in was.keys) {
      if (_isItem(key) && !now.containsKey(key)) changed.add(key);
    }
  }

  differing(before.rows, after.rows);
  differing(before.highest, after.highest);
  for (final page in {...before.content.keys, ...after.content.keys}) {
    final was = before.content[page];
    final now = after.content[page];
    if (identical(was, now)) continue;
    shownWork.itemsCompared += (now?.length ?? 0) + (was?.length ?? 0);
    for (final MapEntry(:key, :value) in (now ?? const {}).entries) {
      if (was?[key] != value) changed.addAll([?_itemOf(key)]);
    }
    for (final key in (was ?? const {}).keys) {
      if (now == null || !now.containsKey(key)) {
        changed.addAll([?_itemOf(key)]);
      }
    }
  }
  final moved = <ItemsPiece, Set<Target>>{};
  for (final item in changed) {
    final piece = _pieceOf(item);
    final now = moved[piece] ??= {...?members[piece]};
    if (_holds(after, item)) {
      now.add(item);
    } else {
      now.remove(item);
    }
  }
  List<(String, String)> contentOf(Target item) {
    final part = _partOfItem(item);
    return [
      for (final MapEntry(key: page, value: content) in after.content.entries)
        if (content[part] case final digest?) (page, digest),
    ];
  }

  final named = {...members.keys};
  for (final MapEntry(key: piece, value: items) in moved.entries) {
    items.isEmpty ? named.remove(piece) : named.add(piece);
  }
  final namesChanged =
      named.length != members.length || !named.every(members.containsKey);
  return (
    pieces: {
      if (namesChanged || !_sameHeader(before, after))
        const ListPiece(): _headerGroup(after, named),
      for (final page in pagesAfter)
        if (!pagesBefore.contains(page) || !_samePage(before, after, page))
          PagePiece(page): _pageGroup(after, page),
      for (final page in pagesBefore)
        if (!pagesAfter.contains(page)) PagePiece(page): null,
      for (final MapEntry(key: piece, value: items) in moved.entries)
        piece: items.isEmpty ? null : _itemsPiece(after, items, contentOf),
    },
    members: moved,
  );
}

Set<String> _groupPages(Shown shown) => {
  ...shown.content.keys,
  for (final MapEntry(:key, :value) in shown.pageReads.entries)
    if (isDebt(value)) key,
};

bool _isItem(Target target) =>
    target is ElementTarget || target is LineupTarget;

Target? _itemOf(SeenPart part) => switch (part) {
  SeenElement(:final id) => ElementTarget(id),
  SeenLineupGroup(:final id) => LineupTarget(id),
  SeenSettings() => null,
};

SeenPart _partOfItem(Target item) => switch (item) {
  ElementTarget(:final elementPublicId) => SeenElement(elementPublicId),
  LineupTarget(:final lineupPublicId) => SeenLineupGroup(lineupPublicId),
  _ => throw StateError('$item is not an item'),
};

bool _holds(Shown shown, Target item) =>
    shown.rows.containsKey(item) ||
    shown.highest.containsKey(item) ||
    shown.content.values.any(
      (content) => content.containsKey(_partOfItem(item)),
    );

Iterable<MapEntry<Target, Version>> _listHighest(Shown shown) =>
    shown.highest.entries.where((entry) => !_isItem(entry.key));

bool _sameInOrder<K, V>(Map<K, V>? left, Map<K, V>? right) {
  if (identical(left, right)) return true;
  if (left == null || right == null || left.length != right.length) {
    return false;
  }
  return _sameEntries(left.entries, right.entries);
}

bool _sameEntries<K, V>(
  Iterable<MapEntry<K, V>> left,
  Iterable<MapEntry<K, V>> right,
) {
  final others = right.iterator;
  for (final MapEntry(:key, :value) in left) {
    if (!others.moveNext() ||
        others.current.key != key ||
        others.current.value != value) {
      return false;
    }
  }
  return !others.moveNext();
}

bool _sameHeader(Shown before, Shown after) =>
    before.strategy == after.strategy &&
    before.list == after.list &&
    _sameInOrder(before.pages, after.pages) &&
    _sameInOrder(before.settings, after.settings) &&
    (identical(before.highest, after.highest) ||
        _sameListHighest(before, after)) &&
    before.trashListed == after.trashListed &&
    before.confirmedStrategy == after.confirmedStrategy;

bool _sameListHighest(Shown before, Shown after) {
  shownWork.highestCompared += before.highest.length + after.highest.length;
  return _sameEntries(_listHighest(before), _listHighest(after));
}

bool _samePage(Shown before, Shown after, String page) =>
    before.pageRead(page) == after.pageRead(page) &&
    before.content.containsKey(page) == after.content.containsKey(page);

Map<String, Object?> _headerGroup(Shown shown, Iterable<ItemsPiece> items) => {
  'version': shownResultsVersion,
  'strategy': [
    if (shown.strategy case final strategy?) _shownRow('strategy', strategy),
  ],
  'pages': [
    for (final MapEntry(:key, :value) in shown.pages.entries)
      _shownRow(key, value),
  ],
  'settings': [
    for (final MapEntry(:key, :value) in shown.settings.entries)
      _shownRow(key, value),
  ],
  'highest': [
    for (final MapEntry(:key, :value) in _listHighest(shown))
      [_targetKey(key), value.revisionOnTheWire],
  ],
  'lives': ?_unlessEmpty({
    'strategy': _livesOf({'strategy': ?shown.strategy}),
    'pages': _livesOf(shown.pages),
    'settings': _livesOf(shown.settings),
    'highest': {
      for (final MapEntry(:key, :value) in _listHighest(shown))
        _targetKey(key): ?value.lifeOnTheWire,
    },
  }),
  'read': ?_readToJson(shown.list),
  if (shown.confirmedStrategy case final floor?)
    'confirmedStrategy': [floor.revisionOnTheWire, floor.lifeOnTheWire],
  'items': [for (final piece in items) piece.piece]..sort(),
  ...switch (shown.trashListed) {
    TrashNotKnown() => const {},
    TrashKnown(:final pages) => {
      'trash': [for (final page in pages) page.toJson()],
    },
    TrashUnreadable(:final problem) => {'trashUnreadable': problem},
  },
};

Map<String, Object?> _pageGroup(Shown shown, String page) => {
  'version': shownResultsVersion,
  'page': page,
  if (shown.content.containsKey(page)) 'contentShown': true,
  'read': ?_readToJson(shown.pageRead(page)),
};

Map<String, Object?> _itemsPiece(
  Shown shown,
  Iterable<Target> items,
  List<(String, String)> Function(Target item) contentOf,
) => {
  'version': shownResultsVersion,
  'items': [
    for (final item in [...items]..sort(_byKey))
      [
        _targetKey(item),
        switch (shown.rows[item]) {
          final row? => [row.page, row.revision, row.digest, row.life],
          null => null,
        },
        switch (shown.highest[item]) {
          final version? => [version.revisionOnTheWire, version.lifeOnTheWire],
          null => null,
        },
        [
          for (final (page, digest) in [
            ...contentOf(item),
          ]..sort((a, b) => a.$1.compareTo(b.$1)))
            [page, digest],
        ],
      ],
  ],
};

int _byKey(Target a, Target b) => _targetKey(a).compareTo(_targetKey(b));

Object? _readToJson(ReadState state) => switch (state) {
  ReadOwed(:final unlessLife, :final namedLife, :final since) => {
    'owedSince': _debtToJson(since),
    'unless': ?unlessLife,
    'named': ?namedLife,
  },
  ReadRefused(
    :final problem,
    :final unlessLife,
    :final namedLife,
    :final since,
  ) =>
    {
      'refused': problem,
      'unless': ?unlessLife,
      'named': ?namedLife,
      'since': _debtToJson(since),
    },
  NotReadThisSession() || ReadThisSession() => null,
};

Map<String, Object?> _startToJson(ResultOrder start) => {
  'session': start.session,
  'client': start.client,
  'snapshot': start.snapshot,
};

bool _countable(Object? value) =>
    value is num && isSafeWhole(value) && value >= 0;

Object _timeToJson(int time) => '$time';

int? _timeFrom(Object? raw) => switch (raw) {
  final String text when RegExp(r'^(0|[1-9][0-9]{0,18})$').hasMatch(text) =>
    int.tryParse(text),
  final num time when isSafeWhole(time) && time >= 0 => time.toInt(),
  _ => null,
};

Map<String, Object?> _answerToJson(AfterAnswer answer) => {
  ..._startToJson(answer.order),
  if (answer.serverTime case final time?) 'time': _timeToJson(time),
};

AfterAnswer? _answerFrom(Object? raw) => switch (raw) {
  {'time': final Object? time} when _timeFrom(time) != null =>
    switch (_startFrom({
      for (final MapEntry(:key, :value) in raw.entries)
        if (key != 'time') key: value,
    })) {
      final order? => AfterAnswer(order, serverTime: _timeFrom(time)),
      null => null,
    },
  {'time': _} => null,
  _ => switch (_startFrom(raw)) {
    final order? => AfterAnswer(order),
    null => null,
  },
};

Object? _debtToJson(PaidBy debt) => switch (debt) {
  AllOf(:final each) => {
    'allOf': [for (final one in each) _debtToJson(one)],
  },
  ResultAtOrAfter(:final order) => _startToJson(order),
  AfterAnswer() => {'afterAnswer': _answerToJson(debt)},
  AfterRefusal(
    :final session,
    :final point,
    :final visibleAt,
    :final evidence,
  ) =>
    {
      'afterRefusal': {
        'session': session,
        'client': point.client,
        'connection': point.connection,
        'snapshot': point.snapshot,
        if (point.serverTime case final time?) 'time': _timeToJson(time),
        if (visibleAt) 'visibleAt': true,
        'evidence': ?switch (evidence) {
          RowAtLeast(:final target, :final life, :final revision) => {
            'row': _targetKey(target),
            'life': ?life,
            'revision': revision,
          },
          StrategyLifeAtLeast(:final life) => {'strategyLife': life},
          null => null,
        },
      },
    },
};

PaidBy? _debtFrom(Object? raw) => switch (raw) {
  {'allOf': final List<Object?> each} when raw.length == 1 && each.length > 1 =>
    switch ([for (final one in each) _debtFrom(one)]) {
      final debts when debts.every((debt) => debt != null && debt is! AllOf) =>
        debts.nonNulls.reduce(both),
      _ => null,
    },
  {'afterAnswer': final Object? answer} when raw.length == 1 => _answerFrom(
    answer,
  ),
  {'afterRefusal': final Map<Object?, Object?> refusal} when raw.length == 1 =>
    _refusalFrom(refusal),
  _ => switch (_startFrom(raw)) {
    final order? => ResultAtOrAfter(order),
    null => null,
  },
};

const _refusalKeys = {
  'session',
  'client',
  'connection',
  'snapshot',
  'time',
  'visibleAt',
  'evidence',
};

AfterRefusal? _refusalFrom(Map<Object?, Object?> raw) => switch (raw) {
  {
    'session': final num session,
    'client': final num client,
    'connection': final num connection,
    'snapshot': final num snapshot,
  }
      when [session, client, connection, snapshot].every(_countable) &&
          (raw['visibleAt'] == null || raw['visibleAt'] == true) &&
          raw.keys.every(_refusalKeys.contains) &&
          (raw['time'] == null || _timeFrom(raw['time']) != null) &&
          (!raw.containsKey('evidence') ||
              _evidenceFrom(raw['evidence']) != null) =>
    AfterRefusal(
      session: session.toInt(),
      point: ResultPoint(
        client: client.toInt(),
        connection: connection.toInt(),
        snapshot: snapshot.toInt(),
        serverTime: _timeFrom(raw['time']),
      ),
      visibleAt: raw['visibleAt'] == true,
      evidence: raw.containsKey('evidence')
          ? _evidenceFrom(raw['evidence'])
          : null,
    ),
  _ => null,
};

bool _optionalWhole(Object? value) =>
    value == null || (value is num && isSafeWhole(value));

Evidence? _evidenceFrom(Object? raw) => switch (raw) {
  {'strategyLife': final num life} when raw.length == 1 && isSafeWhole(life) =>
    StrategyLifeAtLeast(life.toInt()),
  {'row': final Object? key, 'revision': final num revision}
      when isSafeWhole(revision) &&
          _optionalWhole(raw['life']) &&
          raw.keys.every({'row', 'life', 'revision'}.contains) =>
    switch (_target(key)) {
      final target? => RowAtLeast(
        target,
        life: (raw['life'] as num?)?.toInt(),
        revision: revision.toInt(),
      ),
      null => null,
    },
  _ => null,
};

ResultOrder? _startFrom(Object? raw) => switch (raw) {
  {
    'session': final num session,
    'client': final num client,
    'snapshot': final num snapshot,
  }
      when raw.length == 3 &&
          _countable(session) &&
          _countable(client) &&
          _countable(snapshot) =>
    ResultOrder(
      session: session.toInt(),
      client: client.toInt(),
      snapshot: snapshot.toInt(),
    ),
  {'session': final num session, 'step': final num step}
      when raw.length == 2 && _countable(session) && _countable(step) =>
    ResultOrder(session: session.toInt(), client: 0, snapshot: 0),
  _ => null,
};

int? _namedFrom(Map<Object?, Object?> raw) => switch (raw['named']) {
  final num life when isSafeWhole(life) => life.toInt(),
  _ => null,
};

ReadState? _readFrom(Object? raw) => switch (raw) {
  {'named': final Object? named} when named is! num || !isSafeWhole(named) =>
    null,
  {'owedSince': _, 'named': _} => switch (_readFrom({
    for (final MapEntry(:key, :value) in raw.entries)
      if (key != 'named') key: value,
  })) {
    ReadOwed(:final unlessLife, :final since) => ReadOwed(
      unlessLife: unlessLife,
      namedLife: _namedFrom(raw),
      since: since,
    ),
    _ => null,
  },
  {'refused': _, 'named': _} => switch (_readFrom({
    for (final MapEntry(:key, :value) in raw.entries)
      if (key != 'named') key: value,
  })) {
    ReadRefused(:final problem, :final unlessLife, :final since) => ReadRefused(
      problem,
      unlessLife: unlessLife,
      namedLife: _namedFrom(raw),
      since: since,
    ),
    _ => null,
  },
  null => const NotReadThisSession(),
  'owed' => const ReadOwed(since: ResultAtOrAfter.anyResult),
  {'owedUnless': final num life} when isSafeWhole(life) && raw.length == 1 =>
    ReadOwed(unlessLife: life.toInt(), since: ResultAtOrAfter.anyResult),
  {'owedSince': final Object? since} => switch ((
    _debtFrom(since),
    raw['unless'],
    raw.length,
  )) {
    (final since?, null, 1) => ReadOwed(since: since),
    (final since?, final num life, 2) when isSafeWhole(life) => ReadOwed(
      unlessLife: life.toInt(),
      since: since,
    ),
    _ => null,
  },
  {'refused': final String problem} => switch ((
    raw.containsKey('since')
        ? _debtFrom(raw['since'])
        : ResultAtOrAfter.anyResult,
    raw['unless'],
    raw.containsKey('unless'),
  )) {
    (final since?, null, false) => ReadRefused(problem, since: since),
    (final since?, final num life, true) when isSafeWhole(life) => ReadRefused(
      problem,
      unlessLife: life.toInt(),
      since: since,
    ),
    _ => null,
  },
  _ => null,
};

Map<String, Object?>? _unlessEmpty(Map<String, Object?> lives) =>
    lives.values.every((value) => value is Map && value.isEmpty) ||
        lives.isEmpty
    ? null
    : lives;

sealed class ShownReading {
  const ShownReading();
}

final class ShownRead extends ShownReading {
  const ShownRead(this.shown);

  final Shown shown;
}

final class ShownUnreadable extends ShownReading {
  const ShownUnreadable(this.piece, this.problem);

  final ShownPiece piece;
  final String problem;
}

bool shownPieceReadsBack(ShownPiece piece, String text) => switch (piece) {
  ItemsPiece() => switch (admit(text)) {
    Admitted(:final json) => _itemsFrom(plainJson(json)) != null,
    NotAdmitted() => false,
  },
  ListPiece() ||
  PagePiece() => shownFromGroups({piece: text}, alone: true) is ShownRead,
};

ShownReading shownFromGroups(
  Map<ShownPiece, String> pieces, {
  bool alone = false,
}) {
  final texts = <String?, String>{
    for (final MapEntry(:key, :value) in pieces.entries)
      if (key case ListPiece())
        null: value
      else if (key case PagePiece(:final page))
        page: value,
  };
  final items = <ItemsPiece, String>{
    for (final MapEntry(:key, :value) in pieces.entries)
      if (key case final ItemsPiece piece) piece: value,
  };
  int? form;
  var named = <String>{};
  final contentShown = <String>{};
  ShownRow? strategy;
  final pages = <String, ShownRow>{};
  final settings = <String, ShownRow>{};
  final highest = <Target, Version>{};
  final content = <String, Map<SeenPart, String>>{};
  final rows = <Target, ShownRow>{};
  ReadState list = const NotReadThisSession();
  final pageReads = <String, ReadState>{};
  TrashListed trash = const TrashNotKnown();
  Version? confirmedStrategy;
  for (final MapEntry(key: group, value: text) in texts.entries) {
    final reading = _fromText<void>(
      text,
      (json) => JsonFields.read(json, 'shown results', (fields) {
        final version = fields.whole('version');
        if (version != cloudRowVersion && version != shownResultsVersion) {
          fields.reject('a shown results version this build does not read');
        }
        if (form != null && version != form) {
          fields.reject('stored results of two versions');
        }
        final old = version == cloudRowVersion;
        if (group == null) {
          final lives = switch (fields.json['lives']) {
            null => const <String, Object?>{},
            final Map<String, Object?> lives => lives,
            _ => null,
          };
          if (lives == null) fields.reject('unreadable lives');
          final strategyLives = _livesFrom(lives?['strategy']);
          final pageLives = _livesFrom(lives?['pages']);
          final settingsLives = _livesFrom(lives?['settings']);
          final highestLives = _livesFrom(lives?['highest']);
          if (strategyLives == null ||
              pageLives == null ||
              settingsLives == null ||
              highestLives == null) {
            fields.reject('unreadable lives');
          }
          final strategyRows = _shownRows(fields.json['strategy']);
          if (strategyRows == null ||
              strategyRows.keys.any((key) => key != 'strategy')) {
            fields.reject('an unreadable strategy row');
          }
          final owed = _readFrom(fields.json['read']);
          if (owed == null) fields.reject('an unreadable page list debt');
          final pageRows = _shownRows(fields.json['pages']);
          final settingsRows = _shownRows(fields.json['settings']);
          final tops = _highest(fields.json['highest']);
          final listedTrash = _trashFrom(
            fields.json['trash'],
            fields.json['trashUnreadable'],
          );
          if (pageRows == null || settingsRows == null || tops == null) {
            fields.reject('unreadable shown rows');
          }
          if (!old && (tops?.keys.any(_isItem) ?? false)) {
            fields.reject('an item kept with the page list');
          }
          final confirmed = _confirmedFrom(fields.json['confirmedStrategy']);
          if (confirmed == null) {
            fields.reject('an unreadable confirmed strategy revision');
          }
          final pieceNames = old
              ? const <String>[]
              : _namesFrom(fields.json['items']);
          if (pieceNames == null) fields.reject('unreadable item piece names');
          return () {
            form = version;
            confirmedStrategy = confirmed!.floor;
            named = {...?pieceNames};
            list = owed!;
            trash = listedTrash;
            strategy = _withLives(strategyRows!, strategyLives!)['strategy'];
            pages.addAll(_withLives(pageRows!, pageLives!));
            settings.addAll(_withLives(settingsRows!, settingsLives!));
            highest.addAll({
              for (final MapEntry(:key, :value) in tops!.entries)
                key: Version(
                  value.revisionOnTheWire,
                  life: highestLives![_targetKey(key)],
                ),
            });
          };
        }
        if (fields.json['page'] != group) fields.reject('another page');
        final pageOwed = _readFrom(fields.json['read']);
        if (pageOwed == null) fields.reject('an unreadable page debt');
        if (!old) {
          final shown = fields.json['contentShown'];
          if (shown != null && shown != true) {
            fields.reject('unreadable shown content');
          }
          if (fields.json.keys.any(
            (key) => !const {
              'version',
              'page',
              'contentShown',
              'read',
            }.contains(key),
          )) {
            fields.reject('a field this build does not read');
          }
          return () {
            form = version;
            if (shown == true) contentShown.add(group);
            if (isDebt(pageOwed!)) pageReads[group] = pageOwed;
          };
        }
        final raw = fields.json['content'];
        final digests = raw == null ? null : _digests(raw);
        if (raw != null && digests == null) {
          fields.reject('unreadable shown content');
        }
        if (digests?.keys.any((part) => _itemOf(part) == null) ?? false) {
          fields.reject('shown content that is not an item');
        }
        final rowLives = _livesFrom(fields.json['lives']);
        if (rowLives == null) fields.reject('unreadable lives');
        final read = _shownRows(fields.json['rows']);
        final found = read == null
            ? null
            : _withLives(read, rowLives ?? const {});
        final targets = found == null
            ? null
            : {
                for (final MapEntry(:key, :value) in found.entries)
                  _target(key): value,
              };
        if (targets == null ||
            targets.keys.any((target) => target == null) ||
            targets.values.any((row) => row.page != group)) {
          fields.reject('unreadable shown rows');
        }
        if (targets != null && targets.keys.any(rows.containsKey)) {
          fields.reject('a shown row stored in two page groups');
        }
        return () {
          form = version;
          if (digests != null) content[group] = digests;
          if (isDebt(pageOwed!)) pageReads[group] = pageOwed;
          rows.addAll({
            for (final MapEntry(:key, :value) in targets!.entries) key!: value,
          });
        };
      }),
    );
    switch (reading) {
      case CloudRowRead():
        break;
      case CloudRowUnreadable(:final problem):
        return ShownUnreadable(
          group == null ? const ListPiece() : PagePiece(group),
          problem,
        );
    }
  }
  final inPieces = <Target>{};
  final contentOf = <String, Map<SeenPart, String>>{};
  for (final MapEntry(key: piece, value: text) in items.entries) {
    final reading = _fromText<void>(text, (json) {
      final found = _itemsFrom(plainJson(json));
      if (found == null) return CouldNotRead(json, 'unreadable shown items');
      if (form == cloudRowVersion) {
        return CouldNotRead(json, 'shown items beside results of version 1');
      }
      if (found.any((entry) => inPieces.contains(entry.item))) {
        return CouldNotRead(json, 'a shown item stored in two pieces');
      }
      for (final (:item, :row, :top, :shownOn) in found) {
        inPieces.add(item);
        if (row != null) rows[item] = row;
        if (top != null) highest[item] = top;
        for (final (page, digest) in shownOn) {
          (contentOf[page] ??= {})[_partOfItem(item)] = digest;
        }
      }
      return const Read(null);
    });
    switch (reading) {
      case CloudRowRead():
        break;
      case CloudRowUnreadable(:final problem):
        return ShownUnreadable(piece, problem);
    }
  }
  if (!alone && (form == shownResultsVersion || items.isNotEmpty)) {
    for (final piece in items.keys) {
      if (!named.contains(piece.piece)) {
        return ShownUnreadable(
          piece,
          'an item piece the page list does not name',
        );
      }
    }
    for (final name in named) {
      if (!items.containsKey(ItemsPiece(name))) {
        return ShownUnreadable(
          ItemsPiece(name),
          'an item piece the page list names is missing',
        );
      }
    }
  }
  for (final page in contentOf.keys) {
    if (!contentShown.contains(page)) {
      return ShownUnreadable(
        PagePiece(page),
        'shown content of a page not shown',
      );
    }
  }
  for (final page in contentShown) {
    content[page] = contentOf[page] ?? const {};
  }
  return ShownRead(
    Shown(
      strategy: strategy,
      pages: pages,
      settings: settings,
      content: content,
      rows: rows,
      highest: highest,
      list: list,
      pageReads: pageReads,
      trashListed: trash,
      confirmedStrategy: confirmedStrategy,
    ),
  );
}

({Version? floor})? _confirmedFrom(Object? raw) => switch (raw) {
  null => (floor: null),
  [final int revision, final int life] when revision >= 0 && life >= 0 => (
    floor: Version(revision, life: life),
  ),
  _ => null,
};

TrashListed _trashFrom(Object? raw, Object? unreadable) {
  if (unreadable case final String problem) return TrashUnreadable(problem);
  if (unreadable != null) {
    return const TrashUnreadable('the stored trash marker is not text');
  }
  if (raw == null) return const TrashNotKnown();
  if (raw is! List<Object?>) {
    return const TrashUnreadable('the stored trash is not a list');
  }
  final found = <ConfirmedTrashedPage>[];
  for (final each in raw) {
    switch (PageRow.decode(each)) {
      case Read(value: final ConfirmedTrashedPage page):
        found.add(page);
      case Read():
        return const TrashUnreadable('a stored trash entry is not trashed');
      case CouldNotRead(:final problem):
        return TrashUnreadable('a stored trash entry: $problem');
    }
  }
  return TrashKnown(found);
}

List<String>? _namesFrom(Object? raw) {
  if (raw is! List<Object?>) return null;
  final names = <String>[];
  for (final each in raw) {
    if (each is! String ||
        (names.isNotEmpty && each.compareTo(names.last) <= 0)) {
      return null;
    }
    names.add(each);
  }
  return names;
}

typedef _ItemEntry = ({
  Target item,
  ShownRow? row,
  Version? top,
  List<(String, String)> shownOn,
});

List<_ItemEntry>? _itemsFrom(Object? json) {
  if (json case {
    'version': shownResultsVersion,
    'items': final List<Object?> raw,
  } when json.length == 2 && raw.isNotEmpty) {
    final found = <_ItemEntry>[];
    String? last;
    for (final each in raw) {
      final entry = _itemEntryFrom(each);
      if (entry == null) return null;
      final key = _targetKey(entry.item);
      if (last != null && key.compareTo(last) <= 0) return null;
      last = key;
      found.add(entry);
    }
    return found;
  }
  return null;
}

bool _wholeOrNull(Object? value) =>
    value == null || (value is num && isSafeWhole(value));

_ItemEntry? _itemEntryFrom(Object? raw) {
  if (raw case [
    final Object? key,
    final Object? row,
    final Object? top,
    final List<Object?> shownOn,
  ]) {
    final item = _target(key);
    if (item == null || !_isItem(item)) return null;
    final ShownRow? shownRow;
    switch (row) {
      case null:
        shownRow = null;
      case [
            final String page,
            final Object? revision,
            final String digest,
            final Object? life,
          ]
          when _wholeOrNull(revision) && _wholeOrNull(life):
        shownRow = ShownRow(
          page: page,
          revision: (revision as num?)?.toInt(),
          digest: digest,
          life: (life as num?)?.toInt(),
        );
      default:
        return null;
    }
    final Version? version;
    switch (top) {
      case null:
        version = null;
      case [final num revision, final Object? life]
          when isSafeWhole(revision) && _wholeOrNull(life):
        version = Version(revision.toInt(), life: (life as num?)?.toInt());
      default:
        return null;
    }
    final pages = <(String, String)>[];
    for (final each in shownOn) {
      if (each case [
        final String page,
        final String digest,
      ] when pages.isEmpty || page.compareTo(pages.last.$1) > 0) {
        pages.add((page, digest));
      } else {
        return null;
      }
    }
    if (shownRow == null && version == null && pages.isEmpty) return null;
    return (item: item, row: shownRow, top: version, shownOn: pages);
  }
  return null;
}

Map<String, ShownRow>? _shownRows(Object? raw) {
  if (raw is! List<Object?>) return null;
  final found = <String, ShownRow>{};
  for (final each in raw) {
    final row = _shownRowFrom(each);
    if (row == null || found.containsKey(row.$1)) return null;
    found[row.$1] = row.$2;
  }
  return found;
}

Map<Target, Version>? _highest(Object? raw) {
  if (raw is! List<Object?>) return null;
  final found = <Target, Version>{};
  for (final each in raw) {
    if (each case [
      final Object? key,
      final num revision,
    ] when isSafeWhole(revision)) {
      final target = _target(key);
      if (target == null || found.containsKey(target)) return null;
      found[target] = Version(revision.toInt());
    } else {
      return null;
    }
  }
  return found;
}
