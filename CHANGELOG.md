# ARC Changelog

## 0.2.1

### Changed
- **No more flickering in the world**: when the camera tracker has no fresh picture for a frame, the last drawing stays instead of vanishing for that frame (the way Drawcraft does it).
- **Hidden behind hills**: cylinders, labels and racing line chevrons that a hill hides are no longer drawn through it (using ARC's ground heights; trees and buildings are not in them yet). A cylinder partly behind a hill shows only its visible top.
- **Clean race display**: one rounded card with a smoothly turning arrow to the next gate, gate name and distance, a big time, the split in a green or red pill and a progress bar over all checkpoints. Values glide instead of jumping. The road view is gone – the map is Trail View's job.
- **Smoother lines everywhere** (world, minimap, Trail View, world map route, editor): soft-edged lines that no longer snap to the pixel grid, so they stop looking jagged and stepping when they move. Trail View and the rotating minimap turn with a smoothed facing.
- **Minimap**: stage starts are ARC pins now; further away they wait at the minimap's edge in the right direction.
- **World map pins** use the game's own map pin system, so they sit and scale right when you zoom.

## 0.2.0

### Added
- **Stages on the world map**: every stage has a pin with the ARC logo at its start. Hover for name, type and best time; click for the stage card with **Start** and **Waypoint**. The selected stage's route is drawn on the map.
- **Cup panel** at the right edge of the world map: the stages on the map you look at, with their best times and how many have a time. The tab folds it away – and the pins with it.
- **Minimap**: when you are not racing, the starts of nearby stages show as small yellow diamonds.
- **Waypoint** button on the stage card: puts the map waypoint on the start of the stage.
- ARC menu: new **Stages on the map** button.

### Changed
- **New race display**, like the sketch: a yellow band with an arrow to the next gate, its name (START, CP 2, FINISH) and the distance; below it the road ahead turning with you (you are the red arrow, the ghost the white one, gates coloured by state); at the bottom your time, the whole course in small with you and the ghost, and your split or best time. The **-** button folds the road away for a compact display; the band turns green at the finish.

## 0.1.7

### Added
- **Real ground heights** for Northshire, Goldshire and the land around them (ARC's own data, made from the game's terrain): everything ARC draws in the world now stands on the real ground instead of a flat plane at your feet. Elsewhere it is still the flat plane for now.

### Changed
- **Gates are tall cylinders** (6 yards) at both ends: next yellow, coming orange, passed green. They are a test shape to check that the positions are right; the look comes later.
- **Stage Editor**: the gate you place shows the same two cylinders beside you; the mouse wheel moves them apart or together, the width floats above.

## 0.1.6

### Added
- **Stage Editor in the world**: while you place a checkpoint, its two ends are drawn on the ground right beside your character, with a dashed line between them and the width above – turn the mouse wheel and watch the gate grow or shrink. Gates you already set (S = start, then numbers) and the racing line you walked are drawn on the ground too.

## 0.1.5

### Changed
- **Gates in the world are now markers on the ground**: a small ring with a short stub at each end of every gate nearby – the next gate yellow, coming gates orange, passed gates green. No more posts and banners that wobbled with the camera. The next gate's name and the running time float just above it.
- Minimap uses the same colours (next yellow, coming orange, passed green).
- **Trail View** is calmer: smooth, thin edges (one point every ~4 yards instead of every 2), more see-through, centred on your character, no extra arrow.
- The split shown after a gate is smaller.

## 0.1.4

### Added
- Credits where they are due: a big **thank you to Drawcraft** in the ARC menu, the `/rally` help, the README, the CurseForge description and next to the included files. ARC's drawing on the ground runs on Drawcraft's camera tracker.

## 0.1.3

### Changed
- **World drawing that stays on the ground**: ARC now uses Drawcraft's camera tracker (MIT, included unchanged in `lib/Drawcraft`, thanks to the Drawcraft authors). It follows the camera frame by frame – turning, zooming, mouse dragging, camera pushed in by trees or walls – so the drawing no longer slides or twists.
- Back in the world: the next two gates with posts, banner and checkered line, the floating time, the split in green/red at the gate you just passed, the racing line ahead as chevrons (red when enemies are near) and the ghost.
- While racing, ARC holds the map waypoint and hides its marker; your own waypoint comes back after the race.
- The ground is the plane under your feet for now, so on slopes the drawing can sit a little above or below the ground.

### Removed
- `/rally fov`: the tracker reads the game's field of view itself.

## 0.1.2

### Changed
- **World drawing stays in place**: the next gate is now drawn right on the game's waypoint marker, which the game keeps at the gate's real spot however you turn the camera, zoom or walk. Posts, banner, checkered line, label and the floating time (or the split in green/red right after a gate) are sized by the distance.
- The racing line chevrons and the ghost are no longer drawn in the world: they slid around when the camera moved. Both stay in Trail View and on the minimap.

## 0.1.1

### Added
- **Stage card**: walk up to the start of a stage and a card opens with the stage, its gates, laps and length, your best time and a **Start** button. *Later* hides it until you walk away and come back.
- **ARC menu** on the addon button next to the minimap (or `/rally menu`): race a stage, open the Stage Editor, and switch Trail View, the world drawing, the minimap line and the stage card on or off. No slash commands needed.
- **Race again** button on the race display after the finish.

## 0.1.0

First playable test build: make a stage, race it, beat your ghost.

### Added
- **Racing** (`/rally race`): pick a stage from the list, go to the start gate and run through it – the clock starts. Gates only count when you run through them the right way, between the posts. Circuits run 2 laps and finish back at gate 1.
- **Race display** at the top: time, lap, next gate with distance and an arrow, split times in green (faster) or red (slower) against your best. Drag it where you like; the X stops the race (or `/rally stop`).
- **Best times and ghost**: your best run per stage is kept with its split times and a ghost. The ghost runs with you on the minimap, in Trail View and in the world.
- **Drawn in the world**: the next two gates with posts, banner and checkered line, the stage name over the start, your running time floating over the next gate, the split for a moment at the gate you just passed, and the racing line ahead as chevrons – red when enemies are near. ARC uses the game's waypoint marker to find the camera and puts your own waypoint back after the race. The ground is taken as flat for now, so on slopes the drawing can sit a little off; `/rally fov` can help if it sits off everywhere. `/rally world` switches it off.
- **Minimap**: racing line, gates (the next one green) and the ghost on your minimap while you race or edit. Follows zoom and "rotate minimap". `/rally minimap` switches it off.
- **Trail View** (`/rally trail`): a see-through track in the middle of the screen that turns with you. Off at first.
- Stage list with best times; Shift-click *Delete* removes a stage.

### Changed
- **Stage Editor**, much clearer: a *Stage name* field, a line that says what to do next, *Set start gate* / *New checkpoint* / *Undo last gate* buttons, numbered gates (S = start), and a save section that says the last gate is the finish, with a tooltip for each stage type.
- While placing a gate a banner shows *Not set yet!*, its width as a bar and what to press; a sound and a chat line confirm each gate.
- The editor preview shows the zone map behind the route and an arrow for you; mouse wheel over it zooms.
- Fixed: the preview had north and west swapped (walking north looked like walking sideways). Stages saved with the first test build are fixed automatically.

## 0.0.2

### Added
- **Stage Editor** (`/rally edit`): click **New checkpoint**, stand where the gate goes and face the way through – the gate stands across your view, so you run through it the way you look. The **mouse wheel** sets its width (both sides alike), the **middle mouse button** sets it. Left and right mouse work as always; the wheel zooms the camera again once the gate is set.
- The way you walk between gates becomes the stage's racing line.
- Finish as **Circuit** (closes back to gate 1, at least 3 gates), **Sprint** (at least 2 gates) or **Special Stage** (gates only, no racing line, at least 2 gates). `x` removes the last gate.
- Top-down preview of gates and racing line, north up.
- Key binding for *New checkpoint* (Options > Key Bindings > AddOns).
- `/rally stages` lists your stages.

## 0.0.1

### Added
- First building block of ARC – Azeroth Rally Championship: the addon loads, keeps its settings, and answers `/rally` (help, `version`, `trail`).
- Texts in English, German, French, Spanish, Italian, Portuguese and Russian.
- No races yet: the Northshire Mini Cup is next.
