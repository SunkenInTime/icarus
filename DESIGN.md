# Design: Icarus

Icarus is a tactical workbench: dark, dense, map-first. The canvas and its tactical objects stay dominant; everything else is hardware around the bench. Values live in `lib/const/settings.dart` (`Settings.tacticalVioletTheme` is the ShadColorScheme). This file holds the rules for using them.

## Building UI

- Reach for `Shad*` widgets first, and read theme values through `ShadTheme.of(context)`.
- `ShadDialog` has no `Material` ancestor, so `TextField`, `InkWell`, `Slider` and `LinearProgressIndicator` throw inside one. Wrap the dialog's child in `Material(color: Colors.transparent, child: ...)`.
- Spacing steps: 8/10/12/16/24px. Radii: 8 controls, 12 panels, 16 cards, 22 dialogs.
- Type roles, system sans only: headline 20/500, title 16/600, body 14/400, label 12/600, micro 10/600. Hierarchy comes from these roles, never display fonts or hero-scale type.
- Every control earns its position. Never fill spare space with a feature.

## Motion

- Transitions run 150-250ms and show a state change (hover, selection, reveal, loading). No motion for its own sake, and nothing waits a fixed delay before it answers.
- Everything eases with `Settings.easeOut`, entering and leaving. A reverse curve (`switchOutCurve`, `reverseCurve`) takes `Settings.easeOut.flipped`, because Flutter runs it on a falling value. Linear is only for motion that tracks a stream, like a remote cursor. The page transition alone runs longer (420ms), because the viewer follows the play and video export samples the same curve.
- Buttons press: Shad buttons get it from `ShadButtonWrapper` in `lib/main.dart`; any other button wraps itself in `PressScale`. Canvas items, strategy tiles and cards don't press.

## Window chrome

- Each top-level desktop screen draws its own 40px strip (`lib/widgets/window_chrome.dart`), which is the drag handle. macOS leaves a 78px inset for its traffic lights; Windows and Linux get app-drawn caption buttons on the right; web has neither.
- The update icon exists only while an update waits, drawn by `AppWindowStrip` so no screen places it.
- Strip contents: the library strip holds the three tabs on the left and only What's new, search, sort, New and the account on the right. Signed out there is no account menu to hold Settings, so a gear stands with the icons, away from the window buttons. A folder's breadcrumb lives in the content area. The app version sits muted at the foot of the settings rail, click to copy.
- The editor's document actions sit in one card at the top-left of the canvas (`lib/widgets/editor_toolbar.dart`). For a cloud strategy the save button's glyph is the sync state, its words are in the tooltip, and a popover opens only when sync needs attention. No status chips or labels in the editor.

## Icons

Toolbar and tool glyphs are 18-22px, menu and inline glyphs 16px. Icons rest in muted foreground and rise to foreground on hover.

## Menus

- A right-click menu on the canvas runs in one order: add or open (a lineup, a caption, a link), edit this item, copy, delete, with a line between. `itemMenu` in `lib/widgets/draggable_widgets/item_menu.dart` holds the order, so a menu only says which group an item is in.
- Everything a user can place has Delete, last and red.
- A menu item gets an icon only if you would know what it does with the label covered. Otherwise its leading is `menuIconSpace`, so labels still line up. A state (a color, a tick, a checkbox) is always shown, as bright as the label.
- An item that opens a submenu ends in `submenuArrow`.
- Tools for us, like the sightline report, go in `itemMenu`'s `debug` group, which only a debug build shows.

## Things that stay consistent

**One Command Color.** Violet marks the current action, selection, focus and primary commands, nothing else. Violet on something not actionable or active is wrong.

**Tactical Semantics.** Ally green, enemy red, defender blue, favorite amber and the map ember hues carry game meaning. Never reuse them for UI emphasis.

**Tonal First.** Depth comes from surface steps (background, panel, raised) and 1px zinc borders. A shadow appears only where it explains stacking: drag previews, floating menus, card foreground details (`0 4px 12px rgba(0,0,0,0.54)` / `0 8px 24px rgba(0,0,0,0.28)`). A selected or primary state is a raised surface lit from above, built by `Settings.raised(color, radius)` and painted by `InsetShadowDecoration`, never a flat fill. Hover stays flat.
