---
name: verify-mod
description: Deploy the Malort mod and run its checks (selftest, unit tests, minigame test, e2e, online net-test) in the right order, read the reports, and debug failures or flaky runs. Use after any change to mod/ or overrides/, or when a test fails.
---

# Verify the mod

Run from the repo root in the PowerShell tool. Run `.ps1` scripts with `& .\scripts\x.ps1`, because `powershell -File` is blocked by execution policy.
- `$inst` = `C:\Program Files (x86)\Steam\steamapps\common\party project\Machine Party_Windows`
- `$d` = `$env:APPDATA\Godot\app_userdata\Machine Party` (reports, `logs\`)

**Launch the game for one check at a time.** `net-test.ps1` refuses to start while a game window is open, and the other checks share `logs\godot.log`. The unit tests don't launch the game, so they can run alongside one.

## Order

1. **Deploy**: `& .\scripts\deploy.ps1 *> $null` (`-NoBuild` reinstalls only). The build's parse errors for scripts that extend game classes are expected, because the build can't see the game.
2. **Selftest** (about 20 s). This is the gate, and the only real compile check:
   `Start-Process "$inst\Machine Party.exe" -ArgumentList "--headless","--","--malort-selftest" -Wait`
   - Read `$d\malort_selftest.json`. It needs `passed` true, plus empty `scripts_failing_to_compile` and `extensions_not_installed`.
   - On failure: `Select-String "$d\logs\godot.log" -Pattern "SCRIPT ERROR" -Context 0,1`.
   - Typical cause: `:=` inferring from a Variant ("Cannot infer the type"). Give the type explicitly.
   - One broken base script also fails every script that extends it, so fix the first error and rerun.
3. **Unit tests** (no game): `& C:\Users\eshs2\workspace\malort_party\tools\godot-4.5.2\Godot_v4.5.2-stable_win64_console.exe --headless --path mod --script res://tests/test_rules.gd`. It must print `RESULT: PASS`.
4. **Minigame test** (about 10-11 min): `--malort-minigame-test`.
   - Without `--headless` it also saves `$d\malort_shot_*.png`. Read the screenshots after visual changes.
   - Report: `$d\malort_minigame_test.json` (`outcome`, `passed`, `checks`, `log`).
   - After visual or layout changes, also run it with `--malort-players=4` (about 6 min; only the flow is checked) and read the screenshots for crowding.
5. **E2E** (about 3 min, only for drinking-flow or session changes): `--malort-e2e`. Report: `malort_e2e.json`.
   - **Hooks test** (about 3 min, after a game update or a `minigame_rules.gd` change): `--malort-hooks-test` fires each game minigame's events through its own functions and checks every drinking hook. Report: `malort_hooks_test.json` (`failed` lists games, `games.<name>.checks` says why).
6. **Online** (about 20 min for all nine scenarios, so run it in the background): `& .\scripts\net-test.ps1 *>&1 | Out-String`.
   - Capture output with `*>&1`: it prints with `Write-Host`, which `2>&1` misses.
   - `-Scenario basic,firewater` runs a subset.
   - Scenarios and their checks are at the top of `mod/malort/debug/net_test.gd`.

After each launch also count `SCRIPT ERROR` in the log. Reports can pass with runtime script errors present.

## Online failures

- Reports go to `$d\malort_net_test_<host|join|join2>.json` (`checks`, `log`, `facts`) and logs to `$d\logs\net_<role>.log`. **Every run overwrites them**, so copy a failing run's files to the scratchpad before rerunning.
- Run a new or changed scenario about 4 times before trusting it: races show up on only some runs. Loop over separate calls. Passing the same scenario twice in one `-Scenario` call only reports the last result.
  ```powershell
  for ($i=1; $i -le 4; $i++) { $out = & .\scripts\net-test.ps1 -Scenario firewater *>&1 | Out-String
    "run $i pass=$($out -match 'NET TEST: PASS')"; if ($out -notmatch 'NET TEST: PASS') { <copy reports+logs>; break } }
  ```
- If a run times out with no LAST CALL, the round probably ended tied: no callouts means no drinking break, so the harness waits forever. Look at why the bot didn't act.

## Noise you can ignore

- `Node not found: "Game/Minigame/<Name>"`, `Failed to get cached node`, `Invalid packet received` while a round is being torn down.
- `invalid UID ... using text path` warnings.
- RID leaks at exit.
- A crash on quit in windowed runs, after the report is written.
- `print()` output missing from release logs. Only warnings and errors flush, so harnesses log with `push_warning`.

A `Node not found ".../Sync"` **during play** is not noise: a synchronizer started before every peer had built its node (see docs/multiplayer-and-input.md).
