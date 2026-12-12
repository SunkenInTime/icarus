# Icarus

A desktop-first app for creating and sharing Valorant map strategies: map
drawing, agent and ability placement, lineups, and exports.

## Language

**Strategy**:
One Valorant map plan, the top-level document a user creates: pages, a map
and a theme. Don't name code abstractions "…Strategy" (GoF sense) unless they
operate on this object.
_Avoid_: plan, document, project

**Page**:
One frame of a strategy: what is on the map at a moment in the plan. Ordered
within a strategy. In video-export copy, a page shown in sequence is a "step".
_Avoid_: slide, scene, frame

**Step duration**:
How long each included page holds in an exported video. One value per export.
_Avoid_: page duration, hold time

**Page transition**:
The animated change between two pages: widgets move, morph, appear or
disappear; drawings and images fade in early.
_Avoid_: page switch animation

**Transition entry**:
One widget's role in a page transition: it moves, appears or disappears.
_Avoid_: transition item

**Agent path**:
The curved route an agent travels during a page transition.
_Avoid_: movement path, trajectory

**Video export**:
Rendering a chosen subset of a strategy's pages, in order, into a video, each
held for the step duration with page transitions between them.
_Avoid_: video sequencing, movie export

**Library tab**:
One of three destinations in the library's title strip. *My Library* is the
user's own strategies and folders from every store; *Shared* is what
teammates shared; *Community* is the public space. Whether a strategy is on
this device, in the cloud or both is a badge, not a place.
_Avoid_: This Computer, workspace (in user-facing copy)

**Lineup**:
A saved ability setup (position and aim reference) attached to a page,
grouped into lineup groups.

**Wall path**:
The points of a High Tide's wall, saved on the ability relative to its icon.
Moving the icon moves the wall. A High Tide without one is just the icon.

**Shape**:
A circle, rectangle or zone placed from the Shapes tool, in a chosen colour
and opacity. Circles and rectangles are filled over everything under them. A
**zone** is a rectangle that colours only the map's floor, saved with
`isZone`; a rectangle without it is plain.
_Avoid_: custom shape (in user-facing copy)

**Map door**:
A part of the map a player can change: Summit's three walls, Lotus's two
rotating doors and A Link wall, Ascent's two doors. A door at rest saves
nothing; a changed door is one rectangle on the page with `mapDoor` naming it.
_Avoid_: interactable

**Caption**:
A note kept on one placed item, hidden until hovered. Every placed item can
hold one; lineups have their own notes, drawings have none.
_Avoid_: comment, annotation, tooltip

**.ica file**:
Icarus's zip-based format for importing and exporting whole strategies.
Unrelated to video export.
_Avoid_: archive (ambiguous with library backups)

**Replay**:
A Valorant match recording (`.vrf`) downloaded from a player's career page,
played back on the map. Replays are files, not part of the library; decoding
one only fills a rebuildable cache.
_Avoid_: demo, VOD, recording

**Perspective**:
The team a replay is watched from. Its players are allies, the others
enemies, and its side each round decides which way up the map is drawn.
_Avoid_: point of view, team view

**Capture**:
Saving a replay's current moment as a page: players, their facing, and the
utility on the map at that instant.
_Avoid_: snapshot, export

**Op**:
One change to a strategy: adding, changing, deleting or reordering a page,
element or lineup group. Saved once this device's store holds it; in a cloud
strategy it lands when the server accepts it. Its op ID names that exact
change: retrying keeps the ID, changing the intended work makes a new op.
_Avoid_: request, event

**Outbox record**:
The durable form of one queued op and its delivery state, used to recover
unsent cloud work after a restart. Not a server payload.
_Avoid_: payload, cached request

**Element**:
One stored thing on a page: an agent, ability, drawing, text, image or
utility. A lineup group is not an element.
_Avoid_: entity, node, widget (for the stored thing)

**Row**:
One stored record of the library: a strategy, folder, page, page's settings,
element or lineup group. Every row has an id; every row except a folder has a
revision that rises with each change.
_Avoid_: document, record, entry

**Store**:
Where the library's rows live on this device. One store holds every
strategy, local or cloud.
_Avoid_: cache, database, offline copy

**Base**:
A cloud strategy's rows as the server last confirmed them.
_Avoid_: snapshot, server copy

**Result**:
What the server sends when the store reads a cloud strategy: the page list,
one page's content, or word that a page or the strategy is gone. Newer or
older by the point the server read it at, not by arrival.
_Avoid_: response, fetch, snapshot

**Pending op**:
In a cloud strategy, an op the store holds that the server hasn't accepted.
The user sees the base with pending ops applied. Local strategies have none.
_Avoid_: overlay, unsynced change
