# Icarus

A desktop-first app for creating and sharing Valorant map strategies:
interactive map drawing, agent/ability placement, lineups, and exports.

## Language

**Strategy**:
One Valorant map plan — the top-level document a user creates, containing
pages, a map choice, and a theme. This is the domain object; do not name code
abstractions "…Strategy" (GoF sense) unless they operate on this object.
_Avoid_: plan, document, project

**Page**:
One frame of a strategy: the agents, abilities, drawings, text, images, and
utilities shown at a moment in the plan. Ordered within a strategy. In
user-facing video-export copy, a page shown in sequence is called a "step".
_Avoid_: slide, scene, frame

**Step duration**:
How long each included page is held on screen in an exported video. One
global value per export.
_Avoid_: page duration, hold time

**Page transition**:
The animated change between two pages: widgets move, morph, appear, or
disappear; freehand drawings and images fade in early.
_Avoid_: page switch animation

**Transition entry**:
One widget's role in a page transition — it moves, appears, or disappears.
_Avoid_: transition item

**Agent path**:
The curved route an agent travels along during a page transition.
_Avoid_: movement path, trajectory

**Video export**:
Rendering a chosen subset of a strategy's pages, in order, into an .mp4 —
each page held for the step duration with full-fidelity page transitions
between them.
_Avoid_: video sequencing, movie export

**Library tab**:
One of the three destinations in the library's title strip. *My Library* is
the user's own strategies and folders from every store, shown together;
*Shared* is what teammates shared with them; *Community* is the public space.
Whether a strategy is on this device, in the cloud, or both is a badge on the
strategy, not a place the user goes.
_Avoid_: This Computer, workspace (in user-facing copy)

**Lineup**:
A saved ability setup (position/aim reference) attached to a page, grouped
into lineup groups.

**Wall path**:
The points of a High Tide's wall, saved on the ability and measured from its icon. Moving the icon moves the wall. A High Tide without one is just the icon.

**Shape**:
A circle, rectangle, or zone a user places from the Shapes tool, in a colour
and opacity they pick. A circle and a rectangle are filled and edged over
everything under them. A **zone** is a rectangle that colours only the map's
floor inside it, saved with `isZone`; a rectangle saved without it is a plain
rectangle.
_Avoid_: custom shape (in user-facing copy)

**Map door**:
A part of the map a player can change: Summit's three walls, Lotus's two rotating doors and its A Link wall, and Ascent's two doors. A door at rest has nothing saved. A changed door is one rectangle on the page, with `mapDoor` naming the door.
_Avoid_: interactable

**Caption**:
A note a user keeps on one placed item, hidden until someone hovers it. Every
placed item can hold one; lineups have their own notes, and drawings have none.
_Avoid_: comment, annotation, tooltip

**.ica file**:
Icarus's zip-based strategy interchange format for import/export of whole
strategies. Unrelated to video export.
_Avoid_: archive (ambiguous with library backups)

**Replay**:
A Valorant match recording (a `.vrf` file) that Valorant downloads from a
player's career page. Icarus plays it back on the map. Replays are files, not
part of the library; decoding one only fills a rebuildable cache.
_Avoid_: demo, VOD, recording

**Perspective**:
The team a replay is watched from. Its players are allies, the other team's
are enemies, and its side each round decides which way up the map is drawn.
_Avoid_: point of view, team view

**Capture**:
Saving the replay's current moment as a page of a strategy: players, their
facing, and the utility on the map at that instant.
_Avoid_: snapshot, export

**Op**:
One change to a strategy: adding, changing, deleting or reordering a page, an
element or a lineup group. An op is saved once the store on this device holds
it. In a cloud strategy it lands when the server accepts it. Its op ID names
that exact change. Changing the intended work creates a new op with a new ID;
retrying the same work keeps the existing ID.
_Avoid_: request, event

**Outbox record**:
The durable saved form of one queued op and its delivery state, used to recover
unsent cloud work after an app restart. It is not a server payload.
_Avoid_: payload, cached request

**Element**:
One thing on a page as it is stored: an agent, ability, drawing, text, image
or utility. Placed items and drawings are elements; a lineup group is not.
_Avoid_: entity, node, widget (for the stored thing)

**Row**:
One stored record of the library: a strategy, a folder, a page, a page's
settings, an element or a lineup group. Every row has an id. Every row except
a folder has a revision that goes up with each change.
_Avoid_: document, record, entry

**Store**:
Where the library's rows live on this device. One store holds every strategy,
local or cloud.
_Avoid_: cache, database, offline copy

**Base**:
A cloud strategy's rows as the server last confirmed them.
_Avoid_: snapshot, server copy

**Result**:
What the server sends back when the store reads a cloud strategy: the page
list, one page's content, or word that a page or the strategy is gone. A
result is newer or older by the point the server read it at, not by when it
arrived.
_Avoid_: response, fetch, snapshot

**Pending op**:
In a cloud strategy, an op the store holds that the server has not accepted
yet. What the user sees is the base with the pending ops applied. A local
strategy has no pending ops.
_Avoid_: overlay, unsynced change
