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
| `SteadyPour` | 21 | STEADY POUR (Malort) | `res://malort/minigames/steady_pour/` | ✓ | |
| `SlideTheGlass` | 22 | SLIDE THE GLASS (Malort) | `res://malort/minigames/slide_the_glass/` | ✓ | |
| `Firewater` | 23 | FIREWATER (Malort) | `res://malort/minigames/firewater/` | ✓ | |
| `ShotRoulette` | 24 | SHOT ROULETTE (Malort) | `res://malort/minigames/shot_roulette/` | ✓ | |
| `Bootlegging` | 25 | BOOTLEGGING (Malort) | `res://malort/minigames/bootlegging/` | ✓ | |
| `MashTun` | 26 | MASH TUN (Malort) | `res://malort/minigames/mash_tun/` | ✓ | |

The unreleased minigames ship with full code and scenes, so they can be studied or finished as mod content.

Malort's own minigames are appended after `EMPTY` and live in our pack. Each one's rules are in its script header, and their drinking events in `MinigameRules.TEXTS`.

## Gameplay and drinking hooks

The rules summaries come from each minigame's in-game briefing (`LOC_MG_BRIEF_xx`). The drinking rules themselves are `TEXTS` in `mod/malort/drinking/minigame_rules.gd`. This table records where each rule's event comes from. "Player" is the minigame's player script; "main" is its root script.

All sources were checked in the decompiled code to fire on the host. Each is deduped per player per round unless the rule says "every". `--malort-hooks-test` (`debug/hooks_test.gd`) fires every hook below through the game's own functions in a local session and checks each records once, for the right player, pad 0 included. Online, they rely on the host-side sources listed here.

| Title | Rules (briefing) | Hook source |
|---|---|---|
| SMOKE BREAK | Smoke in order; too much smoke = cough, too little = slow | player `eliminated()` (from `eliminate_rpc`); coughing: the anim handler's `anim_player.animation_started("coughingN")` (`start_coughing` is a call_local RPC) |
| FIREARM FACTORY | Find parts, build the gun, shoot everyone | player `dead(id, killer_id)`, on every peer after `kill_rpc` |
| WRONG WAY | Climb the down-escalator | player `dead()` (its id argument is the local peer's, so use the node's own); player `top_reached()` from `finish_rpc` |
| CHISEL GAUNTLET | Memorize, carve, submit | `shotgun_handler.eliminate_player_by_id(id)` from `verifiy_player_rpc` |
| MINEFIELD | Sonar through a minefield | player `exploded(id)`: server-only, with two emit paths; player `finish_reached()` from `finished_rpc` |
| TUNNEL HAZARD | Hide in green zones from the train | player `event_died(id)`, server-only |
| STABLE FOOTING | Shuffled tiles; don't fall | player `died(id)` from `fall_rpc` |
| TABLE MANNERS | Don't eat while the Host watches; finish your meal | player `died(id)`, server-only; plate check at round end: `not is_dead and not is_finished` |
| INSIDE JOB | Find the syringe, infect others; infected revive and hunt | player `infected(id, by_id)`, server-only |
| DUCK HUNT | Runners reach the exit; hunter shoots (headshot kills) | duck `shot_not_dead()` (hit, alive) and `got_shot(id)` (killed), both from `shot_rpc` and health-based; the hunter is the `DuckHuntHunterPlayer` node; duck `finished(id)` = escaped |
| LETHAL REBOUND | Avoid bouncing discs | player `event_died(id)`, server-only; shover from the node's `shoved` and `ach_shoved_by_network_id` (the game's `event_shoved_died` drops id 0, i.e. local pad 0) |
| DEBRIS PLATFORMS | Too much junk on your platform and you die | player `emit_died(id)`: server-only, also emitted by the compactor; `event_fallen(hit_by)` uses 0 for nobody, so a 0 is trusted only while `is_hit` |
| SPINE BREAKER | Don't let it get you; if it does, get it off | grab: polls the device's `is_attached` (victim `attached_to`); player `emit_died(id)`, server-only |
| THE FILTER | Sort the line: recycle tech, burn art | polls player `ach_invalid_inputs` (wrong sorts, counted on every peer); eliminations: polls main `dead_players` |
| FORKLIFT CERTIFIED | Collect crates (steal allowed); least efficient eliminated | polls main `dead_players` |

### Wrong Way scoring (`scripts/escalator_pit.gd`)
- The first finisher gets 2 points and later finishers get 1 (`_on_finish_area_entered`).
- Each death gives +1 to every survivor (`_on_kill_area_entered`).
- The last survivor gets +1 (`check_game_end` → `player_scores_finalized`).
