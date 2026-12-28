# Malort-Party

Mod for **Machine Party** (Godot 4.5.2) that adds drinking-game rules and new minigames. It must work in local couch play **and** online Steam play.

## Rules

1. **No game code or assets in this repo.** It may go public. The one exception is `overrides/`: full copies of game scripts we must replace, mirroring their `res://` paths, with every change marked `# MALORT`. Keep that folder as small as possible, and prefer hooks.
2. **Host-authoritative.** Mod logic runs on the host and syncs to clients. Local play uses the same code (see docs/multiplayer-and-input.md).
3. **Godot 4.5.2 exactly** for building the pack.
4. **Never use 0 as "no player".** Local player ids include `-1` (keyboard) and `0` (pad 0). Use a sentinel (`NOBODY`, `NO_ID`).

## Paths

- Decompiled game (read-only reference, outside the repo): `C:\Users\eshs2\workspace\malort_party\machine_party_decomp`
- Game install: `C:\Program Files (x86)\Steam\steamapps\common\party project\Machine Party_Windows`
- Tools: `C:\Users\eshs2\workspace\malort_party\tools\` (`godot-4.5.2\`, `gdre\`)
- Game log and saves: `%APPDATA%\Godot\app_userdata\Machine Party\` (`logs\godot.log`)

## Commands

- Build and install: `scripts/deploy.ps1` (`-NoBuild` to reinstall only). Remove: `scripts/uninstall.ps1`.
- Player download: `scripts/package.ps1` builds `build/MalortParty-<version>.zip` from `installer/` (double-click install and uninstall, plus a READ ME). Bump `MOD_VERSION` first if anything networked changed.
- Verify after every change with the **verify-mod** skill. It covers deploy, then selftest (the only real compile check), unit tests, minigame test, e2e and the online net-test, plus how to read the reports. In short:
  - Launch the game for one check at a time.
  - Run a new online scenario several times before trusting it.
- Adding a minigame: use the **new-minigame** skill.
- Hands-on: `scripts/net-test.ps1 -Manual [-Players N]` opens tiled online windows. Launching with `-debug-tools` gives a solo online session with an **F1** menu that jumps to any minigame.

## Docs (read only when the task needs them)

| Read when you're… | Doc |
|---|---|
| touching session flow, scoring, intermission, autoloads, saves | [docs/architecture.md](docs/architecture.md) |
| building or changing a minigame (ours: `mod/malort/minigames/`) | [docs/minigame-framework.md](docs/minigame-framework.md) |
| doing anything with networking, RPCs or local controllers | [docs/multiplayer-and-input.md](docs/multiplayer-and-input.md) |
| looking for a specific minigame's id, folder or scoring | [docs/minigames.md](docs/minigames.md) |
| working on the loader, build, deploy, override points, roadmap | [docs/modding.md](docs/modding.md) |
