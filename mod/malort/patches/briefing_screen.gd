extends "res://minigames/intermission_new/components/intermission_briefing_screen.gd"
## Script extension of the game's briefing screen (installed by malort.gd with take_over_path).
##
## Fixes a base-game soft-lock: players_ready is filled when the briefing opens, keyed by network
## id, and nothing removes a player who disconnects while it's up. Their false entry then stops
## check_all_ready() for good, even after they reconnect (with a new id). The game calls
## update_player_data_rpc on every disconnect and mid-session (re)join, so resync there.

@rpc("any_peer", "call_local", "reliable")
func update_player_data_rpc(player_scores: Dictionary):
	super(player_scores)
	if not multiplayer.is_server() or players_ready.is_empty():
		return  # empty: no briefing in progress (it's rebuilt when the next one opens)
	var present := PlayerManager.player_presences
	for id in players_ready.keys():
		if not present.has(id):
			players_ready.erase(id)
	for id in present:
		if not players_ready.has(id):
			players_ready[id] = false
	# Someone left and everyone still here is ready: start, as the game would have.
	if present.size() >= 2 or Globals.allow_singleplayer:
		check_all_ready()
