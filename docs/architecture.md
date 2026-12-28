# Game architecture

Paths are `res://` paths in the decompiled project (game version `v2.1.2`).

## Layout

```
autoloads/                   global singletons
modules/                     reusable systems (minigame base, state machine, multiplayer, managers, UI)
minigames/<name>/            one folder per minigame;  minigames/shared/ = shared states/player/UI
minigames/intermission_new/  between-minigame hub (picker, briefing, score screen, session end)
scenes/                      bootstrap, main_menu, lobby, local_lobby, local_game, debug_lobby
scripts/scenes/game/         online session controller (Game) and its states
localization/                one CSV, 17 languages
```

## Autoloads (load order)

`Globals` (minigame registry, settings, `game_version`) → `Steamworks` → `NetworkManager` → `GameManager` (mode flags `local_game`/`custom_game`/`arcade_game`, global signals) → `PlayerManager` (`player_presences`) → `DecalManager`, `EffectManager`, `SoundManager` (`play_omni_rpc`), `CursorManager`, `Shaker`, `PauseMenu`, `GlobalOverlay` (fades), `MusicManager`, `PropManager`, `MultiplayerInput`, `AchievementManager`, `DebugTools`, `LocalizationDebugMenu`.

## Boot and modes

`scenes/bootstrap` reads launch args (`-debug-tools`, Steam `+connect_lobby`), then opens `scenes/main_menu`. From there:
- online: `scenes/lobby/lobby_scene.tscn`, then the `Game` scene
- local: `scenes/local_lobby`, then `scenes/local_game/local_game.tscn`

| Mode | Flags | Playlist |
|---|---|---|
| Original (story) | `custom_game = false` | `Globals.default_playlist`, includes the `CutsceneTest` story beat |
| Custom | `custom_game` | saved playlist filtered by `CustomMinigamesWhitelist`, optionally shuffled |
| Arcade | `custom_game` + `arcade_game` | 10 random whitelisted minigames, 1–2 rounds each |

## Session controllers

There are two near-duplicate scripts with the same state names, score dicts and `intermission_manager`:
- `Game` (`scripts/scenes/game/game.gd`): online, handles join and reconnect.
- `LocalGame` (`scenes/local_game/script/local_game.gd`): couch play.

```
SessionIntro → MinigamePick → MinigameBrief → MinigameStart → MinigamePlaying
                    ▲                                                  │ minigame.minigame_finished
                    │            more rounds → load_minigame(same) ◄───┤
                    │                         else → MinigameEnd → clear_minigame_rpc → score screen
                    └── screen_score.score_screen_hidden (or MinigameCutsceneTransition)
MinigamePick with an empty list → SessionEnd
```

Transitions use `state_machine.transition_to_rpc.rpc(&"Name")` and are host-driven. `state_changed` fires after `enter()`, so a state that transitions immediately (`MinigameStart`) is never observed: listeners see `MinigamePlaying` twice instead. The first minigame's briefing/ready-up screen is shown while the session is still in `SessionIntro`. Later briefings happen in `MinigamePick`/`MinigameBrief`. Key methods: `generate_session_playlist()`, `load_minigame(id, is_round, total_rounds)` (loads `Globals.MinigamePaths[id]`), `update_scores(more_rounds)`, `clear_minigame_rpc(was_cutscene)`.

## Scoring

Score dicts are keyed by network id: `round_score_by_network_id`, then `game_score_by_network_id` (across the minigame's rounds), then `total_score_by_network_id` (across the session). Minigames report on the host through `player_scored(id, pts)` (incremental) or `player_scores_finalized({id: pts})` (bulk). Both are multiplied by `score_multiplier`. `update_scores` folds the dicts together, and online it pushes them to clients with `receive_scores_rpc`.

## Intermission

`IntermissionManager` (`minigames/intermission_new/components/intermission_manager.gd`) holds `picker`, `screen_briefing`, `screen_score` (signals `score_screen_finished` and `score_screen_hidden`), `screen_session_end`, `cutscene_intro` and `minigame_icon_resource_array`. `intermission_manager.game` points back at the active controller.

## Localization and saves

- Strings: `tr("LOC_...")`, defined in `localization/localization sheet/Machine Party - Loc Sheet - Game Content.csv`. Mods can add strings with `TranslationServer.add_translation()`.
- Saves (`user://`, one-line JSON): `machine_party_settings`, `_game_settings`, `_customization` and `_playlist.save`. The playlist stores minigame **enum ints**.
