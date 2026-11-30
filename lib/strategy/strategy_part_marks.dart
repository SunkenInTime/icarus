import 'package:icarus/collab/canonical_json.dart';

enum StrategyPart { map, theme }

sealed class PartValue {
  const PartValue();

  bool sameAs(PartValue other);
}

final class MapPart extends PartValue {
  const MapPart(this.mapData);

  final String mapData;

  @override
  bool sameAs(PartValue other) => switch (other) {
        MapPart(:final mapData) => mapData == this.mapData,
        ThemePart() => false,
      };
}

final class ThemePart extends PartValue {
  const ThemePart({required this.profileId, required this.palette});

  final String? profileId;
  final Map<String, Object?>? palette;

  @override
  bool sameAs(PartValue other) => switch (other) {
        MapPart() => false,
        ThemePart(:final profileId, :final palette) =>
          profileId == this.profileId &&
              cloudJsonEquivalent(palette, this.palette),
      };
}

sealed class PartMark {
  const PartMark();

  bool get marked => switch (this) {
        Unmarked() => false,
        Picked() || SentInDoubt() => true,
      };
}

final class Unmarked extends PartMark {
  const Unmarked();
}

final class Picked extends PartMark {
  const Picked(this.generation);

  final int generation;
}

final class SentInDoubt extends PartMark {
  const SentInDoubt(this.sent, this.before, this.generation);

  final PartValue sent;
  final PartValue before;
  final int generation;
}

sealed class PartStep {
  const PartStep();
}

final class PartLeft extends PartStep {
  const PartLeft();
}

final class PartShown extends PartStep {
  const PartShown();
}

final class PartSent extends PartStep {
  const PartSent(this.value, this.before, this.builtAt);

  final PartValue value;
  final PartValue before;
  final int builtAt;
}

final class PartChangedSince extends PartStep {
  const PartChangedSince(this.builtAt);

  final int builtAt;
}

final class PartMarks {
  const PartMarks() : this._(const {}, const {});

  const PartMarks._(this._marks, this._generations);

  final Map<StrategyPart, PartMark> _marks;
  final Map<StrategyPart, int> _generations;

  PartMark of(StrategyPart part) => _marks[part] ?? const Unmarked();

  int generationOf(StrategyPart part) => _generations[part] ?? 0;

  bool get anyMarked => StrategyPart.values.any((part) => of(part).marked);

  PartMarks picked(StrategyPart part) {
    final generation = generationOf(part) + 1;
    return _with(
      part,
      switch (of(part)) {
        final SentInDoubt doubt => doubt,
        Unmarked() || Picked() => Picked(generation),
      },
      generation: generation,
    );
  }

  PartStep stepOf(
    StrategyPart part, {
    required PartValue shown,
    required PartValue stored,
  }) {
    final generation = generationOf(part);
    final mark = of(part);
    if (mark.marked && shown.sameAs(stored)) return const PartShown();
    return switch (mark) {
      Unmarked() => const PartLeft(),
      Picked() => PartSent(shown, stored, generation),
      SentInDoubt(:final sent, :final before)
          when stored.sameAs(sent) || stored.sameAs(before) =>
        PartSent(shown, stored, generation),
      SentInDoubt() => PartChangedSince(generation),
    };
  }

  PartMarks answered(StrategyPart part, {required int builtAt}) => _with(
        part,
        generationOf(part) == builtAt
            ? const Unmarked()
            : Picked(generationOf(part)),
      );

  PartMarks inDoubt(StrategyPart part, PartSent sent) => _with(
        part,
        SentInDoubt(sent.value, sent.before, sent.builtAt),
      );

  PartMarks _with(StrategyPart part, PartMark mark, {int? generation}) =>
      PartMarks._(
        {..._marks, part: mark},
        {..._generations, part: generation ?? generationOf(part)},
      );
}
