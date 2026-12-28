extends "res://minigames/intermission_new/components/intermission_briefing_screen.gd"
## Script extension of the game's briefing screen (installed by malort.gd with take_over_path).
##
## 1. Adds a DRINKING page after the game's own pages (CONTROLS, BRIEFING), drawn by the game's own
##    pager, so the house rules sit on the CRT with everything else instead of over it.
## 2. Fixes a base-game soft-lock: players_ready is filled when the briefing opens, keyed by network
##    id, and nothing removes a player who disconnects while it's up. Their false entry then stops
##    check_all_ready() for good, even after they reconnect (with a new id). The game calls
##    update_player_data_rpc on every disconnect and mid-session (re)join, so resync there.

const DRINKING_HEADER := "DRINKING"

var _malort_minigame: int = -1  # the minigame being briefed (-1 = none yet)


func set_briefing_screen_info(minigame_identifier: Globals.MinigameIdentifier):
	_malort_minigame = minigame_identifier
	await super(minigame_identifier)
	add_drinking_page()


## (Re)builds the DRINKING page from the director. Called after the game fills its pages, and again
## by the director when the host's house rules arrive (a client can get them after the first briefing).
func add_drinking_page() -> void:
	var malort := get_node_or_null("/root/Malort")
	if malort == null or _malort_minigame < 0 or active_pages_headers.is_empty():
		return
	var at := active_pages_headers.find(DRINKING_HEADER)
	if at >= 0:
		active_pages_headers.remove_at(at)
		active_pages_content.remove_at(at)
	var text: String = malort.drinking.briefing_text(_malort_minigame)
	if text != "":
		active_pages_headers.append(DRINKING_HEADER)
		active_pages_content.append(text)
	active_num_of_total_pages = active_pages_content.size()
	active_page_index = clampi(active_page_index, 0, active_num_of_total_pages - 1)
	update_page_number_visuals()
	update_page_content()


func has_drinking_page() -> bool:
	return active_pages_headers.has(DRINKING_HEADER)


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
