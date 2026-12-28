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
| `rules.gd` | Pure rule logic, intensity tables (`SIPS`), `describe()` for the rules screen |
| `tally.gd` | Pure session drink tracker ("the tab"), keyed by a stable player key (SteamID online, device locally) |
| `minigame_rules.gd` | Minigame-specific rules: `TEXTS` for the rules panel, and host-side hooks that call `director.record_event(id, units, reason, give)` |
| `director.gd` | Node at `/root/Malort/Drinking`. Hooks, tallies, the score-screen gate, give turns, the rules panel and RPCs |
| `overlay.gd` | Drinking-break screen (CanvasLayer 98, the game's `whitrabt.ttf`). Renders a state dict: callouts, give picker, tab |
| `rules_panel.gd` | Rules list (CanvasLayer 97). Shown automatically beside the ready-up screen, and anywhere with **F7** |

`rules.gd`, `tally.gd` and the bookkeeping in `minigame_rules.gd` are covered by `mod/tests/test_rules.gd`.

The generic rules (values for `normal`; see `SIPS` for the others) are listed in-game by `Rules.describe()`:
- blank round (once per minigame)
- last place
- winner gives
- wipeout (replaces the other rules)
- session loser finishes their drink

Minigame-specific events are worth `SIPS[intensity].event` per unit, drunk or given. The rules panel lists them beside the ready-up screen. There is deliberately no cap.

How the minigame hooks work, on the host:
- The director makes one `MinigameRules` per minigame and forwards every node added while it is active.
- Nodes are matched by their script's `class_name`, as a string (`_HOOKS`), and their signals are connected. Where the game has no signal, a property is polled each frame instead (`_changed_<property>`).
- Player ids are read from the node's `player_presence` when the event fires. Events are deduped per player per round, and "first to…" awards are given once per round.
- `round_finished()` runs end-of-round checks, and `finish()` at MinigameEnd flushes rules that span rounds.
- Where each hook comes from is in [minigames.md](minigames.md#gameplay-and-drinking-hooks).

The drinking break runs on the host, gated on `screen_score.score_screen_finished`. The director disconnects the controller's `_on_score_screen_finished` and calls it itself once the break ends:
1. **Callouts** for 5–10 s.
2. **Give turns**, one per giver (15 s each). The giver picks targets with left/right and gives with READY (local, per device) or CONFIRM (online). An online giver's client sends `_give_input_rpc` to the host, which checks the sender. Unassigned sips go to the highlighted player when time runs out. The default target is whoever drinks most this game.
3. **The tab**: running totals, plus this game's delta and finished drinks, for 6 s.

Every `_show_rpc` carries the full display state, so clients hold no drinking state. Only `_config_rpc(intensity)` is sent at session start and to late joiners, for the rules panel. Intensity is the host's setting (`user://malort_settings.json`), cycled with the main-menu badge or **F8**. Verified locally by `--malort-e2e`. **Not yet verified online**, including client-side giving.

## Rules for mod code

- Mod state (drink tallies, active rules) lives in `Malort`, on the host. It syncs with `@rpc("authority", "call_local", "reliable")` and is re-sent to joining and reconnecting peers.
- Write host logic behind `multiplayer.is_server()`. That also covers local play.
- Bump `MOD_VERSION` in `mod/malort/malort.gd` on every release that changes networked behaviour.

## Roadmap

1. ~~Loader proof of concept~~: done. Next, test online with two machines or accounts.
2. ~~Drinking layer v1~~, ~~tracker, give turns, rules screen~~, ~~minigame-specific rules~~: done. Next, playtest each minigame's hooks in real play (only Wrong Way's are tested).
3. First new minigame: registered in the `globals.gd` override, following minigame-framework.md.
4. More minigames.
