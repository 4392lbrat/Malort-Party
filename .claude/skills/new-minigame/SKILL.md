---
name: new-minigame
description: Checklist for adding a new Malort minigame (or a new rule-bearing change to one) - registration in globals/registry/drinking texts, scene and base class choice, online rules, icon, tests and docs. Use when creating or registering a minigame.
---

# Add a Malort minigame

How the minigame framework works: docs/minigame-framework.md. Use `steady_pour` (bar) and `firewater` (arena) as worked examples. `<Key>` is the enum name, e.g. `Firewater`.

## 1. Register (every change marked `# MALORT`)

- `overrides/autoloads/globals.gd`, six places, appended after the last Malort entry:
  - `enum MinigameIdentifier`: the next id after `Bootlegging` (25).
  - `CustomMinigamesWhitelist`.
  - `MinigamePaths`: `res://malort/minigames/<name>/<name>.tscn`.
  - `MinigameIconPaths`: `.../<name>/icon.png`.
  - `MinigameReadableNames`: the title in caps.
  - `MinigameTaglines`.
- `mod/malort/minigames/registry.gd` holds the briefing:
  - `icon`, `brief` text, and `controls` as `[label, keyboard icon, pad icon]`.
  - Icon enum: 0 MouseLeft, 6 KeyboardWASD, 13 ControllerAnalog, 17 ControllerFaceSouth.
- `mod/malort/drinking/minigame_rules.gd` `TEXTS["<Key>"]`: the rule lines, using `{n}` or `{2n}`.
- `mod/tests/test_rules.gd` `WHITELISTED`: add `<Key>`.
- Icon: add a `_<name>()` drawing to `mod/tools/make_icons.gd` (256x256 light-grey glyph), then run `<godot console> --headless --path mod --script res://tools/make_icons.gd`. Look at the PNG.

## 2. Scene and base

- `<name>.tscn` is only a root `Node3D` named `<Key>` with the script. Build everything else in code.
- Extend one base in `mod/malort/minigames/shared/`. Each file's header lists its hooks.
  - `bar_minigame.gd`: one button and one attempt per round. Implement `build_scene`, `build_station`, `update_player`, `evaluate_result`, `result_events`, …
  - `arena_minigame.gd`: run around, last one standing. Implement `build_arena`, `spawn_points`, `speed_factor`, `on_killed`, `on_survivor`, `on_death_shown`. The host calls `kill(id, killer, cause)`.
  - `malort_minigame.gd`: anything else. Implement `build_world`, `make_round_params`, `on_round_params`, `on_play_started`, `update_play`, `on_time_up`, and end the round with `finish_round(points)`.
- Set `play_seconds` and `results_seconds` in `_ready()` before `super._ready()`.
- Sound and animation: play them in the handlers every peer already runs, never through new RPCs. Use `sfx()`/`sfx_loop()`, `ambience_sound` and the character's rig (`rig_of(model)`). A new CC0 sound file needs a row in `mod/malort/audio/CREDITS.md`.

## 3. Rules that keep online play working

- The host decides every outcome. Clients send requests through `any_peer` RPCs, and the host validates the sender (`multiplayer.get_remote_sender_id()`). Results go out as `@rpc("authority", "call_local", "reliable")` on the minigame node.
- Every peer builds identical nodes (same names and paths) from the sorted `player_ids`. Put the host's random choices in `make_round_params`, and use a seeded `RandomNumberGenerator` for cosmetic randomness.
- **Never use 0 as "no player"**: local ids include `-1` and `0`. Use `NOBODY` (arena) or `NO_ID`.
- An override of `on_round_params` must call `super`, because the arena starts its movement sync there.
- The root isn't a `Node3D`: get physics from `world.get_world_3d()`.
- Drinking: on the host, emit `malort_event(id, units, reason, give)` with reasons that match the `TEXTS` lines.
- Read input only for players this peer `controls(id)`, and skip it when `input_blocked(presence)`. Honour `debug_inputs` so tests can drive the game.

## 4. Tests (then run the verify-mod skill)

- `mod/malort/debug/minigame_test.gd`:
  - add the game to the playlist
  - add a `_drive` branch (arena games: `ArenaBot` from `debug/arena_bot.gd`)
  - add checks to `_finish`
  - add screenshots of key moments
- If the game adds new networking, add a scenario:
  - in `mod/malort/debug/net_test.gd`: `PLAYLISTS`, the header list, a `_drive` branch and `_checks`
  - add it to the default list in `scripts/net-test.ps1`
- Bar-game `Finish` handlers read `_station_labels`, so guard with `"_station_labels" in mg` in any shared harness code.

## 5. Docs

- `docs/minigames.md`: add a catalog row (enum, id, title, folder).
- Put the rules in the script's header comment.
- New base class or framework fact: update `docs/minigame-framework.md`.
- New net-test scenario: update the scenario table in `docs/multiplayer-and-input.md` and the scenario count and run time in the verify-mod skill.

Try it in-game: launch with `-debug-tools`, then **F1** jumps to any whitelisted minigame. `& .\scripts\net-test.ps1 -Manual` opens tiled windows for online play.
