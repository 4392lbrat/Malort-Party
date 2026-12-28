# Malort-Party

Mod for **Machine Party** (Godot 4.5.2) that adds drinking-game rules and new minigames. It must work in local couch play **and** online Steam play.

## Rules

1. **No game code or assets in this repo.** It may go public. The one exception is `overrides/`: full copies of game scripts we must replace, mirroring their `res://` paths, with every change marked `# MALORT`. Keep that folder as small as possible, and prefer hooks.
2. **Host-authoritative.** Mod logic runs on the host and syncs to clients. Local play uses the same code (see docs/multiplayer-and-input.md).
3. **Godot 4.5.2 exactly** for building the pack.

## Paths

- Decompiled game (read-only reference, outside the repo): `C:\Users\eshs2\workspace\malort_party\machine_party_decomp`
- Game install: `C:\Program Files (x86)\Steam\steamapps\common\party project\Machine Party_Windows`
- Tools: `C:\Users\eshs2\workspace\malort_party\tools\` (`godot-4.5.2\`, `gdre\`)
- Game log and saves: `%APPDATA%\Godot\app_userdata\Machine Party\` (`logs\godot.log`)

## Commands

- Build and install: `scripts/deploy.ps1` (`-NoBuild` to reinstall only). Remove: `scripts/uninstall.ps1`.
- Unit tests (no game needed): `<godot> --headless --path mod --script res://tests/test_rules.gd`.
- Game checks, each of which writes a report to `user://` and quits:
  - `"<install>\Machine Party.exe" --headless -- --malort-selftest` checks that the mod loads and every mod script compiles (about 20 s, writes `malort_selftest.json`). Run it after every deploy.
  - `-- --malort-e2e` drives a full local session through the drinking flow (about 3 min, writes `malort_e2e.json`).
  - `-- --malort-minigame-test` plays our minigames with scripted input (about 3 min, writes `malort_minigame_test.json`; without `--headless` it also saves screenshots).
- Online test on one PC: `scripts/net-test.ps1` runs host and guest windows over the game's ENet dev lobby through six scenarios (play, version mismatch, two kinds of drop, reconnect, Firewater) and prints PASS or FAIL. All six take about 14 min; `-Scenario basic` takes about 2.5 min. `-Manual [-Players N]` opens tiled windows for hands-on play.
- In-game testing: launch with `-debug-tools` for a solo online session and an **F1** menu that jumps to any whitelisted minigame.

## Docs (read only when the task needs them)

| Read when you're… | Doc |
|---|---|
| touching session flow, scoring, intermission, autoloads, saves | [docs/architecture.md](docs/architecture.md) |
| building or changing a minigame (ours: `mod/malort/minigames/`) | [docs/minigame-framework.md](docs/minigame-framework.md) |
| doing anything with networking, RPCs or local controllers | [docs/multiplayer-and-input.md](docs/multiplayer-and-input.md) |
| looking for a specific minigame's id, folder or scoring | [docs/minigames.md](docs/minigames.md) |
| working on the loader, build, deploy, override points, roadmap | [docs/modding.md](docs/modding.md) |
