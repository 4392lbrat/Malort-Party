# Multiplayer and input

## Model

- Host-authoritative: peer `1` runs all game logic. Max 4 players (`NetworkManager.MAX_PLAYERS`).
- Uses Godot's high-level multiplayer (`@rpc`, `MultiplayerSpawner`, `MultiplayerSynchronizer`). RPCs resolve by node path and method name, so **every peer must run the same mod build**.
- Common patterns:
  - `@rpc("authority", "call_local", "reliable")`: host → everyone, e.g. `StateMachine.transition_to_rpc`, `Game.receive_scores_rpc`.
  - `@rpc("any_peer", "call_local", "reliable")`: broadcasts the host sends (sounds, kills, visuals).
  - `@rpc("any_peer", "call_remote")` + `rpc_id(1, …)`: client → host requests.
  - Host-only code is gated with `multiplayer.is_server()`.

## Backends (`modules/multiplayer/backends/`)

- `steam_backend.gd` is used in release builds: friends-only Steam lobbies via GodotSteam and `SteamMultiplayerPeer`.
- `enet_backend.gd` talks ENet on `127.0.0.1:25565`. `NetworkManager._ready` only picks it in the editor, but the shipped developer lobby (below) selects it in release builds too.
- `NetworkManager.active_backend.connected_players[peer_id]` holds `id`, `peer_id`, `name`, `customization`, `reconnect_id`, `game_version`, and optionally `debug`. Under Steam `id` is the SteamID; under ENet it's the network id. On a reconnect, `reconnect_id` is the network id the player is returning as, so the drinking director (`_stable_key`) hands the new id that id's tab row under both backends.

## Testing online on one PC

The pack ships the developers' own harness, `res://scenes/debug_lobby/debug_lobby.tscn` (script `modules/multiplayer_lobby/multiplayer_menu.gd`):
- Its `_ready` switches to the ENet backend.
- Its HOST/JOIN buttons map to `_on_host_button_pressed()` and `_on_join_button_pressed()`. On the host, START calls `start_game.rpc()`.
- Plain engine args (before `--`) drive it: `1`..`4` resize the window into a screen quarter and name the player P1..P4, and `host`/`join` press the buttons.

Bootstrap never opens this scene in release builds, so `--malort-net-test=host|join` and `--malort-net-lobby` (`mod/malort/debug/net_test.gd`) switch to it from the main menu. They also force windowed mode, because a saved fullscreen setting ignores the tiling. `scripts/net-test.ps1` launches the windows, and each window gets its own `--log-file`.

`net-test.ps1` runs these scenarios (`-Scenario` picks some; each is described at the top of `net_test.gd`):

| Scenario | What it proves |
|---|---|
| `basic` | Both bar minigames, `_live_rpc` both ways, Slide the Glass's next throw after a tie (`_throw_rpc`) and the barkeep's verdict on both peers, a client's give turn, picker grid and landing identical on both peers |
| `mismatch` | A guest with a different `game_version` is refused (`VersionMismatch`) |
| `drop-play` | The guest quits mid-pour; the host finishes the round and the session alone |
| `drop-give` | The guest quits during its own give turn; the turn ends at once and its tab row stays |
| `reconnect` | The guest leaves and a new process rejoins as it; the score, the drink tab and `_config_rpc` follow |
| `firewater` | Arena movement syncs both ways; a guest's throw is resolved by the host and seen by both |
| `roulette` | Both peers play the same shuffle from the host's params; picks stream both ways; each peer shows only its own first-person view |
| `bootlegging` | Phases from the host reach both peers; a host shove is applied by the guest's own peer; the guest braces a second shove from what it sees, and the host bounces into the light (the kill is the guest's); the host spots movement under the light from synced positions; pickups, the shot and the escape show on both |
| `mash` | Every peer moves the floats from the clock (nothing sent), so the other player, standing still on a float, must be on one of this peer's own floats; a host shove is applied by the guest's own peer, which swims back and climbs out; after the first surge (the mash rises on both) the guest shoves the host in, who waits out the clock and is fished out (moved by its own peer), then shoves it in again: out of lives (the guest's kill, 2-0); both peers see the lives drop |

Gotcha for code-built `MultiplayerSynchronizer`s (our arena players): one that starts before every peer has built its node can reach a peer where that path doesn't exist yet. Godot then never resolves the path there, so that player never syncs, with only a one-off "Node not found …/Sync" error. `arena_player.gd` adds its synchronizer in `start_sync()`, called when the host's round params arrive.

Mid-session joins are only accepted as **reconnects** (matched by name under ENet, by SteamID under Steam), and only while the briefing is up (`Game.can_check_for_connect_requests`). A brand-new player can't join a session in progress. Base-game bug, patched by `patches/briefing_screen.gd`: the briefing's `players_ready` kept the id of anyone who left while it was up, so nobody else could ever be all ready. A (re)join also resets everyone's READY. Not covered here: Steam lobbies, invites, `SteamMultiplayerPeer` and real latency. Those still need two machines.

## Version gate

The host refuses a joining client whose `game_version` differs from its own `Globals.game_version` (`RefuseReason.VersionMismatch`). The mod appends `+malort.<version>`, so modded and vanilla players can't mix, and mismatched mod versions are refused cleanly.

## Join and reconnect

`Game` supports mid-session joins (the client is sent straight to `MinigameBrief`) and reconnects (`reconnect_id` restores the score from `disconnected_scores_by_id`). Any mod state must be re-sent to joining and reconnecting peers. The pattern to copy is `request_score_state_rpc` → `update_score_state_rpc`.

## Local play

- `local_lobby` sets `OfflineMultiplayerPeer`, so the local machine is the server and `.rpc()` calls run locally.
- `PlayerPresence.network_id` equals `device_id` in local play, so score dicts are keyed by device id.
- `LocalGame` replaces `Game`, and `GameManager.local_game` is true. Only `Game` emits `GameManager.online_game_loaded(self)`. `local_game_loaded` is declared but **never emitted**. To catch both controllers, watch `get_tree().node_added`.
- Input comes from the `multiplayer_input` addon: `DynamicInput.is_action_pressed(device_id, action)`.

## PlayerPresence (`modules/player_presence/player_presence.gd`)

One per player, under `PlayerManager.player_presences[id]`. Fields: `network_id`, `network_name`, `device_id`, `customization`, `active`, `local`, `debug_player`.
