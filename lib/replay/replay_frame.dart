import 'dart:math' as math;
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:icarus/const/ability_vision.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/abilities.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/const/wall_path.dart';
import 'package:icarus/replay/replay_ability_catalog.dart';
import 'package:icarus/replay/replay_cone_cuts.dart';
import 'package:icarus/replay/replay_agents.dart';
import 'package:icarus/replay/replay_document.dart';
import 'package:icarus/replay/replay_doors.dart';
import 'package:icarus/replay/replay_map_projection.dart';
import 'package:icarus/replay/replay_weapons.dart';
import 'package:icarus/view_cone/svg_height_map_transform.dart';
import 'package:icarus/view_cone/svg_height_visibility.dart';
import 'package:icarus/view_cone/vision_occluders.dart';
import 'package:uuid/uuid.dart';

/// One moment of a replay as Icarus draws it: the same placed widgets a page
/// holds. The viewer paints these, and capturing the moment saves them.
class ReplayFrame {
  const ReplayFrame({
    required this.timeMs,
    required this.round,
    required this.isAttack,
    required this.agents,
    required this.abilities,
    required this.utilities,
    this.occluders = const [],
    this.cones = const {},
    this.dimmed = const {},
    this.effects = const [],
    this.doors = const {},
    this.inPieces = const {},
  });

  final int timeMs;
  final ReplayRound? round;

  /// Whether the perspective team attacks this round: the side the map is
  /// drawn from, as in the editor.
  final bool isAttack;
  final List<PlacedAgentNode> agents;
  final List<PlacedAbility> abilities;
  final List<PlacedUtility> utilities;

  /// Smokes and smoke walls up at this moment, which cut the view cones.
  final List<VisionOccluder> occluders;

  /// Each living agent's latest cone cut, by agent id, when cones are cut
  /// on a worker (see [ReplayConeCuts]). Empty when each cone cuts its own.
  final Map<String, ReplayConeSource> cones;

  /// Abilities drawn faintly, by id: ranges and areas players stand in, so
  /// the agents and cones under them stay readable. Smokes stay solid.
  final Set<String> dimmed;

  /// What the viewer animates around the placed widgets: utility arriving,
  /// leaving, and in flight. Never part of a capture.
  final List<ReplayEffect> effects;

  /// The map's doors changed at this moment, by id, with how far (see
  /// [ReplayDoors.at]).
  final Map<String, double> doors;

  /// Walls that went through a teleporter, by id. A placed wall can only
  /// draw its full length in one line, so the viewer draws each of these as
  /// its pieces instead ([ReplaySweep.withIcon]); a capture saves the placed
  /// wall.
  final Set<String> inPieces;

  /// What a capture saves for [doors]: a door at rest has no row.
  List<PlacedUtility> get doorRows => [
        for (final door in mapDoors)
          if (doors.containsKey(door.id)) door.row(id: const Uuid().v4()),
      ];

  List<PlacedWidget> get widgets => [...utilities, ...abilities, ...agents];
}

/// A player's view cone as drawn: where it is aimed now, its latest cut
/// (see [ReplayConeCuts]), which may lag the aim by a frame or two and is
/// carried along to it, and how much of its reach a flash leaves, 1 when
/// unflashed. No cut yet draws no cone.
typedef ReplayConeSource = ({
  ReplayConeAim aim,
  ReplayConeCut? cut,
  double sight,
});

/// Something the viewer animates for a moment. Positions are canonical
/// world units, like placed widgets'.
sealed class ReplayEffect {
  const ReplayEffect({required this.isAlly});

  final bool isAlly;
}

/// A utility activating: a ring spreading from it as it arrives.
class ReplayActivation extends ReplayEffect {
  const ReplayActivation({
    required this.centre,
    required this.radius,
    required this.progress,
    required super.isAlly,
  });

  final Offset centre;

  /// How far the ring spreads, world units.
  final double radius;

  /// 0 as it activates, 1 when the ring has faded.
  final double progress;
}

/// A utility ending (destroyed, expired, or popped): its ability fading out
/// where it last stood, with a ring bursting from it.
class ReplayExit extends ReplayEffect {
  const ReplayExit({
    required this.ability,
    required this.centre,
    required this.radius,
    required this.progress,
    required this.dimmed,
    required super.isAlly,
  });

  final PlacedAbility ability;
  final Offset centre;
  final double radius;

  /// 0 as it ends, 1 when it is gone.
  final double progress;

  /// Whether the ability was drawn faintly while it was up.
  final bool dimmed;
}

/// A flashed player: their icon washed white by how blind they are, marked
/// with a crossed-out eye, and outlined by how much of the flash has passed.
class ReplayFlashed extends ReplayEffect {
  const ReplayFlashed({
    required this.agentId,
    required this.centre,
    required this.blindness,
    required this.progress,
    required super.isAlly,
  });

  /// The flashed agent's placed id, so the wash is drawn with that agent.
  final String agentId;

  /// The icon's centre, where the player stands.
  final Offset centre;

  /// 1 fully blind, falling to 0 as sight comes back.
  final double blindness;

  /// How much of the flash has passed: 0 as it lands, 1 as it wears off.
  final double progress;
}

/// A thrown utility in flight: its ability's icon where it is now, and the
/// path it took over the last moment.
class ReplayFlight extends ReplayEffect {
  const ReplayFlight({
    required this.iconPath,
    required this.trail,
    required super.isAlly,
  });

  final String iconPath;

  /// Oldest first; the last point is where it is now.
  final List<Offset> trail;
}

/// A directed area drawn only part of its length, since a placed ability
/// can only draw all of it.
///
/// A projectile sweeping one out from where it was cast (Paranoia, Undercut)
/// reaches as far as it has flown. The frame's placed ability is the one a
/// capture saves: it stands where the utility was cast with its area hidden.
///
/// A wall through a teleporter (see [ReplayFrame.inPieces]) is one of these
/// up to the teleporter, with its icon, and one from each far end on.
class ReplaySweep extends ReplayEffect {
  const ReplaySweep({
    required this.area,
    required this.from,
    required this.to,
    required this.halfWidth,
    required this.opacity,
    required super.isAlly,
    this.withIcon = false,
  });

  /// Whether the icon at [from] is drawn with the area, rather than by the
  /// placed ability.
  final bool withIcon;

  /// The placed ability with its area shown, drawn only up to [to].
  final PlacedAbility area;

  /// Where it was cast, which the area runs from.
  final Offset from;

  /// How far the area reaches: the projectile's head, never past the
  /// ability's full length; or the end of a wall's piece.
  final Offset to;

  /// Half the area's width across the way it runs, world units.
  final double halfWidth;

  /// 1 while the utility is up, falling to 0 as it fades out.
  final double opacity;
}

/// One stretch of a guided wall (High Tide): where the game raised it, as far
/// as its head has run. A capture saves the wall on the ability, as its
/// wallPath.
class ReplayGuidedWall extends ReplayEffect {
  const ReplayGuidedWall({
    required this.points,
    required this.opacity,
    required super.isAlly,
  });

  /// Along the stretch, in the order the game raised it.
  final List<Offset> points;

  /// 1 while the wall is up, falling to 0 as it fades out.
  final double opacity;
}

class ReplayPlayerState {
  const ReplayPlayerState({
    required this.player,
    required this.alive,
    this.pose,
    this.health,
    this.armor,
  });

  final ReplayPlayer player;
  final bool alive;

  /// Where they are, or where they fell. Null when they have not appeared yet
  /// this round.
  final ReplayPose? pose;
  final double? health;
  final double? armor;
}

/// Builds frames from a decoded replay. Holds the per-replay lookups so a
/// frame per animation tick stays cheap.
class ReplayFrameBuilder {
  ReplayFrameBuilder(this.document, this.projection);

  final ReplayDocument document;
  final ReplayMapProjection projection;

  late final _doors = ReplayDoors(document, projection.map);

  /// The map's attack-side SVG height model, once loaded. Until then cones
  /// stand on the level they pick by themselves.
  SvgHeightVisibility? heightModel;

  /// Cone length the editor allows at most; walls cut it down.
  static const coneLength = ViewConeUtility.maxLength;

  late final Map<String, List<ReplayKill>> _deathsBySubject = () {
    final deaths = <String, List<ReplayKill>>{};
    for (final kill in document.kills) {
      (deaths[kill.victim] ??= []).add(kill);
    }
    return deaths;
  }();

  late final List<ReplayAbilityEntry?> _entries = [
    for (final utility in document.utility) replayAbilityFor(utility.classPath),
  ];

  /// How far from a guided wall's head running its holder may open.
  static const _wallHolderGraceMs = 1000;

  /// The actor holding up each guided wall, by the wall's index in the
  /// utility list.
  late final Map<int, ReplayUtility> _wallHolders = {
    for (var i = 0; i < document.utility.length; i++)
      if (_entries[i] case final entry?
          when entry.kind == ReplayUtilityKind.guidedWall)
        if (_holderOf(document.utility[i], entry) case final holder?)
          i: holder,
  };

  /// The holder [head]'s caster opened while it ran. A caster has one wall
  /// going at a time, so that is its own.
  ReplayUtility? _holderOf(ReplayUtility head, ReplayAbilityEntry entry) {
    final caster = ownerOf(head, entry);
    final headEndMs = head.endMs;
    return document.utility.firstWhereOrNull(
      (utility) =>
          replayWallHolder(utility.classPath) &&
          utility.spawnMs >= head.spawnMs - _wallHolderGraceMs &&
          (headEndMs == null ||
              utility.spawnMs <= headEndMs + _wallHolderGraceMs) &&
          ownerOf(utility, entry) == caster,
    );
  }

  /// Two anchors of a guided wall further apart than this, in game units,
  /// have bare ground between them, where the game raised no wall (inside
  /// geometry, under the floor). It lays one every 200 cm, and a stretch
  /// short of one anchor is bridged.
  static const _wallGap = 500.0;

  /// The stretches of the guided wall at [index] standing at [timeMs], in
  /// world units: the anchors its holder had laid by then, split where the
  /// game left bare ground. An anchor alone between two gaps is no stretch.
  List<List<Offset>> _wallRuns(int index, int timeMs) {
    final holder = _wallHolders[index];
    if (holder == null) return const [];
    final runs = <List<Offset>>[];
    ReplayVector? last;
    for (var i = 0; i < holder.points.length; i++) {
      // A point without its time stands from the start.
      final laidMs =
          i < holder.pointMs.length ? holder.pointMs[i] : holder.spawnMs;
      if (laidMs > timeMs) break;
      final at = holder.points[i];
      if (last == null ||
          Offset(at.x - last.x, at.y - last.y).distance > _wallGap) {
        runs.add([]);
      }
      runs.last.add(projection.toWorld(at.x, at.y));
      last = at;
    }
    return [
      for (final run in runs)
        if (run.length >= 2) run,
    ];
  }

  /// The wall [runs] as an ability saves one, for a capture: from the icon at
  /// [icon] back to where the wall starts, in as many points as a saved wall
  /// holds, each measured from the icon. A saved wall has no holes, so it
  /// runs on across the bare ground between stretches.
  static List<Offset> _savedWall(Offset icon, List<List<Offset>> runs) {
    final line = keepWallShape([
      icon,
      for (final run in runs.reversed) ...run.reversed,
    ], maxWallPathPoints + 1);
    return [for (final point in line.skip(1)) point - icon];
  }

  /// When the utility at [index] comes off the map: when its actor closes,
  /// or later for a guided wall its holder keeps up. Null means never.
  int? _endOf(int index) {
    final endMs = document.utility[index].endMs;
    final holder = _wallHolders[index];
    if (endMs == null || holder == null) return endMs;
    final heldUntil = holder.endMs;
    return heldUntil == null ? null : math.max(endMs, heldUntil);
  }

  /// The pieces of a wall that went through a teleporter, in world units:
  /// from where it starts as far as the teleporter, then from each far end
  /// on, the way it went in (a wall can't bend), for the length it has
  /// left. Each piece's area is [placed] moved to the piece's start. Empty
  /// for a wall in one stretch.
  List<({PlacedAbility area, Offset from, Offset to})> _teleportedPieces(
    ReplayUtility utility,
    ReplayAbilityEntry entry,
    PlacedAbility placed,
    double mapScale,
  ) {
    final shape = entry.ability.abilityData;
    if (shape is! SquareAbility) return const [];
    final stretches = replayWallStretches(utility.points);
    if (stretches.length < 2) return const [];
    Offset world(ReplayVector point) => projection.toWorld(point.x, point.y);
    final start = world(stretches.first.first);
    final along =
        Offset(math.sin(placed.rotation), -math.cos(placed.rotation));
    var left = CoordinateSystem.virtualLengthInWorld(shape.height * mapScale);
    final pieces = <({PlacedAbility area, Offset from, Offset to})>[];
    for (final stretch in stretches) {
      final from = world(stretch.first);
      final laid = world(stretch.last) - from;
      final reach = identical(stretch, stretches.last)
          ? left
          : (laid.dx * along.dx + laid.dy * along.dy).clamp(0.0, left);
      left -= reach;
      pieces.add((
        area: pieces.isEmpty
            ? placed
            : PlacedAbility(
                data: placed.data,
                position: placed.position + (from - start),
                id: placed.id,
                isAlly: placed.isAlly,
                rotation: placed.rotation,
              ),
        from: from,
        to: from + along * reach,
      ));
    }
    return pieces;
  }

  /// Whether [player] is alive at [timeMs]: whichever came last this round
  /// of the round starting (alive), a health reading (alive above 0, which
  /// sees revives) and a recorded death.
  bool isAlive(ReplayPlayer player, int timeMs, ReplayRound? round) {
    final roundStart = round?.startMs ?? 0;
    var alive = true;
    var decidedAt = roundStart;
    final vitals = document.vitals[player.subject]?.at(timeMs);
    if (vitals != null && vitals.timeMs >= roundStart) {
      alive = vitals.health > 0;
      decidedAt = vitals.timeMs;
    }
    final death = _lastDeathBefore(player.subject, timeMs);
    if (death != null && death.timeMs >= decidedAt) alive = false;
    return alive;
  }

  /// [player] at [timeMs]. Their pose may be taken at [poseTimeMs] instead,
  /// a moment earlier, when playback moves players a few at a time.
  ReplayPlayerState playerState(
    ReplayPlayer player,
    int timeMs, {
    int? poseTimeMs,
  }) {
    final round = document.roundAt(timeMs);
    final poseTime = poseTimeMs ?? timeMs;
    final roundStart = round?.startMs ?? 0;
    final alive = isAlive(player, timeMs, round);
    final track = document.movement[player.subject];
    ReplayPose? pose;
    if (track != null) {
      if (alive) {
        // A quiet stream means standing still, not vanishing.
        pose = track.poseAt(poseTime) ??
            track.heldPose(poseTime, notBeforeMs: roundStart);
      } else {
        final death = _lastDeathBefore(player.subject, timeMs);
        if (death != null && death.timeMs >= roundStart) {
          pose = track.heldPose(death.timeMs, notBeforeMs: roundStart);
        }
      }
    }
    final vitals = document.vitals[player.subject]?.at(timeMs);
    final vitalsCurrent = vitals != null && vitals.timeMs >= roundStart;
    return ReplayPlayerState(
      player: player,
      alive: alive,
      pose: pose,
      health: vitalsCurrent ? vitals.health : null,
      armor: vitalsCurrent ? vitals.armor : null,
    );
  }

  ReplayKill? _lastDeathBefore(String subject, int timeMs) {
    ReplayKill? last;
    for (final death in _deathsBySubject[subject] ?? const []) {
      if (death.timeMs > timeMs) break;
      last = death;
    }
    return last;
  }

  static int _spikeGoneMs(ReplayRound round) => [
        round.endMs,
        if (round.defuse case final defuse?) defuse.timeMs,
        if (round.detonateMs case final detonateMs?) detonateMs,
      ].reduce(math.min);

  static bool _onCanvas(Offset world) =>
      world.dx >= 0 &&
      world.dy >= 0 &&
      world.dx <= SvgHeightMapTransform.worldWidth &&
      world.dy <= SvgHeightMapTransform.worldHeight;

  /// The level the player stands on, when it is not the one the cone picks.
  double? _visionElevation(ReplayPose pose) {
    final model = heightModel;
    if (model == null) return null;
    final p = pose.position;
    return projection.visionElevationFor(model, p.x, p.y, p.z);
  }

  ReplayPlayer? ownerOf(ReplayUtility utility, ReplayAbilityEntry entry) =>
      replayCasterOf(document, utility, entry);

  /// How long a utility's arrival ring and its exit last.
  static const activationMs = 450;
  static const exitMs = 500;

  /// How much of a thrown utility's path trails behind it.
  static const trailMs = 350;

  /// The placed id of [subject]'s agent on every frame.
  static String agentIdOf(String subject) => 'replay-player-$subject';

  /// The moment at [timeMs]. With [cuts], each living player's cone is
  /// asked for where they are now and drawn from its latest cut; see
  /// [ReplayFrame.cones]. While [watching] a player, only theirs is: the
  /// rest are drawn without a cone, and none is cut for them.
  ReplayFrame frameAt(
    int timeMs, {
    required ReplayTeam perspective,
    ReplayConeCuts? cuts,
    String? watching,
  }) {
    final round = document.roundAt(timeMs);
    final isAttack = (round?.attackingTeam ?? ReplayTeam.red) == perspective;
    final agentAnchor = CoordinateSystem.virtualToWorld(storedAgentAnchor);
    final doors = _doors.at(timeMs, round);

    final agents = <PlacedAgentNode>[];
    final cones = <String, ReplayConeSource>{};
    final flashed = <ReplayFlashed>[];
    for (final player in document.players) {
      final type = replayAgentType(player.agentId);
      final team = player.team;
      // Without an agent or a team there is nothing honest to draw.
      if (type == null || team == null) continue;
      final state = playerState(player, timeMs);
      final pose = state.pose;
      if (pose == null) continue;
      final standing = projection.toWorld(pose.position.x, pose.position.y);
      // Iso's Kill Contract duels in an arena off the map; while there, the
      // player has no place on it (the roster still lists them).
      if (!_onCanvas(standing)) continue;
      final position = standing - agentAnchor;
      final isAlly = team == perspective;
      final id = agentIdOf(player.subject);
      final visionElevation = _visionElevation(pose);
      final rotation = projection.rotationForYaw(pose.yaw);
      // A flash shortens the cone; one shorter than the editor allows is
      // none, so a capture keeps exactly what is drawn.
      final flash =
          state.alive ? document.blinds[player.subject]?.flashAt(timeMs) : null;
      final blindness = flash?.blindness ?? 0.0;
      final sightLength = coneLength * (1 - blindness);
      final watched = watching == null || watching == player.subject;
      final sees = watched &&
          state.alive &&
          sightLength >= ViewConeUtility.minLength;
      if (flash != null) {
        flashed.add(ReplayFlashed(
          agentId: id,
          centre: standing,
          blindness: blindness,
          progress: flash.progress,
          isAlly: isAlly,
        ));
      }
      if (sees && cuts != null) {
        final aim = ReplayConeAim(
          origin: standing,
          rotation: rotation,
          isAttack: isAttack,
          elevationCm: visionElevation,
          doors: _doors.mask(doors),
        );
        cuts.want(player.subject, aim);
        final cut = cuts.latest(player.subject);
        cones[id] = (
          aim: aim,
          // A cut from the other side's map is no cut at all.
          cut: cut != null && cut.aim.isAttack == isAttack ? cut : null,
          sight: sightLength / coneLength,
        );
      }
      final weapon =
          replayWeaponType(round?.economyFor(player.subject)?.weapon);
      agents.add(
        sees
            ? PlacedViewConeAgent(
                id: id,
                type: type,
                position: position,
                presetType: UtilityType.viewCone180,
                rotation: rotation,
                length: sightLength,
                visionElevation: visionElevation,
                isAlly: isAlly,
                weapon: weapon,
              )
            : PlacedAgent(
                id: id,
                type: type,
                position: position,
                isAlly: isAlly,
                state: state.alive ? AgentState.none : AgentState.dead,
                weapon: weapon,
              ),
      );
    }

    final abilities = <PlacedAbility>[];
    final occluders = <VisionOccluder>[];
    final dimmed = <String>{};
    final inPieces = <String>{};
    final effects = <ReplayEffect>[...flashed];
    final mapScale = Maps.mapScale[projection.map] ?? 1.0;
    for (var i = 0; i < document.utility.length; i++) {
      final utility = document.utility[i];
      if (utility.spawnMs > timeMs) break;
      final endMs = _endOf(i);
      final active = endMs == null || timeMs < endMs;
      final leaving = !active && timeMs - endMs < exitMs;
      if (!active && !leaving) continue;
      final entry = _entries[i];
      if (entry == null) continue;
      final owner = ownerOf(utility, entry);
      // An unknown owner among duplicate agents would be a guess at the
      // team colour; leave it out instead.
      final ownerTeam = owner?.team;
      if (ownerTeam == null) continue;
      final isAlly = ownerTeam == perspective;

      if (entry.kind == ReplayUtilityKind.flight) {
        if (active) {
          effects.add(ReplayFlight(
            iconPath: entry.ability.iconPath,
            trail: [
              for (final point in utility.trail(timeMs - trailMs, timeMs))
                projection.toWorld(point.x, point.y),
            ],
            isAlly: isAlly,
          ));
        }
        continue;
      }

      // Where it last stood, for one that has just ended.
      final shownAt = active ? timeMs : endMs - 1;
      var ability = entry.place(
        utility: utility,
        projection: projection,
        timeMs: shownAt,
        id: 'replay-utility-${utility.id}',
        isAlly: isAlly,
      );
      // A sweep stands where it was cast, its icon alone placed: the area
      // swept so far is drawn under it (see ReplaySweep).
      final sweeps = entry.kind == ReplayUtilityKind.sweep;
      final at = sweeps ? utility.position : utility.positionAt(shownAt);
      var centre = projection.toWorld(at.x, at.y);
      final wallRuns = entry.kind == ReplayUtilityKind.guidedWall
          ? _wallRuns(i, shownAt)
          : const <List<Offset>>[];
      if (wallRuns.isNotEmpty) {
        // Once a guided wall's head has stopped, its icon marks where the
        // wall ends, which can be short of the head: past the last anchor
        // the head ran on inside geometry or under the floor.
        final headEndMs = utility.endMs;
        final shift = headEndMs != null && shownAt >= headEndMs
            ? wallRuns.last.last - centre
            : Offset.zero;
        centre += shift;
        ability = PlacedAbility(
          data: ability.data,
          position: ability.position + shift,
          id: ability.id,
          isAlly: ability.isAlly,
          rotation: ability.rotation,
          wallPath: _savedWall(centre, wallRuns),
        );
      }
      final pieces = entry.kind == ReplayUtilityKind.wall
          ? _teleportedPieces(utility, entry, ability, mapScale)
          : const <({PlacedAbility area, Offset from, Offset to})>[];
      if (pieces.isNotEmpty) inPieces.add(ability.id);
      for (final (i, piece) in pieces.indexed) {
        effects.add(ReplaySweep(
          area: piece.area,
          from: piece.from,
          to: piece.to,
          halfWidth: CoordinateSystem.virtualLengthInWorld(
              (entry.ability.abilityData as SquareAbility).width *
                  mapScale /
                  2),
          opacity: active ? 1 : 1 - (timeMs - endMs) / exitMs,
          withIcon: i == 0,
          isAlly: isAlly,
        ));
      }
      if (sweeps) {
        effects.add(ReplaySweep(
          area: ability,
          from: centre,
          to: entry.sweptTo(
            utility: utility,
            projection: projection,
            timeMs: shownAt,
            placed: ability,
          ),
          halfWidth: CoordinateSystem.virtualLengthInWorld(
              (entry.ability.abilityData as SquareAbility).width *
                  mapScale /
                  2),
          opacity: active ? 1 : 1 - (timeMs - endMs) / exitMs,
          isAlly: isAlly,
        ));
      }
      for (final run in wallRuns) {
        effects.add(ReplayGuidedWall(
          points: run,
          opacity: active ? 1 : 1 - (timeMs - endMs) / exitMs,
          isAlly: isAlly,
        ));
      }
      final placed = sweeps
          ? PlacedAbility(
              data: ability.data,
              position: ability.position,
              id: ability.id,
              isAlly: ability.isAlly,
              rotation: ability.rotation,
              visualState: const AbilityVisualState(showRangeFill: false),
            )
          : ability;
      final radius = _radiusOf(entry, mapScale);
      final blocks = blocksSight(entry.ability);
      final faint = (entry.kind == ReplayUtilityKind.area && !blocks) ||
          entry.kind == ReplayUtilityKind.rectangle;
      if (!active) {
        effects.add(ReplayExit(
          ability: placed,
          centre: centre,
          radius: radius,
          progress: (timeMs - endMs) / exitMs,
          dimmed: faint,
          isAlly: isAlly,
        ));
        continue;
      }
      abilities.add(placed);
      if (faint) dimmed.add(placed.id);
      if (blocks) {
        occluders.addAll(pieces.isEmpty
            ? _occludersOf(entry.kind, utility, centre, radius, wallRuns)
            : [
                for (final piece in pieces)
                  if (piece.to != piece.from)
                    LineOccluder([piece.from, piece.to]),
              ]);
      }
      final age = timeMs - utility.spawnMs;
      if (age < activationMs) {
        effects.add(ReplayActivation(
          centre: centre,
          radius: radius,
          progress: age / activationMs,
          isAlly: isAlly,
        ));
      }
    }

    final utilities = <PlacedUtility>[];
    final plant = round?.plant;
    final plantedAt = plant?.position;
    if (round != null &&
        plant != null &&
        plantedAt != null &&
        timeMs >= plant.timeMs &&
        timeMs < _spikeGoneMs(round)) {
      final spike = PlacedUtility(
        id: 'replay-spike-${round.index}',
        type: UtilityType.spike,
        position: Offset.zero,
      );
      spike.position = projection.toWorld(plantedAt.x, plantedAt.y) -
          CoordinateSystem.virtualToWorld(
            storedUtilityAnchor(
              utility: spike,
              mapScale: Maps.mapScale[projection.map]!,
            ),
          );
      utilities.add(spike);
    }

    return ReplayFrame(
      timeMs: timeMs,
      round: round,
      isAttack: isAttack,
      agents: agents,
      abilities: abilities,
      utilities: utilities,
      occluders: occluders,
      cones: cones,
      dimmed: dimmed,
      effects: effects,
      doors: doors,
      inPieces: inPieces,
    );
  }

  /// How far an ability reaches from its centre, world units: half of a
  /// circle or image as drawn (smoke art fills its square to the edge),
  /// otherwise about an icon's width.
  static double _radiusOf(ReplayAbilityEntry entry, double mapScale) {
    final virtual = switch (entry.ability.abilityData) {
      CircleAbility(:final size) || ImageAbility(:final size) =>
        size * mapScale / 2,
      _ => 18.0,
    };
    return CoordinateSystem.virtualLengthInWorld(virtual);
  }

  List<VisionOccluder> _occludersOf(
    ReplayUtilityKind kind,
    ReplayUtility utility,
    Offset centre,
    double radius,
    List<List<Offset>> wallRuns,
  ) =>
      switch (kind) {
        ReplayUtilityKind.area => [CircleOccluder(centre, radius)],
        ReplayUtilityKind.wall => [
            if (_linePoints(utility) case final points?) LineOccluder(points),
          ],
        ReplayUtilityKind.guidedWall => [
            for (final run in wallRuns) LineOccluder(run),
          ],
        _ => const [],
      };

  /// The line a wall raised point by point stands along, in world units.
  /// Null while it is too short to be a line.
  List<Offset>? _linePoints(ReplayUtility utility) {
    if (utility.points.length < 2) return null;
    return [
      for (final point in utility.points) projection.toWorld(point.x, point.y),
    ];
  }
}
