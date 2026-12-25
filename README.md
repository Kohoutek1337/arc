<p align="center"><img src="brand/arc-icon-400.png" width="200" alt="ARC – Azeroth Rally Championship"></p>

# ARC – Azeroth Rally Championship

Rally racing across Azeroth for **WoW: Forever**: run timed stages through forests, mines and mob camps, chase your ghost, earn up to three stars per stage and win the cup in every zone.

> **Status: early development.** Version 0.1.0 is the first playable test build: make your own stages with the editor and race them. The first official cup, the **Northshire Mini Cup** for level 1 characters, comes next.

## Thank you, Drawcraft
The gates, racing line and ghost that ARC draws on the ground would not stand still without **[Drawcraft](https://www.curseforge.com/wow/addons/drawcraft)**. Its authors measured how the WoW Forever camera really behaves – the marker lagging a frame or two, the eased zoom, the camera pulled in by trees and walls, mouse dragging – and built a camera tracker that follows all of it. ARC uses that tracker (`Camera.lua`, `Solver.lua`, `Tracker.lua`) unchanged, under Drawcraft's MIT license. We took it without asking first, so here it is loud and clear: **thank you, Drawcraft authors.** If you like drawing on the world, go and get Drawcraft – it does far more than ARC ever will.

## Install
- **CurseForge:** search for *ARC – Azeroth Rally Championship* in the CurseForge app.
- **By hand:** download `v.X.Y.Z-ARC.zip` from [Releases](https://github.com/kohoutek1337/arc/releases) and unpack the `ARC` folder into `World of Warcraft/_forever_/Interface/AddOns/`.

## Finding stages
Open the world map: every stage has an ARC pin at its start, and the Cup panel on the right lists the stages of that map. Near a start, the stage card opens by itself. The ARC button next to the minimap opens the ARC menu.

## Commands
| Command | What it does |
| --- | --- |
| `/rally` | help |
| `/rally version` | show the version |
| `/rally trail` | switch Trail View on or off |
| `/rally race` | pick a stage and race it |
| `/rally stop` | stop the race |
| `/rally world` | drawing in the world on or off |
| `/rally minimap` | racing line on the minimap on or off |
| `/rally edit` | Stage Editor: set gates, finish as Circuit, Sprint or Special Stage |
| `/rally stages` | list your stages |

## Planned
Stages (Circuit, Sprint, Special Stage), cups per zone, championships and lore trophies · stars and points · leagues (Pure, Class, Open, Tauren) with a run log · racing line and checkpoints drawn in the world · Trail View overlay · ghosts shared between ARC players · validated runs and online leaderboards · Stage of the Week.

## Languages
English, Deutsch, Français, Español, Italiano, Português, Русский. Texts live in `tools/locales/*.txt`; run `python3 tools/locales.py` after editing them.

## Development
- `python3 tools/test_addon.py` – loads the addon in a WoW stand-in (`pip install lupa`)
- `python3 tools/package.py` – builds `dist/v.X.Y.Z-ARC.zip`
- `python3 tools/game_versions.py --check` – does the TOC cover the live game (and the test realm)?

### Release
1. Set the version: `python3 tools/set_version.py 0.1.0` and add a `## 0.1.0` section to `CHANGELOG.md`.
2. Push a tag `v0.1.0` (or run the *Release* workflow). It tests, builds, makes the GitHub release and uploads to CurseForge.

CurseForge setup: repository secret `CF_API_KEY` (a CurseForge API token). The project id 1899871 is built in; a repository variable `CF_PROJECT_ID` overrides it.

## License
[MIT](LICENSE). The camera tracking for the world drawing (`addon/ARC/lib/Drawcraft`) comes unchanged from [Drawcraft](https://www.curseforge.com/wow/addons/drawcraft) 1.0.0, MIT, © the Drawcraft authors – see *Thank you, Drawcraft* above. Free, open source, no ads, no accounts, no data collection.
