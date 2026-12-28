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
- Mod scripts that extend or use game classes (`Minigame`, `Intermission_IconResource`...) can't compile in `mod/`, which has no game code. Packing prints parse errors for them; that's expected, because the pack stores tokens and they compile inside the game. `deploy.ps1` ignores that stderr. `--malort-selftest` compiles every mod script in the game and lists any that fail.
- With the window open, the game segfaults when it quits at the end of a test run, after the report is written. Headless runs exit cleanly.

Assumed, not yet tested: `class_name` in mod scripts won't register, because the global class cache is read at startup. Reference mod scripts by path (`preload`) instead.

## Repo layout

```
mod/          Godot 4.5.2 project → build/malort.pck. Shipped code lives under mod/malort/ (res://malort/):
                drinking/  minigames/  patches/ (script extensions)  debug/ (test harnesses, inert without flags)
              mod/tests/ and mod/tools/ (icon generator) are excluded from the pack
overrides/    full copies of game scripts we must replace (currently only autoloads/globals.gd)
scripts/      deploy.ps1, uninstall.ps1, package.ps1 (player zip)
installer/    what players get: .bat launchers, installer.ps1 (finds Steam libraries, writes the same
              files as deploy.ps1, keeps another mod's override.cfg), READ ME.txt
```

**Changing a game script without copying it: script extensions** (verified with the minigame picker). A mod script `extends "res://<game script>.gd"` and overrides only what it needs; it can call `super(...)`. `Malort._init()` loads each one in `SCRIPT_EXTENSIONS` and calls `take_over_path(<game path>)`, so scenes loaded afterwards instantiate ours. This only works for scenes that haven't been loaded yet, which covers everything after the main menu. An overridden `@rpc` method must repeat its `@rpc` annotation. Elsewhere in mod code, **don't test a taken-over class with `is`** (e.g. `node is Intermission_GamePicker`): it broke the whole function it was in, with no error printed. Duck-type instead (`node.has_method("setup_icons_from_data_rpc")`).

A loose full copy (`overrides/`) is only needed for autoloads, and only `globals.gd` for its const tables.

**Scenes that use game assets** can't be edited in the `mod/` editor, because it can't see game resources. Our minigame scenes are a single root node with a script, and the script builds everything in code from game resources loaded by `res://` path at runtime: state scripts, overlay, shaders, the character model. To look at a game resource, run a probe script inside the game: `"<install>\Machine Party.exe" --headless -- --malort-script=<absolute path to a .gd>`. It must extend Node, and it's added under `/root/Malort`.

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
| `rules.gd` | Pure rule logic, intensity tables (`SIPS`), rule texts: `describe()` for F7, `briefing()` for the briefing page |
| `tally.gd` | Pure session drink tracker ("the tab"), keyed by a stable player key (SteamID online, device locally) |
| `minigame_rules.gd` | Minigame-specific rules: `TEXTS` for the rules texts, and host-side hooks that call `director.record_event(id, units, reason, give)` |
| `director.gd` | Node at `/root/Malort/Drinking`. Hooks, tallies, the score-screen gate, give turns, the briefing page text and RPCs |
| `overlay.gd` | Drinking-break screen. Renders a state dict (callouts, give picker, tab) as a Control inside the intermission viewport, so it lands on the game's CRT with the briefing and score screens. Falls back to CanvasLayer 98 if that viewport is missing |
| `rules_panel.gd` | The **F7** rules reference (CanvasLayer 97), anywhere. The upcoming minigame's rules are a DRINKING page of the briefing (`patches/briefing_screen.gd`) |

`rules.gd`, `tally.gd` and the bookkeeping in `minigame_rules.gd` are covered by `mod/tests/test_rules.gd`.

The generic rules (values for `normal`; see `SIPS` for the others) are listed in-game by `Rules.describe()`:
- blank round (once per minigame)
- last place
- winner gives
- wipeout (replaces the other rules)
- session loser finishes their drink

Minigame-specific events are worth `SIPS[intensity].event` per unit, drunk or given. The briefing's DRINKING page lists them. There is deliberately no cap.

How the minigame hooks work, on the host:
- The director makes one `MinigameRules` per minigame and forwards every node added while it is active. A round 1, or a different minigame id, starts a fresh one and drops the per-minigame scores and events, so a minigame left without `MinigameEnd` (F1 jump, host skip) can't leak into the next.
- Nodes are matched by their script's `class_name`, as a string (`_HOOKS`), and their signals are connected. Where the game has no signal, a property is polled each frame instead (`_changed_<property>`).
- Player ids are read from the node's `player_presence` when the event fires. Events are deduped per player per round, and "first to…" awards are given once per round.
- `round_finished()` runs end-of-round checks, and `finish()` at MinigameEnd flushes rules that span rounds.
- Where each hook comes from is in [minigames.md](minigames.md#gameplay-and-drinking-hooks).

The drinking break runs on the host, gated on `screen_score.score_screen_finished`. The director disconnects the controller's `_on_score_screen_finished` and calls it itself once the break ends:
1. **Callouts** for 5–10 s.
2. **Give turns**, one per giver (15 s each). The giver picks targets with left/right and gives with READY (local, per device) or CONFIRM (online). An online giver's client sends `_give_input_rpc` to the host, which checks the sender. Unassigned sips go to the highlighted player when time runs out. The default target is whoever drinks most this game.
3. **The tab**: running totals, plus this game's delta and finished drinks, for 6 s.

Every `_show_rpc` carries the full display state, so clients hold no drinking state. Only `_config_rpc(intensity)` is sent at session start and to late joiners, for the briefing's DRINKING page. Intensity is the host's setting (`user://malort_settings.json`), cycled with the main-menu badge or **F8**. Verified locally by `--malort-e2e`, and online (ENet, one PC) by `scripts/net-test.ps1`, including a client's give turn.

## Rules for mod code

- Mod state (drink tallies, active rules) lives in `Malort`, on the host. It syncs with `@rpc("authority", "call_local", "reliable")` and is re-sent to joining and reconnecting peers.
- Write host logic behind `multiplayer.is_server()`. That also covers local play.
- Bump `MOD_VERSION` in `mod/malort/malort.gd` on every release that changes networked behaviour.

## Roadmap

1. ~~Loader proof of concept~~: done. ~~Online over ENet on one PC~~: done (`scripts/net-test.ps1`). Next, a Steam session on two machines.
2. ~~Drinking layer v1~~, ~~tracker, give turns, rules screen~~, ~~minigame-specific rules~~: done. Next, playtest each minigame's hooks in real play (only Wrong Way's are tested).
3. ~~First new minigames~~: Steady Pour and Slide the Glass (see minigame-framework.md). Next, playtest with real controllers and online, and tune the difficulty numbers.
4. More minigames: Firewater (arena, vodka and matches) is playable. ~~Sound and animation for all three~~: done. A new game subclasses `bar_minigame.gd` or `arena_minigame.gd`, or `malort_minigame.gd` for anything else.
