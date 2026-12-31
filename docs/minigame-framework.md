# Minigame framework

Reference example: **Wrong Way** (`minigames/escalator_pit/`, the smallest real minigame).

## Registration: const tables in `autoloads/globals.gd`

| Table | Purpose |
|---|---|
| `enum MinigameIdentifier` | The id. Ints appear in saves and RPCs, so **append after `EMPTY`, never insert** |
| `MinigamePaths` | id → `.tscn`. Required |
| `MinigameIconPaths`, `MinigameReadableNames`, `MinigameTaglines` | icon, `LOC_MG_TITLE_xx`, `LOC_MG_TAGLINE_xx` |
| `CustomMinigamesWhitelist` | allowed in custom/arcade playlists and the F1 debug menu. The picker grid shows only 15 icons (`intermission_game_picker.gd`, `for i in 15`) from a shuffled list of all whitelisted games; our `patches/game_picker.gd` swaps the next, last and playlist games into those 15. Checked with 18: the lobby playlist scrolls, the F1 grid fits, arcade draws 10 at random |
| `default_playlist`, `MinigameRoundsByPlayerCount` | story order/rounds and per-player-count round overrides |

These are `const`, so adding a minigame means editing `overrides/autoloads/globals.gd`. Names and taglines can be plain text, since `tr()` returns unknown keys unchanged.

The briefing screen (icon, brief pages, controls) comes from `IntermissionManager.minigame_icon_resource_array`, an array of `Intermission_IconResource` matched by `identifier`. `mod/malort/minigames/registry.gd` appends ours when the manager enters the tree. Control icons are `InputIconMapping.InputAction` values (0 = mouse left, 17 = controller south, which is `action_1`).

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

## Adding a minigame (as done for Steady Pour and Slide the Glass)

1. **Register** in `overrides/autoloads/globals.gd`: append the id after `EMPTY`, then add the path, icon path, name, tagline and whitelist entry, each marked `# MALORT`. Add briefing data to `mod/malort/minigames/registry.gd` and drinking texts to `MinigameRules.TEXTS`.
2. **Scene**: `res://malort/minigames/<name>/<name>.tscn` is a single root node whose script extends `Minigame`. Build everything else in code, because game resources aren't visible to the `mod/` editor.
   - The `StateMachine` (child named `StateMachine`, `initial_state` `Empty`) holds the shared `Round`, `PlayerMarker` and `Countdown` states plus our `Play` and `Finish`. Set `owner = root` on every state, because the states call `owner.minigame_overlay`.
   - `PlayerMarker` must stay: it fades out the black round screen. Give it an empty `players_node` if there are no player nodes.
   - Instance `res://modules/minigame/components/overlay/minigame_overlay.tscn` into `minigame_overlay`.
   - The root must define `fade_in_ambience()`, which the Round state calls.
3. **Lifecycle**:
   - Local play: emit `minigame_ready(1)` from `_ready`.
   - Online: emit it from `all_players_loaded()` on the host.
   - `initialize()` → `transition_to_rpc("Round")`. The countdown's `expired` → Play.
   - The round ends with `player_scores_finalized` then `transition_to_rpc("Finish")`; Finish emits `minigame_finished`.
4. **Players** don't have to be spawned nodes. Every peer can build the same visuals from `PlayerManager.player_presences` (sorted ids), which avoids a `MultiplayerSpawner`.
5. **Character**:
   - The game's model is `res://minigames/exploding_collar_race/models/main character2/main character2.glb`. It is about 4.4 units tall, faces -Z, and has the animations `standing idle`, `running` and `tpose`.
   - Other minigames' animations play on it when their tracks target `Armature/Skeleton3D:<bone>`, and most do. `standing_at_cart*` (`armature scientist`) and `lobby_scene_pose*` (`Armature_001`) don't.
   - For cosmetics, add `res://modules/character_customization/customization_assigner_instance.tscn` under its `Armature/Skeleton3D`, with `character_mesh` set to `character mesh`. Then call `assign_hat`, `assign_glasses` and `assign_suit_color` with `presence.customization`.
6. **Input**:
   - Use `DynamicInput.is_action_pressed(presence.device_id, "action_1")` for players this peer controls: all of them in local play, only your own online.
   - Skip input while `PauseMenu.active` or the window is unfocused.
7. **Drinking**: our minigames emit `malort_event(id, units, reason, give)` on the host. `MinigameRules` forwards it to the director.

`mod/malort/minigames/shared/` implements all of this. Each file's header covers its flow and subclass hooks:
- `malort_minigame.gd`: the common base (state machine, round params, timer, scoring, helpers).
- `bar_minigame.gd`: one-attempt-per-round games (Steady Pour, Slide the Glass, Shot Roulette). Override `score_round()` when the round isn't ranked by error, or `in_play()` and `on_all_in()` for several attempts a round from fewer and fewer players (Slide the Glass: last one standing); `head_barkeep()` builds the house's own man.
- `arena_minigame.gd` + `arena_player.gd`: players running around one arena, last one standing (Firewater); a subclass can turn that off with `last_one_standing_wins()` and end rounds itself (Bootlegging). Each player moves on its own peer and syncs through a code-built `MultiplayerSynchronizer`, so anything that moves a player (a push's `knock()`) must run on that player's authority peer; to move one somewhere (respawn), the host RPCs every peer and the authority calls `put_at()`. Input: `read_move()`, `action_pressed()` (action_1) and `button_pressed()` for another button (Bootlegging's brace is action_2). Ids can be `0` locally, so "no player" is `NOBODY`. An arena whose `has_height()` is true (Mash Tun) gets gravity, a hop (`hop_pressed()`, action_2), moving floors (`AnimatableBody3D`, moved in `_physics_process` with `sync_to_physics` off) and a liquid at `liquid_level()`: players swim in it and climb out where `climb_target()` allows. Their `net_state` (GROUND, AIR, SWIM, CLIMB) syncs with their position.
- `rig.gd` (+ `bone_nudge.gd`): every `character()` gets one. It plays base loops and borrowed one-shots, places hands with `arm_ik.gd` (two-bone IK whose elbow is a hinge, so hands keep their natural angle; Godot's `SkeletonIK3D` ignores bone roll and turned them upside down), and has reactions such as `cheer`, `facepalm` and `throw`. Arms are short (a hand reaches ~0.5 m from the shoulder), so put whatever a hand touches within reach (move or lean the character), carry things at `palm()` rather than at the IK target, and check `miss()` in the minigame test (Shot Roulette does).
- `props.gd` (`props` on every minigame): bottles, glasses and matches built in code to match the game's own props (chunky, bevelled, with printed labels and grime). The labels are painted at runtime, so no image files are needed. Build new props there rather than from bare `box()`/`cylinder()` shapes.
- `set_dressing.gd` (`dressing` on every minigame): the room around the game, in the game's grimy industrial look. It provides `surface()` (the game's own textures, tiled in world space by `grime_surface.gdshader`), `game_prop()` (the game's own models, such as crates, radiators and doors, by `res://` path), and bar pieces (`counter`, `back_bar`, `neon`, `pendant_lamp`, `stool`, `keg`, `pipe`, `hazard`). It is visual only: give collision with `blocker()` (arena) and keep neon off the top of the screen, where the HUD text sits.
- Sound: `sfx()`, `sfx_loop()` and `stop_sound()` in `malort_minigame.gd` play on the game's `MINIGAME_SFX` bus, which the game mutes at round end. Set `ambience_sound` for a loop from the round screen on. Game sounds are used by `res://` path. Our own CC0 files live in `mod/malort/audio/`, with a row each in its `CREDITS.md`.
- Look: every Malort game gets the game's vignette and posterize filter over the whole screen. Posterize keeps fewer red levels than green and blue, so tinted greys and soft light falloff (spotlights, cool moonlight, metallic sheen) band into green and purple rings. Light with neutral or warm colours and even light.
- Sound and animation are cosmetic. Every peer drives them from state it already gets (RPC handlers, live values), so they need no RPCs of their own.

Testing: `"<install>\Machine Party.exe" -- --malort-minigame-test` plays our games with scripted inputs (arena games through `mod/malort/debug/arena_bot.gd`) and writes `user://malort_minigame_test.json`. Run it without `--headless` to also save screenshots (`user://malort_shot_*.png`). Add `--malort-players=4` for a full lobby (the game's maximum): every game must still read clearly with four.
