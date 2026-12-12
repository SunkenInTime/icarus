# Decoded replay format

`native/replay` turns a Valorant `.vrf` into one decoded replay, cached on
disk as an `.icrp` per replay file and decoder version. The Rust types in
`native/replay/src/document.rs` and `native/replay/src/container.rs` are the schema; this file
holds the rules and the wire quirks they rest on.

## The boundary

- The buffer holds Valorant facts only: subjects, agent UUIDs, class paths,
  world centimetres. Nothing in it names an Icarus agent, ability, page or
  widget; `lib/replay/` maps facts onto Icarus.
- It is a cache, rebuilt from the `.vrf` whenever the format or decoder
  version changes. It is not part of the library and never goes into an
  `.ica` file.
- Anything the decoder could not establish is absent or `null`, never guessed.

## Container

Magic `ICRP`, a format version, the JSON document's byte length as a
little-endian `u32`, the UTF-8 JSON document, zero padding to 8 bytes,
then a binary blob of movement records. JSON offsets into the blob are
relative to the blob's first byte.

## Wire quirks

- **Players.** The replay names players by account `subject` alone. The
  PlayerState's `ProfileName` is the crosshair profile name, not a Riot ID.
  A custom game's observer is in `playerLoadouts` with `characterId` `""`;
  it decodes with a null `agentId` and `team` and no `characterGuids`.
- **`recordedAt`.** The header's `FDateTime` ticks carry no time zone.
- **Casts.** Slots 3, 4, 5 and 9 are valorant-api.com's `Grenade`,
  `Ability1`, `Ability2` and `Ultimate`. Astra also reports slot 0, her
  passive; those casts are dropped and her stars appear in `utility`.
- **Untyped vectors.** Fast Lane, Shear and Barrier Mesh positions are
  vectors vrfkit leaves untyped. The decoder reads them as three
  little-endian doubles, which puts each wall's first point on its actor.

## Movement records

Records come from every body a player had. Iso's Kill Contract duels its two
players in an arena off the map, around x ±50000, z -49900, for 6-7 s, so
their records sit there during the duel.

## Vitals

Rows start at the first round's start. Each round opens with every player at
100 health; a revive (Sage, Clove) is a reset to 100. Heals and regenerating
shields report about 125 times a second.

## Blinds

One row when a flash lands (seconds the longest flash lasts) and one holding
0 when the last wears off. Edge flashes can last 0.04 s.

## Doors

The door fields have no names and their numbers could shift in a patch, so
none is read. A move is inferred from when the door's actor is written: a
burst of several writes away from a round's start, then a lone last write.
Lotus's A Link wall break is its named `OnDie`. A round's start resets every
door and is not a row.

Ascent's doors (`WindowShield*`) are named moves: each `PlayDoorSounds` call
carries old and new `EAresDoorState` (Open 0, Opening 1, Closing 2, Closed 3);
state 0 is never sent. The call names its door only by net GUID. This was
checked on Sunset's door, the same blueprint, because no Ascent replay was on
hand.

## Utility

`yaw` is the spawn yaw; a spawn sends rotation only when it is non-zero, so a
missing one means 0. `path` comes from `ReplicatedMovement`, and for pawns
(Boom Bot, Owl Drone, Wingman, Cypher's camera and so on) from the movement
records the game sends for every pawn.

`points` is each family's own replicated geometry, in wire order:

| Utility | Source |
|---|---|
| Phoenix Blaze, Viper Toxic Screen | `MulticastAddSmokeScreenPoint.Translation` |
| Harbor High Tide | `MulticastAddAnchor.Translation`, 200 cm apart, gaps where the game left the wall bare. `z` reads 100 to 500 and is not a height |
| Neon Fast Lane | `MulticastAddTunnelPoint.Translation` |
| Vyse Shear | `MulticastInitializeWall.WallStartLocation`, `WallEndLocation` |
| Vyse Shear trap | `MulticastInitializeTrapAnchors.WallStartPoint`, `WallEndPoint` |
| Deadlock Barrier Mesh | each owned `CableDeployer_Precomputed`'s `MulticastInitialize.Destination` |
| Cypher Trapwire | the far anchor: the `TripWire_SecondWire` opened the same millisecond with the same `Owner` |

## Probe

The probe reads the header alone for a replay list. Its `decoderVersion` is
the crate version plus the vrfkit tag; an `.icrp` decoded under another
version is stale.

## Errors

A replay from an unregistered build is `unsupportedBuild`, never guessed.
`transformCheckFailed` means the build's registered transform does not fit
the file. `corrupt` also covers files past the caps in
`native/replay/src/limits.rs`.
