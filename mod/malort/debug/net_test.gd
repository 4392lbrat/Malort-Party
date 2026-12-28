extends Node
## Online test harness (inert unless launched with `-- --malort-net-test=host` or `=join`).
## Uses the game's own developer lobby (res://scenes/debug_lobby/debug_lobby.tscn), which talks
## ENet on 127.0.0.1:25565 instead of Steam, so two game windows on one PC form a real online
## session: separate processes, real RPCs, host authority. scripts/net-test.ps1 launches both.
##
## Plays Steady Pour then Slide the Glass (1 round each) with scripted input on each peer:
##   Steady Pour: the GUEST pours perfectly, the HOST holds forever (spills).
##   Slide the Glass: the HOST slides perfectly, the GUEST never presses.
## So each side wins once and gets a give turn; the guest's gives go through _give_input_rpc.
## Each peer writes user://malort_net_test_<role>.json; the launcher compares the two.
##
## `-- --malort-net-lobby` only opens the developer lobby, for hands-on play (see the launcher).

const TIMEOUT_MS: int = 6 * 60 * 1000
const PLAYERS_EXPECTED: int = 2
const NAMES: Dictionary = {"host": "HOST", "join": "GUEST"}

var role: String = ""  # "host", "join", or "lobby" (hands-on only)

var _menu: Node
var _controller: Node
var _minigame: Node
var _log: Array = []
var _results: Array = []  # {game, id, text}: station labels at Finish, as this peer saw them
var _points: Array = []  # {game, points}: host only
var _callouts: Array = []
var _gives: Array = []  # {giver, remaining}: every give-turn state shown on this peer
var _remote_peak: Dictionary = {}  # game -> highest live value seen for the other player
var _states_seen: Dictionary = {}  # "<game>:<state>" -> true
var _play_started_ms: int = 0
var _briefing_seen_ms: int = 0
var _readied: bool = false
var _start_ms: int
var _connected_ms: int = 0
var _done: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_start_ms = Time.get_ticks_msec()
	var drinking = get_parent().drinking
	drinking.state_shown.connect(_on_drinking_state)
	drinking.give_turn_started.connect(_on_host_give_turn)
	get_tree().node_added.connect(_on_node_added)
	multiplayer.server_disconnected.connect(func() -> void: _note("server disconnected"))
	multiplayer.peer_disconnected.connect(func(id: int) -> void: _note("peer %d disconnected" % id))
	# Let the main menu settle first (changing scene during its intro is crash-prone).
	while not _scene_is("main_menu"):
		await get_tree().process_frame
	await get_tree().create_timer(6.0).timeout
	_note("opening the developer lobby (ENet)")
	# The lobby tiles each window into a screen quarter ("1".."4" launch args), which a saved
	# fullscreen setting would ignore. Windowed for this run only; settings aren't saved.
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		await get_tree().process_frame
	get_tree().change_scene_to_file("res://scenes/debug_lobby/debug_lobby.tscn")
	while not _scene_is("debug_lobby"):
		await get_tree().process_frame
	_menu = get_tree().current_scene
	if role == "lobby":
		return  # hands-on: the game's own "host"/"join" launch args (or the buttons) take over
	await get_tree().create_timer(1.0 if role == "host" else 3.0).timeout
	_menu.debug_lobby_handler.name_entry.text = NAMES[role]
	if role == "host":
		_menu._on_host_button_pressed()
	else:
		_menu._on_join_button_pressed()


func _scene_is(fragment: String) -> bool:
	var s := get_tree().current_scene
	return s != null and s.scene_file_path.contains(fragment)


func _note(msg: String) -> void:
	var line := "%6.1fs [%s] %s" % [(Time.get_ticks_msec() - _start_ms) / 1000.0, role, msg]
	_log.append(line)
	push_warning("[Malort net test] " + line)


# --- Lobby -> session ------------------------------------------------------------------------

func _start_session() -> void:
	var players: Dictionary = NetworkManager.active_backend.connected_players
	_note("all %d players connected: %s; starting" % [players.size(), players.keys()])
	GameManager.custom_game = true
	GameManager.arcade_game = false
	GameManager.custom_shuffled = false
	var playlist: Array[MinigameListResource] = []
	for key in ["SteadyPour", "SlideTheGlass"]:
		playlist.append(MinigameListResource.create(Globals.MinigameIdentifier[key], 1))
	Globals.session_playlist = playlist
	_menu.start_game.rpc()


func _on_node_added(node: Node) -> void:
	if node is Game:
		_controller = node
		_note("game scene loaded (peer id %d)" % multiplayer.get_unique_id())
	elif node is Minigame and node.has_signal("malort_event"):
		_minigame = node
		node.ready.connect(_on_minigame_ready.bind(node), CONNECT_ONE_SHOT)


func _on_minigame_ready(mg: Node) -> void:
	mg.state_machine.state_changed.connect(_on_minigame_state.bind(mg))
	if multiplayer.is_server():
		mg.player_scores_finalized.connect(func(points: Dictionary) -> void:
			_points.append({"game": String(mg.name), "points": points})
			_note("%s points %s" % [mg.name, points]))


func _on_minigame_state(state_name: StringName, mg: Node) -> void:
	_states_seen["%s:%s" % [mg.name, state_name]] = true
	if state_name == &"Play":
		_play_started_ms = Time.get_ticks_msec()
		_note("%s: play (params %s)" % [mg.name, mg.params])
	elif state_name == &"Finish":
		for id in mg.player_ids:
			var l: Label3D = mg._station_labels.get(id)
			_results.append({"game": String(mg.name), "id": id, "text": l.text.replace("\n", " | ") if l else ""})
		_note("%s finished: %s" % [mg.name, _results.slice(-mg.player_ids.size()).map(func(r): return r.text)])


# --- Every frame -------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if _done or role == "lobby" or role == "":
		return
	if Time.get_ticks_msec() - _start_ms > TIMEOUT_MS:
		_finish("timeout")
		return
	if role == "host" and _connected_ms == 0 and _scene_is("debug_lobby") and NetworkManager.active_backend \
			and NetworkManager.active_backend.connected_players.size() >= PLAYERS_EXPECTED:
		_connected_ms = Time.get_ticks_msec()
		get_tree().create_timer(2.0).timeout.connect(_start_session)
	_auto_ready()
	if is_instance_valid(_minigame) and _minigame.playing:
		_drive(_minigame)
		_watch_remote(_minigame)


## Ready up a few seconds after each briefing appears (this peer only, like pressing READY).
func _auto_ready() -> void:
	if not (is_instance_valid(_controller) and _controller.is_node_ready()):
		return
	var briefing = _controller.intermission_manager.screen_briefing
	if briefing.brief_controls_container.visible and not briefing.all_ready:
		var now := Time.get_ticks_msec()
		if _briefing_seen_ms == 0:
			_briefing_seen_ms = now
			_readied = false
		elif now - _briefing_seen_ms > 3000 and not _readied:
			_readied = true
			_note("ready at briefing")
			briefing.set_ready_rpc.rpc(multiplayer.get_unique_id(), true)
	else:
		_briefing_seen_ms = 0


func _drive(mg: Node) -> void:
	var me := multiplayer.get_unique_id()
	if mg.is_done(me):
		return
	var t := (Time.get_ticks_msec() - _play_started_ms) / 1000.0
	var aim := (mg.name == "SteadyPour") == (role == "join")  # guest wins the pour, host the slide
	if mg.name == "SteadyPour":
		if not aim:
			mg.debug_inputs[me] = t > 0.3  # hold until it overflows
		elif t > 0.5:
			var stop_at: float = mg.params.target - mg.params.drip
			mg.debug_inputs[me] = mg._level.get(me, 0.0) < stop_at - 0.004
	elif mg.name == "SlideTheGlass":
		if not aim:
			mg.debug_inputs[me] = false  # never slides
		elif t > 0.5:
			var want: float = (0.95 / mg.params.slick - 0.2) / 0.95
			var power: float = mg._power.get(me, 0.0)
			var holding: bool = mg.debug_inputs.get(me, false)
			mg.debug_inputs[me] = not (holding and power > 0.3 and absf(power - want) < 0.02)


## The other player's live value as streamed to this peer (proves _live_rpc works both ways).
func _watch_remote(mg: Node) -> void:
	for id in mg.player_ids:
		if id == multiplayer.get_unique_id():
			continue
		var v: float = 0.0
		if mg.name == "SteadyPour":
			v = mg._level.get(id, 0.0)
		elif mg.name == "SlideTheGlass":
			v = mg._power.get(id, 0.0)
		_remote_peak[String(mg.name)] = maxf(float(_remote_peak.get(String(mg.name), 0.0)), v)


# --- Drinking ----------------------------------------------------------------------------------

func _on_host_give_turn(giver: int) -> void:
	if giver != multiplayer.get_unique_id():
		return  # a guest's turn: the guest presses, over the network
	for i in 20:
		await get_tree().create_timer(0.3).timeout
		get_parent().drinking._give_input("give")


func _on_drinking_state(state: Dictionary) -> void:
	if state.has("give"):
		_gives.append({"giver_peer": state.give.giver_peer, "remaining": state.give.remaining})
		if state.give.giver_peer == multiplayer.get_unique_id() and not multiplayer.is_server():
			await get_tree().create_timer(0.3).timeout
			_note("my give turn (%d left): sending give" % state.give.remaining)
			get_parent().drinking._give_input_rpc.rpc_id(1, "give")
		return
	if state.has("tally"):
		if state.get("title", "") == "LAST CALL":
			_note("LAST CALL")
			await get_tree().create_timer(8.0 if role == "host" else 4.0).timeout
			_finish("completed")
		return
	var texts: Array = state.get("lines", []).map(func(l): return l.text)
	_callouts.append({"title": state.title, "lines": texts})
	_note("CALLOUT %s: %s" % [state.title, texts])


# --- Report ------------------------------------------------------------------------------------

func _finish(outcome: String) -> void:
	if _done:
		return
	_done = true
	var me := multiplayer.get_unique_id()
	var other_gives := _gives.filter(func(g): return g.giver_peer != me and g.giver_peer > 1)
	var my_gives := _gives.filter(func(g): return g.giver_peer == me)
	var texts := str(_results)
	var checks := {
		"both_games_played": _states_seen.has("SteadyPour:Finish") and _states_seen.has("SlideTheGlass:Finish"),
		"saw_other_player_live": float(_remote_peak.get("SteadyPour", 0.0)) > 0.3,
		"host_spilled_guest_never_slid": "SPILLED!" in texts and "NEVER SLID" in texts,
		"callouts_shown": not _callouts.is_empty(),
	}
	if role == "host":
		var pour: Array = _points.filter(func(p): return p.game == "SteadyPour")
		var slide: Array = _points.filter(func(p): return p.game == "SlideTheGlass")
		checks["guest_won_pour"] = pour.size() == 1 and int(pour[0].points.get(1, -1)) == 0
		checks["host_won_slide"] = slide.size() == 1 and int(slide[0].points.get(1, 0)) == 1
		# Gives are broadcast after each press, so a falling count during the guest's turn means
		# its _give_input_rpc presses reached the host (a timeout assigns them all at once).
		checks["guest_gave_over_network"] = other_gives.size() >= 2 \
			and other_gives.back().remaining < other_gives.front().remaining
	else:
		checks["had_give_turn"] = not my_gives.is_empty()
	var passed := outcome == "completed" and not checks.values().has(false)
	var report := {"role": role, "peer_id": me, "outcome": outcome, "passed": passed, "checks": checks,
		"results": _results, "points": _points, "callouts": _callouts, "gives": _gives,
		"remote_peak": _remote_peak, "log": _log}
	var f := FileAccess.open("user://malort_net_test_%s.json" % role, FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	_note("DONE %s passed=%s" % [outcome, passed])
	if role == "join":
		await get_tree().create_timer(1.0).timeout  # leave first so the host isn't mid-RPC
	get_tree().quit.call_deferred()
