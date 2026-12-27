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
- `enet_backend.gd` is used in the editor only.
- `NetworkManager.active_backend.connected_players[peer_id]` holds `id`, `peer_id`, `name`, `customization`, `reconnect_id`, `game_version`, and optionally `debug`.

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
