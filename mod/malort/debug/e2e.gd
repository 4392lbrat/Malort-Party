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
	get_parent().drinking.callouts_shown.connect(_on_callouts_shown)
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
	var r: int = _round_index.get(id, 0)
	_round_index[id] = r + 1
	await get_tree().create_timer(2.0).timeout
	if not is_instance_valid(mg):
		return
	var scores: Dictionary = _plan.get(id, [{}])[mini(r, _plan.get(id, [{}]).size() - 1)]
	_note("%s round %d: forcing finish with scores %s" % [Globals.MinigameIdentifier.keys()[id], r + 1, scores])
	for pid in scores:
		if scores[pid] > 0:
			mg.player_scored.emit(pid, scores[pid])
	mg.state_machine.transition_to("Finish")


func _on_callouts_shown(title: String, lines: Array) -> void:
	var texts: Array = lines.map(func(l): return l.text)
	_note("CALLOUTS '%s': %s" % [title, texts])
	_callouts.append({"title": title, "lines": texts, "t": Time.get_ticks_msec()})
	if title == "LAST CALL":
		await get_tree().create_timer(20.0).timeout
		_finish("completed")


func _finish(outcome: String) -> void:
	if _done:
		return
	_done = true
	var all_text := str(_callouts)
	var checks := {
		"two_callout_screens": _callouts.size() == 2,
		"first_has_last_place_and_winner": _callouts.size() > 0 and "last place" in str(_callouts[0]) and "winner" in str(_callouts[0]),
		"wipeout_detected": "nobody scored" in all_text,
		"session_loser_finishes": "FINISH YOUR DRINK" in all_text,
		"names_resolved": "ALICE" in all_text and "BOB" in all_text,
	}
	var passed := outcome == "completed" and not checks.values().has(false)
	var report := {"outcome": outcome, "passed": passed, "checks": checks, "callouts": _callouts, "log": _log}
	var f := FileAccess.open("user://malort_e2e.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	_note("DONE %s passed=%s" % [outcome, passed])
	get_tree().quit.call_deferred()
