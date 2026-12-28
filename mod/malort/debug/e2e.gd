extends Node
## End-to-end harness for the drinking layer (inert unless launched with `-- --malort-e2e`).
## Drives a real local session headlessly: two fake players, a short custom playlist,
## auto ready-up, and forced round endings with planned scores. Writes user://malort_e2e.json.

const TIMEOUT_MS: int = 4 * 60 * 1000
const PLAYERS: Dictionary = {-1: "ALICE", 0: "BOB"}  # local ids are device ids

var _plan: Dictionary  # MinigameIdentifier -> Array of per-round score dicts
var _round_index: Dictionary = {}
var _controller: Node
var _log: Array = []
var _callouts: Array = []
var _start_ms: int
var _done: bool = false


func _ready() -> void:
	_plan = {
		Globals.MinigameIdentifier.EscalatorPit: [{-1: 2, 0: 0}, {-1: 0, 0: 1}],
		Globals.MinigameIdentifier.DiscoDodge: [{-1: 0, 0: 0}],
	}
	get_parent().drinking.state_shown.connect(_on_state_shown)
	get_parent().drinking.give_turn_started.connect(_on_give_turn)
	get_tree().node_added.connect(_on_node_added)
	_start_ms = Time.get_ticks_msec()
	# Let the main menu settle first (quitting/changing scene during its intro is crash-prone).
	await get_tree().create_timer(12.0).timeout
	_start_local_session()


var _next_heartbeat_ms: int = 0
var _briefing_seen_ms: int = 0


func _process(_delta: float) -> void:
	if _done:
		return
	var now := Time.get_ticks_msec()
	if now - _start_ms > TIMEOUT_MS:
		_finish("timeout")
		return
	if not (is_instance_valid(_controller) and _controller.is_node_ready()):
		return
	var im = _controller.intermission_manager
	# The briefing (ready-up) screen appears in SessionIntro for the first minigame and in
	# MinigameBrief afterwards, so react to the screen itself rather than the state.
	var briefing = im.screen_briefing
	if briefing.brief_controls_container.visible and not briefing.all_ready:
		if _briefing_seen_ms == 0:
			_briefing_seen_ms = now
		elif now - _briefing_seen_ms > 3000:
			_rules_page_seen = _rules_page_seen or briefing.has_drinking_page()
			for id in PLAYERS:
				briefing.set_ready_rpc(id, true)
			_note("all players readied (state=%s)" % _controller.state_machine.current_state.name)
			_briefing_seen_ms = 0
	else:
		_briefing_seen_ms = 0
	if now >= _next_heartbeat_ms:
		_next_heartbeat_ms = now + 10000
		_note("heartbeat: state=%s paused=%s icons=%d briefing_visible=%s minigame=%s" % [
			_controller.state_machine.current_state.name, get_tree().paused,
			im.picker.active_icons.size(), im.screen_briefing.brief_controls_container.visible,
			_controller.minigame.name if is_instance_valid(_controller.minigame) else "none"])


func _note(msg: String) -> void:
	var line := "%6.1fs %s" % [(Time.get_ticks_msec() - _start_ms) / 1000.0, msg]
	_log.append(line)
	# push_warning, not print: release builds only flush the log file on warnings/errors.
	push_warning("[Malort e2e] " + line)


func _start_local_session() -> void:
	_note("starting local session")
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	GameManager.custom_game = true
	GameManager.arcade_game = false
	GameManager.custom_shuffled = false
	GameManager.local_game = true
	Globals.skipping_intro_cutscene = true
	var playlist: Array[MinigameListResource] = []
	for id in _plan:
		playlist.append(MinigameListResource.create(id, _plan[id].size()))
	Globals.session_playlist = playlist

	PlayerManager.player_presences.clear()
	for id in PLAYERS:
		var p := PlayerPresence.new()
		p.local = true
		p.local_main = id == -1
		p.device_id = id
		p.network_id = id
		p.network_name = PLAYERS[id]
		p.customization = ["", "none", "blue"]
		p.set_local()
		PlayerManager.player_presences[id] = p
	get_tree().change_scene_to_file("res://scenes/local_game/local_game.tscn")


func _on_node_added(node: Node) -> void:
	if node is LocalGame:
		_controller = node
		node.ready.connect(func() -> void:
			node.state_machine.state_changed.connect(_on_session_state), CONNECT_ONE_SHOT)
	elif node is Minigame:
		node.ready.connect(func() -> void:
			node.state_machine.state_changed.connect(_on_minigame_state.bind(node)), CONNECT_ONE_SHOT)


func _on_session_state(state_name: StringName) -> void:
	_note("session -> %s" % state_name)


func _on_minigame_state(state_name: StringName, mg: Node) -> void:
	if state_name != &"Play":
		return
	var id = Globals.current_minigame_identifier
	if id == Globals.MinigameIdentifier.EscalatorPit and not _abandoned:
		_abandon_round(mg, id)
		return
	var r: int = _round_index.get(id, 0)
	_round_index[id] = r + 1
	await get_tree().create_timer(2.0).timeout
	if not is_instance_valid(mg):
		return
	var scores: Dictionary = _plan.get(id, [{}])[mini(r, _plan.get(id, [{}]).size() - 1)]
	if id == Globals.MinigameIdentifier.EscalatorPit and r == 0:
		_fire_wrong_way_events(mg)
	_note("%s round %d: forcing finish with scores %s" % [Globals.MinigameIdentifier.keys()[id], r + 1, scores])
	for pid in scores:
		if scores[pid] > 0:
			mg.player_scored.emit(pid, scores[pid])
	mg.state_machine.transition_to("Finish")


var _abandoned: bool = false


## Issue #11: leave a round without reaching MinigameEnd (as an F1 jump does) after planting a
## drink event and Burn Recycle-style penalties. Neither may reach the next callout.
func _abandon_round(mg: Node, id: int) -> void:
	_abandoned = true
	await get_tree().create_timer(2.0).timeout
	if not is_instance_valid(mg):
		return
	var drinking = get_parent().drinking
	drinking.record_event(-1, 3, "stale event")
	drinking._minigame_rules._penalties[-1] = 9
	_note("abandoning %s round 1 with a stale event; reloading it" % Globals.MinigameIdentifier.keys()[id])
	_controller.load_minigame(id, false, _plan[id].size())


## Exercises the minigame-rule hooks through real player nodes (nothing in the game listens
## to these two signals): BOB is shredded, ALICE reaches the top first.
func _fire_wrong_way_events(mg: Node) -> void:
	var fired := 0
	for node in mg.find_children("*", "", true, false):
		var script: Script = node.get_script()
		if script == null or script.get_global_name() != &"EscalatorPitPlayer" or node.player_presence == null:
			continue
		match node.player_presence.network_id:
			0:
				node.dead.emit(12345)  # the game emits the local peer id here; the hook ignores it
				fired += 1
			-1:
				node.top_reached.emit()
				fired += 1
	_note("fired %d Wrong Way events" % fired)


var _give_states: int = 0
var _rules_page_seen: bool = false


func _on_state_shown(state: Dictionary) -> void:
	if state.has("give"):
		_give_states += 1
		return  # the picker re-broadcasts every second; don't log each one
	var texts: Array = state.get("lines", []).map(func(l): return l.text)
	var tab: Array = state.get("tally", []).map(func(r): return "%s %d(+%d) fin%d" % [r.name, r.sips, r.delta, r.finishes])
	_note("OVERLAY '%s': %s %s" % [state.title, texts, ("TAB " + str(tab)) if not tab.is_empty() else ""])
	if tab.is_empty():
		_callouts.append({"title": state.title, "lines": texts})
	elif state.title == "LAST CALL":
		await get_tree().create_timer(15.0).timeout
		_finish("completed")


## Give one sip by "pressing" the button, then let the timer hand out the rest (tests both paths).
func _on_give_turn(giver_id: int) -> void:
	_note("give turn for %s" % PLAYERS.get(giver_id, giver_id))
	await get_tree().create_timer(1.5).timeout
	get_parent().drinking._give_input("give")


func _finish(outcome: String) -> void:
	if _done:
		return
	_done = true
	var all_text := str(_callouts)
	var tab: Dictionary = {}
	for row in get_parent().drinking.tally_rows():
		tab[row.name] = row
	var checks := {
		"two_callout_screens": _callouts.size() == 2,
		"first_has_last_place_and_winner": _callouts.size() > 0 and "last place" in str(_callouts[0]) and "winner" in str(_callouts[0]),
		"wipeout_detected": "nobody scored" in all_text,
		"session_loser_finishes": "FINISH YOUR DRINK" in all_text,
		"give_picker_shown": _give_states > 0,
		"rules_page_on_briefing": _rules_page_seen,
		"abandoned_round_dropped": _abandoned and not "stale" in all_text and not "wrong sorts" in all_text,
		"minigame_rules_hooked": _callouts.size() > 0 and "shredded" in str(_callouts[0]) and "first to the top" in str(_callouts[0]),
		# BOB: shredded 1 + blank 1 + last 2 + ALICE's 3 gives (winner 2 + first to the top 1).
		"tab_bob_7_sips_1_finish": tab.has("BOB") and tab.BOB.sips == 7 and tab.BOB.finishes == 1,
		"tab_alice_2_sips": tab.has("ALICE") and tab.ALICE.sips == 2,
	}
	var passed := outcome == "completed" and not checks.values().has(false)
	var report := {"outcome": outcome, "passed": passed, "checks": checks, "tab": tab, "callouts": _callouts, "log": _log}
	var f := FileAccess.open("user://malort_e2e.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	_note("DONE %s passed=%s" % [outcome, passed])
	get_tree().quit.call_deferred()
