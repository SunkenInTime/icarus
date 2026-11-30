import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart' as app;
import 'package:icarus/const/maps.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/strategy/strategy_part_marks.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:uuid/uuid.dart';

final class StoreStrategyParts {
  StoreStrategyParts(
    this._ref, {
    required this.strategyId,
    required this.stillOwned,
    required this.report,
    required this.tell,
  });

  final Ref _ref;
  final String strategyId;
  final bool Function() stillOwned;
  final void Function(String message) report;
  final void Function(StoreCommitFace face) tell;

  StoreOwnership get _ownership => _ref.read(storeOwnedProvider.notifier);

  PartMarks get _marks => _ownership.partMarks;

  Map<StrategyPart, PartValue>? get _shown {
    final mapData = Maps.mapNames[_ref.read(mapProvider).currentMap];
    if (mapData == null) return null;
    final theme = _ref.read(strategyThemeProvider);
    return {
      StrategyPart.map: MapPart(mapData),
      StrategyPart.theme: ThemePart(
        profileId: theme.profileId,
        palette: theme.overridePalette?.toJson(),
      ),
    };
  }

  static Map<StrategyPart, PartValue> _storedIn(ReadableStrategy row) => {
        StrategyPart.map: MapPart(row.mapData),
        StrategyPart.theme: ThemePart(
          profileId: row.themeProfileId,
          palette: row.themeOverridePalette?.toJson(),
        ),
      };

  Future<HeldReason?> handOver(StoreOwned owned) async {
    final held = await _handOver(owned);
    return _marks.anyMarked ? held : null;
  }

  Future<HeldReason?> _handOver(StoreOwned owned) async {
    for (var tries = 0;; tries++) {
      final read = await owned.store.readStrategy(strategyId);
      if (!stillOwned()) return HeldReason.strategyMissing;
      final ReadableStrategy row;
      final StrategyContent seen;
      switch (read) {
        case Found(value: final content)
            when content.strategy is ReadableStrategy &&
                content.strategy.publicId == strategyId &&
                content.strategyLife == _drawnLife:
          row = content.strategy as ReadableStrategy;
          seen = content;
        case Found() || NotFound() || InUnreadableStrategy():
          return HeldReason.strategyMissing;
        case NotRead():
          return HeldReason.libraryWriteFailed;
      }
      final shown = _shown;
      if (shown == null) return HeldReason.pageMissing;
      final stored = _storedIn(row);
      final sent = <StrategyPart, PartSent>{};
      for (final part in StrategyPart.values) {
        switch (_marks.stepOf(
          part,
          shown: shown[part]!,
          stored: stored[part]!,
        )) {
          case PartLeft():
            break;
          case PartShown():
            _mark((marks) =>
                marks.answered(part, builtAt: marks.generationOf(part)));
          case final PartSent step:
            sent[part] = step;
        }
      }
      if (sent.isEmpty) return null;
      final op = storeOpOf(app.StrategyPatchOp(
        opId: const Uuid().v4(),
        expectedStrategyRevision: row.revision,
        payload: _payloadOf(sent),
      ));
      if (op == null) {
        report('The map or theme of $strategyId did not read back as an op '
            'the store takes; nothing was saved.');
        tell(const NotSavedHereFace());
        return HeldReason.storeRefused;
      }
      final AnsweredBatch result;
      try {
        result = await owned.store.commitEachAs(
          owned.reader,
          strategyId,
          [op],
          seen: seen,
        );
      } catch (error) {
        if (!stillOwned()) return HeldReason.strategyMissing;
        report('Committing the map or theme of $strategyId threw: $error.');
        return _inDoubt(sent);
      }
      if (!stillOwned()) return HeldReason.strategyMissing;
      switch (result) {
        case Refused(
              reason: OpRefusal(
                refusal: Rejected(reason: RejectionReason.revisionMismatch),
              ),
            )
            when tries == 0:
          continue;
        case Saved(value: final answers):
          _answered(sent);
          final held = [
            for (final answer in answers)
              if (answer case ChangeHeldForUser(:final reason)) reason,
          ];
          if (held.isNotEmpty) {
            report('The store held the map or theme of $strategyId for the '
                'player: ${held.map((reason) => reason.wireName).join(', ')}.');
            tell(faceOfHeld(held.first));
            await _showStored(owned, sent.keys);
          }
          return null;
        case NothingToSave():
          _answered(sent);
          return null;
        case Refused(:final reason):
          _answered(sent);
          report('The store refused the map or theme of $strategyId: '
              '$reason.');
          tell(UndoneFace(UndoneWhat.mapOrTheme, undoneWhyOf(reason)));
          await _showStored(owned, sent.keys);
          return HeldReason.storeRefused;
        case NotSaved(:final failure):
          report('The store did not save the map or theme of $strategyId: '
              '$failure.');
          switch (failure) {
            case StoreStopped() || StoreClosed() || LeaseEnded():
              tell(const SaveInDoubtFace());
              return HeldReason.saveInDoubt;
            case _:
              tell(const NotSavedHereFace());
              return HeldReason.libraryWriteFailed;
          }
        case SaveInDoubt(:final failure):
          report('The store lost the answer to the map or theme of '
              '$strategyId: $failure.');
          return _inDoubt(sent);
      }
    }
  }

  int? get _drawnLife =>
      switch (_ref.read(remoteEditorSnapshotProvider).valueOrNull) {
        final snapshot? => _ref
            .read(remoteEditorSnapshotProvider.notifier)
            .storeReadOf(snapshot)
            ?.strategyLife,
        null => null,
      };

  static app.CloudPayload _payloadOf(Map<StrategyPart, PartSent> sent) => {
        for (final step in sent.values)
          ...switch (step.value) {
            MapPart(:final mapData) => {'mapData': mapData},
            ThemePart(:final profileId, :final palette) => {
                if (profileId != null)
                  'themeProfileId': profileId
                else
                  'clearThemeProfileId': true,
                if (palette != null)
                  'themeOverridePalette': palette
                else
                  'clearThemeOverridePalette': true,
              },
          },
      };

  void _mark(PartMarks Function(PartMarks marks) change) =>
      _ownership.markParts(change);

  void _answered(Map<StrategyPart, PartSent> sent) {
    for (final MapEntry(key: part, value: step) in sent.entries) {
      _mark((marks) => marks.answered(part, builtAt: step.builtAt));
    }
  }

  HeldReason _inDoubt(Map<StrategyPart, PartSent> sent) {
    _answered(sent);
    tell(const MapThemeInDoubtFace());
    _redraw();
    return HeldReason.saveInDoubt;
  }

  Future<void> _showStored(
    StoreOwned owned,
    Iterable<StrategyPart> parts,
  ) async {
    final read = await owned.store.readStrategy(strategyId);
    if (!stillOwned()) return;
    if (read
        case Found(
          value: StrategyContent(strategy: final ReadableStrategy row)
        )) {
      final undone = [
        for (final part in parts)
          if (!_marks.of(part).marked) part,
      ];
      _ref.read(strategyProvider.notifier).withoutMarkingUnsaved(() {
        for (final part in undone) {
          switch (part) {
            case StrategyPart.map:
              if (Maps.mapNames.entries
                      .where((entry) => entry.value == row.mapData)
                      .firstOrNull
                  case MapEntry(key: final map)) {
                _ref.read(mapProvider.notifier).updateMap(map);
              }
            case StrategyPart.theme:
              _ref.read(strategyThemeProvider.notifier).fromStrategy(
                    profileId: row.themeProfileId,
                    overridePalette: switch (row.themeOverridePalette) {
                      final palette? =>
                        MapThemePalette.fromJson(palette.toJson()),
                      null => null,
                    },
                  );
          }
        }
      });
    }
    _redraw();
  }

  void _redraw() =>
      _ref.read(strategyPageSessionProvider.notifier).redrawFromStore();
}
