# Minigame framework

Reference example: **Wrong Way** (`minigames/escalator_pit/`, the smallest real minigame).

## Registration: const tables in `autoloads/globals.gd`

| Table | Purpose |
|---|---|
| `enum MinigameIdentifier` | The id. Ints appear in saves and RPCs, so **append after `EMPTY`, never insert** |
| `MinigamePaths` | id → `.tscn`. Required |
| `MinigameIconPaths`, `MinigameReadableNames`, `MinigameTaglines` | icon, `LOC_MG_TITLE_xx`, `LOC_MG_TAGLINE_xx` |
| `CustomMinigamesWhitelist` | allowed in custom/arcade playlists and the F1 debug menu. **The picker hard-codes 15 icons** (`intermission_game_picker.gd`, `for i in 15`), and the current whitelist has exactly 15, so a 16th minigame needs a picker fix |
| `default_playlist`, `MinigameRoundsByPlayerCount` | story order/rounds and per-player-count round overrides |

These are `const`, so adding a minigame means editing `overrides/autoloads/globals.gd`. The intermission also has per-minigame resources wired in its scene (`Intermission_IconResource`, `Intermission_GameBriefInfo`). **Check how they are indexed before adding the first minigame.**

## `Minigame` base class (`modules/minigame/minigame.gd`)

The root node of every minigame scene extends it.

| Signal | Meaning |
|---|---|
| `minigame_ready(id)` | Host: everyone has loaded. The controller then enters `MinigameStart` and calls `initialize(round, total, scores)` |
| `player_scored(id, pts)` / `player_scores_finalized(dict)` | Scoring (host) |
| `minigame_finished(id)` | Round over. Emitted from the `Finish` state |
| `minigame_loaded`, `host_loaded`, `debug_player_specifics_initialized`, `before_player_marker_show` | Plumbing and debug hooks |

Virtuals: `initialize` (call `super`), `all_players_loaded`, `player_disconnected`, `cleanup`, `initialize_debug_specifics`, `fade_in_ambience`. Built-in RPCs: `cleanup_rpc`, `set_countdown_mesage_rpc`, `set_effects_visibility_rpc`, `set_minigame_sfx_linear_volume_rpc`.

Load handshake: online, clients RPC `player_loaded` to the host, and once all have arrived `all_players_loaded()` → `minigame_ready`. In local play `_ready` returns early, so each minigame emits `minigame_ready(1)` itself when `GameManager.local_game` is set.

## Round lifecycle

The minigame's own `StateMachine` (child node named `StateMachine`) runs `Empty → Round → PlayerMarker → Countdown → Play → Finish`:
- `Round`, `PlayerMarker` and `Countdown` are shared (`minigames/shared/states/`). The Countdown emits `countdown_started`, `tick` and `expired` on the host.
- `Play` and `Finish` are per-minigame. `Finish` emits `owner.minigame_finished`.
- States extend `State` (`init/can_enter/can_leave/enter(msg)/exit/update/update_physics`).

## Scene shape (Wrong Way)

```
<root Node3D, script extends Minigame>   exports: minigame_overlay, countdown_state, spawn positions…
├─ WorldEnvironment, post processing     vignette/posterize BackBufferCopy rects
├─ Components/                           minigame handlers, MultiplayerSynchronizer, ambience
├─ StateMachine/                         Empty, Rules, Round, Countdown, PlayerMarker, Play, Finish
├─ PlayerSpawner (MultiplayerSpawner), Players (Node3D)
├─ PlayerSpawnPositions/                 4 × Marker3D
└─ lights, CameraTarget/Camera3D, minigame overlay (modules/minigame/components/overlay/)
```

## Players

- Usually `BaseCharacterBodyPlayer` (`minigames/shared/components/base_player/`). The host spawns one per presence and RPCs `set_player_presence_rpc(id)`, which sets authority, nametag and cosmetics.
- Input is read only by the local authority, or always in local play. Local play reads per device: `DynamicInput.is_action_just_pressed(presence.device_id, "left")`.
- Outcomes (kills, finishes, points) are decided on the host and broadcast with `call_local` RPCs.

## New-minigame checklist (draft, to be validated)

1. Our files go under `res://malort/minigames/<name>/` in `mod/`.
2. The root script extends `Minigame` and implements `initialize`, `all_players_loaded`, `player_disconnected`, `cleanup` and the local-play `minigame_ready`.
3. `StateMachine` with the shared `Round`, `PlayerMarker` and `Countdown` states, plus our own `Play` and `Finish`.
4. Player scene: `set_player_presence_rpc`, authority-gated input, `DynamicInput` for local play. Up to 4 spawn markers.
5. Score through `player_scored` / `player_scores_finalized` on the host.
6. Register in the `globals.gd` override and add the icon, brief info and translation keys.
