# Modding: loader, build, hooks

## How the mod loads (verified 2026-12-27, headless self-test)

`scripts/deploy.ps1` installs three things next to the game exe:

```
override.cfg                                 redefines the Globals autoload and adds Malort
malort/malort.pck                            built from mod/ (our scripts and scenes, under res://malort/)
malort/overrides/autoloads/globals.gd        loose text copy of overrides/autoloads/globals.gd
```

1. Godot merges `override.cfg` (next to the exe) into the project settings. Redefining the **existing** key `autoload/Globals` keeps its **first** load position. New keys (`autoload/Malort`) are appended after the game's autoloads.
2. `Globals` therefore loads from our loose script (absolute path). Its `_init()` (marked `# MALORT`) mounts `malort.pck` with `load_resource_pack(path, false)` before any other autoload is loaded.
3. The appended `Malort` autoload (`res://malort/malort.gd`, from the pack) is now resolvable. It bumps `Globals.game_version`, then runs hooks and UI.

Gotchas, all verified:
- `override.cfg` **must not have a UTF-8 BOM**, or Godot silently ignores it (PowerShell 5.1's `Set-Content -Encoding utf8` adds one).
- The exported pack also contains `project.binary`, `.godot/uid_cache.bin` and `.godot/global_script_class_cache.cfg`. Mounting with `replace_files = false` keeps the game's copies, and game UIDs still resolve.
- The game crashes on exit if it quits during the main menu's intro. The self-test waits 10 s first.
- Release builds flush `godot.log` only on warnings and errors, so `print()` lines can be missing from a live or killed run. Use `push_warning` for diagnostics you need to read.

Assumed, not yet tested: `class_name` in mod scripts won't register, because the global class cache is read at startup. Reference mod scripts by path (`preload`) instead.

## Repo layout

```
mod/          Godot 4.5.2 project → build/malort.pck. Shipped code lives under mod/malort/ (res://malort/);
              mod/tests/ is excluded from the pack; malort/debug/e2e.gd ships but is inert without its flag
overrides/    full copies of game scripts we must replace (currently only autoloads/globals.gd)
scripts/      deploy.ps1, uninstall.ps1
```

Overrides that aren't autoloads would need a different mechanism. A loose file only works for autoloads, through `override.cfg`. For other game scripts, prefer hooks. If a replacement is truly needed, ship it in the pack with its `.remap` and mount with `replace_files = true`, once that has been tested.

Not yet solved: editing mod scenes that reference game assets in the editor. The `mod/` project can't see game resources. Options include temporarily linking the decompiled project's folders into `mod/` (gitignored), or building scenes in a scratch copy of the decompiled project and copying only our files back.

## Hook points (no overrides needed)

| Want | Hook |
|---|---|
| Know when a session or minigame starts | `get_tree().node_added`, filtering for `Game`, `LocalGame` and `Minigame` nodes |
| Scoring events | `minigame.player_scored`, `minigame.player_scores_finalized` (host) |
| Round and minigame end | `minigame.minigame_finished`, controller `state_machine.state_changed` (`MinigameEnd`, `SessionEnd`) |
| Score screen timing | `game.intermission_manager.screen_score.score_screen_finished` / `score_screen_hidden` |
| Our UI | CanvasLayers owned by the `Malort` autoload, which has the same path (`/root/Malort`) on every peer, so its `@rpc`s work |

## Drinking layer (`mod/malort/drinking/`)

| File | Role |
|---|---|
| `rules.gd` | Pure rule logic and the intensity tables (`SIPS`). Unit-tested by `mod/tests/test_rules.gd` |
| `director.gd` | Node at `/root/Malort/Drinking`. Hooks, per-round tallies, the score-screen gate, and the show/hide RPCs |
| `overlay.gd` | Callout panel (CanvasLayer 98, uses the game's `whitrabt.ttf`) |

Rules are generic, so they work for every minigame. The values below are for `normal`; `light` and `heavy` scale them (see `SIPS`):
- **Blank round** (scored 0 in a round): drink 1
- **Last place** in the minigame (ties all drink): drink 2
- **Winner**: gives out 2
- **Wipeout** (nobody scored): everyone drinks 1, replacing the rules above
- **Session loser**: finishes their drink

Flow, all on the host:
1. Each round's Minigame signals are tallied.
2. When the controller enters `MinigameEnd`, the rules are evaluated (session rules too if the playlist is now empty).
3. The director disconnects the controller's `_on_score_screen_finished` from `screen_score.score_screen_finished` and handles it itself. It sends `_show_rpc` to all peers, waits 6–15 s, sends `_hide_rpc`, then calls the controller's original method.

Each RPC carries the full callout payload, so clients keep no drinking state. Verified locally by `--malort-e2e` (a real `LocalGame` session with forced round results). **Not yet verified online.** Intensity is the host's setting (`user://malort_settings.json`), cycled with the main-menu badge or **F8**.

## Rules for mod code

- Mod state (drink tallies, active rules) lives in `Malort`, on the host. It syncs with `@rpc("authority", "call_local", "reliable")` and is re-sent to joining and reconnecting peers.
- Write host logic behind `multiplayer.is_server()`. That also covers local play.
- Bump `MOD_VERSION` in `mod/malort/malort.gd` on every release that changes networked behaviour.

## Roadmap

1. ~~Loader proof of concept~~: done. Next, test online with two machines or accounts.
2. ~~Drinking layer v1~~: done. Next: playtest tuning and an in-game rules reference.
3. First new minigame: registered in the `globals.gd` override, following minigame-framework.md.
4. Per-minigame drink events (see the notes in minigames.md) and more minigames.
