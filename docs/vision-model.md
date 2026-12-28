# Visibility model

How view cones decide what blocks sight. The offline pipeline that builds the
bundled models (`assets/maps/*_svg_height_*.json.gz`), its review data, its
audit harnesses and the full history of measured decisions live in the
`icarus-vision-pipeline` archive (copied from `f46a4a4` of
`fix/all-map-vision`, history intact). The repo keeps the models,
`tool/check_bundled_wall_heights.dart` and this file.

## Authority

- **The SVG art decides where a wall is**: position, endpoints, thickness,
  each wall's footprint by its own fill rule (a hole drawn inside a wall stays
  floor). Cones meet the observer-facing edge of that footprint with no gap or
  global thickness adjustment.
- **Riot's minimap vision lines decide how tall it is.**
  `AresWorldSettings.MinimapVisionOccluders` names a `DataTable<VisionGeometry>`
  per map; each row is one layer with an absolute threshold height in
  centimetres. Riot's lines sit centimetres to a metre off the drawn walls, so
  they set only heights, never positions.
- The floor fill limits where a cone is drawn. Its perimeter is not
  automatically a wall.
- Runtime visibility uses only the baked models, never 3D triangles. An
  explicit gameplay ruling by Dara outranks anything inferred from assets, and
  agreement between two implementations of one height rule proves nothing
  about the rule.

## Blocking from VALORANT's minimap lines

**Layer rule** (inferred; the assets do not state it). A viewer uses layer k
when its capsule centre, floor + 0.98 m, lies in `[th_k, th_k+1)`. The 98 cm
capsule half-height is in the assets, and a scan of obstacle tops peaks
sharply at 0.98-0.99 m. Icarus casts from floor + 1.75 m, so each layer is
stored as an eye band shifted up by 0.77 m. Bands are closed at both ends but
a layer is open at the top, so every band edge sits 1e-6 m below its
threshold and a viewer exactly on a threshold gets the layer above. Each
model stores the thresholds as `riotVisionLayers`, and
`test/svg_riot_vision_cases.dart` checks every band edge is one of them.

**Wall heights from lines.** Each 0.5-unit piece of the art's outline takes
the union of layers of every Riot line running alongside it (|cos| ≥ 0.7,
within 2 SVG units). A short gap with no parallel line (at most 4 units,
between edges that have one) takes the nearest lines' layers; a longer one
takes none, so a ring that only touches a wall isn't part of it. A stretch of
Riot line with no art beside it (glass, railings, undrawn crates) stays as a
thin wall on Riot's line, joined to the nearest art so no ray slips through.
The receiver is the floor minus the wall art, so a cone never paints over a
wall.

**Rejected approaches**: Riot's lines as they come (gaps beside the art);
snapping lines onto the art (closes real openings); measured 3D pieces with
Riot heights; a measured-height fallback where Riot has no line (4-8% more
false shadow); walling off everything that is neither floor nor wall (blocked
real sightlines across drops on Abyss and Icebox).

## Product rulings

These are Dara's calls and override the data.

- **Lotus defense platform wall** is added by hand (Riot has no line); the 3D
  map shows it solid from 3.0 to 5.1 m.
- **Haven C Garage window** is open from the garage floor (layer 0 cleared),
  as in the 3D map. Ruled 2026-09-19 and again 2026-10-04.
- **Bind B container**: the floor past its end is blocked, following Riot's
  lines (2026-10-04).
- **Breeze Mid slanted-roof opening** is blocked, following Riot's lines
  (2026-10-04).
- **10 m automatic-support cap** (2026-10-02): no surface 10 m or more above
  the ground everywhere beneath it is a default standing level. Split's crane
  arm stood a dropped agent 30 m up and Lotus's B Main boundary 14 m, and both
  cones saw across half the map. Replays put no player above 13.6 m on Split
  or 9.5 m on Lotus, and no automatic surface on any map sat between 8.2 and
  10.4 m, so the line falls in a clear gap. Such surfaces stay selectable by
  hand in a debug build. `test/svg_far_support_cases.dart` holds every model to it.
- **Stacked areas default to the top layer.** An agent placed on a lower
  layer by explicit elevation sees that layer's view. Explicit saved
  elevations, including ground, are never rewritten.
- **Sunset void windows are sealed.** A hole no player could see or shoot
  through is not a hole. A gap of at most 3 m between two bands of one wall
  piece that runs along unplayable space is filled, unless it has painted
  floor on both sides, holds the eye of someone standing on a touching
  surface, or was reviewed see-through. Sunset's Mid building, where a cone
  went in one window and out the other, is pinned by
  `test/svg_void_window_cases.dart`.
- A "nothing above the ceiling" reading on a covered passage is not evidence
  without Dara.

## Standing

Eye height is the chosen support surface plus standing height. By default an
agent stands on the highest local surface a player can stand on, abilities
included; a support needs `automaticStandingAllowed: true` to be chosen
automatically. Ramps and slopes are continuous ground and add no walls. An
agent dropped in ink is stepped out (`standablePointNear`), then falls back to
the nearest point of the model's `standable` region within 2.5 units.

## Cones

A cone is a fan of rays from the eye. It is exact when every place the visible
wall changes has a ray. Dart (web) and `native/height` (desktop) run the same
culling algorithm and must agree; `test/svg_cone_exact_test.dart` checks
outlines against exact rays and fails if hidden-corner culling is even 3% too
eager. Curved walls are simplified offline only when it at least halves their
points, and a simplified wall covers every edge it had, so it adds no leaks.

## Map doors

Summit's three walls, Lotus's two rotating doors and A Link wall, and Ascent's
two doors block the game's own minimap cones, so they block ours. Door walls
are not in the bundled models; `lib/const/map_doors.dart` holds each line and
`mapDoorWalls` builds it at load.

- A dropping wall blocks when changed; the A Link wall blocks until changed; a
  rotating door blocks in exactly one of its two poses. Ascent's doors are
  open at rest and block when shut, so no saved Ascent cone changes until
  someone shuts one.
- A door wall blocks every eye height, in the mask rather than through
  `unknownHeight`, which would turn off native acceleration for the map.
- Door walls never affect standing, and an eye inside a door ignores it.
  None of these maps has sightline floors; a door on one that did would need
  adding to floor occluders.
- Agents still walk through dropped walls in a page change: routes come from
  the baked navigation.

`test/map_door_cones_test.dart` checks every door against the bundled models.

## Sightline floors

Where a reviewed opening connects floors at different heights, a model may
name destination floors. Inside those footprints the cone is cast to a
standing target on the destination floor, with the existing walls projected
onto that plane (`withSightlineFloors` in
`lib/view_cone/svg_height_visibility.dart`). Destination floors add no walls.
