# Minigame catalog

"White" means the minigame is in `CustomMinigamesWhitelist`. "Story" is its round count in `default_playlist`. Folders are under `res://minigames/`.

| Enum | Int | Title | Folder | White | Story |
|---|---|---|---|---|---|
| `ChiselGauntlet` | 0 | CHISEL GAUNTLET | `chisel_gauntlet_multiplayer/` | ✓ | 2 |
| `ExplodingCollarRace` | 1 | MINEFIELD | `exploding_collar_race/` | ✓ | 3 |
| `EscalatorPit` | 2 | WRONG WAY | `escalator_pit/` | ✓ | 2 |
| `ManufactureGun` | 3 | FIREARM FACTORY | `manufacture_gun/` | ✓ | 3 |
| `SmokeBreak` | 4 | SMOKE BREAK | `smoke_break/` | ✓ | 2 |
| `DiscoDodge` | 5 | STABLE FOOTING | `disco_dodge/` (scripts in `scrips/`) | ✓ | 3 |
| `ShapeCutter` | 6 | unreleased | `shape_cutter/` | | |
| `KnifeAtTheOffice` | 7 | INSIDE JOB | `knife_at_the_office/` | ✓ | 3 |
| `ScavangerChairs` | 8 | unreleased | `scavenger_chairs/` | | |
| `TrainRace` | 9 | TUNNEL HAZARD | `train_race/` | ✓ | 3 |
| `DuckHunt` | 10 | DUCK HUNT | `duck_hunt/` | ✓ | 2 |
| `GreenPea` | 11 | TABLE MANNERS | `green_pea/` | ✓ | 2 |
| `DvdRoomba` | 12 | LETHAL REBOUND | `dvd_roomba/` | ✓ | 3 |
| `JunkPlatform` | 13 | DEBRIS PLATFORMS | `junk_platform/` | ✓ | 3 |
| `SpineBreaker` | 14 | SPINE BREAKER | `spine_breaker/` | ✓ | 3 |
| `MemorizePath` | 15 | unreleased | `memorize_path/` | | |
| `ForkliftCertified` | 16 | FORKLIFT CERTIFIED | `forklift_certified/` | ✓ | 3 |
| `BurnRecycle` | 17 | THE FILTER | `burn_recycle/` | ✓ | 2 |
| `CutsceneTest` | 18 | story cutscene | `cutscene_test/` | | 1 |
| `CutsceneGame02` | 19 | story cutscene | `cutscene_game_02/` | | |
| `EMPTY` | 20 | sentinel | | | |

The unreleased minigames ship with full code and scenes, so they can be studied or finished as mod content.

## Notes

Add a section per minigame as it gets studied: rules, scoring (file:function), drink-worthy events, hook point.

### WRONG WAY (`EscalatorPit`)
- Rules: enter direction sequences to climb a down-escalator. Fall behind into the shredder and you die.
- Scoring (`scripts/escalator_pit.gd`): the first finisher gets 2 and later finishers get 1 (`_on_finish_area_entered`). Each death gives +1 to every survivor (`_on_kill_area_entered`). The last survivor gets +1 (`check_game_end` → `player_scores_finalized`).
- Drink events: death, last place.
