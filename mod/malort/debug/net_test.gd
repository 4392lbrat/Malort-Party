extends Node
## Online test harness (inert unless launched with `-- --malort-net-test=host` or `=join`).
## Uses the game's own developer lobby (res://scenes/debug_lobby/debug_lobby.tscn), which talks
## ENet on 127.0.0.1:25565 instead of Steam, so two game windows on one PC form a real online
## session: separate processes, real RPCs, host authority. scripts/net-test.ps1 launches them.
##
## `--malort-net-scenario=<name>` (default basic):
##   basic      Steady Pour then Slide the Glass. The guest wins the pour, the host the slide, so
##              each gets a give turn (the guest's over _give_input_rpc). Also records the picker.
##              The slide's first throw nobody takes (all tied: again); then the barkeep shoots
##              the guest, who never slides.
##   mismatch   the guest joins with a different game_version and must be refused.
##   drop-play  the guest quits mid-pour; the host must finish the round and the session alone.
##   drop-give  the guest quits during its own give turn; the turn must end at once.
##   reconnect  the guest quits at the second briefing, and a second guest process
##              (`--malort-net-phase=2`) rejoins under the same name. Its score and drink tab
##              must carry over, and it must get the drinking config again.
##   firewater  one round of the arena game: the host runs about, then steps up and pushes the guest
##              (whose own peer must apply the knockback); the guest fetches an item and throws it at
##              the host until it hits. Each peer must see the other move and the throw.
##   roulette   one round of Shot Roulette, each peer playing the shuffle from the host's params: the
##              host follows the water and locks in first, the guest picks a Malort and dies of it. Each
##              peer must see the other's pick move, the guest's death, and only its own view.
##   bootlegging one round of the stop-and-go run: the host steps up behind the guest and shoves it
##              while the fed's back is turned (the guest's own peer applies the knockback). At the first
##              warning it steps up behind the guest again and shoves once the light is on: the guest
##              braces when it sees the wind-up, so the host bounces back into the light, is shot, and
##              the kill is the guest's. The guest only moves while the fed looks away, from its own copy
##              of the phases, grabs whiskey and reaches the truck. Each peer must see the other move,
##              the bounce, the shot and the escape.
##   mash       one round of Mash Tun: the host steps onto the guest's float and shoves it in (the
##              guest's own peer applies the knockback; a life); the guest swims back and climbs out,
##              waits for the first surge, then does the same to the host (a life), who stays in till
##              time runs out (another; fished out: the host's own peer moves it). The guest shoves it
##              in again: out of lives (the guest's kill, 2-0). Both peers must see the lives drop.
##              Whenever the other player stands still on a float, its synced position must be on
##              one of this peer's own floats (they're moved from the clock, not sent).
## Each process writes user://malort_net_test_<role>[2].json; the launcher checks and compares them.
##
## `-- --malort-net-lobby` only opens the developer lobby, for hands-on play.

const TIMEOUT_MS: int = 6 * 60 * 1000
const NAMES: Dictionary = {"host": "HOST", "join": "GUEST"}
const PLAYLISTS: Dictionary = {
	"basic": [["SteadyPour", 1], ["SlideTheGlass", 1]],
	"drop-play": [["SteadyPour", 1], ["SlideTheGlass", 1]],
	"drop-give": [["SteadyPour", 1], ["SlideTheGlass", 1]],
	"reconnect": [["SteadyPour", 2], ["SlideTheGlass", 1]],
	"firewater": [["Firewater", 1]],
	"roulette": [["ShotRoulette", 1]],
	"bootlegging": [["Bootlegging", 1]],
	"mash": [["MashTun", 1]],
}
const REFUSE_VERSION_MISMATCH: int = 1  # NetworkManager.RefuseReason.VersionMismatch
const ArenaBot = preload("res://malort/debug/arena_bot.gd")

var role: String = ""  # "host", "join", or "lobby" (hands-on only)
var scenario: String = "basic"
var phase: int = 1

var _menu: Node
var _controller: Node
var _picker: Node
var _minigame: Node
var _log: Array = []
var _results: Array = []  # {game, round, id, text}: station labels at Finish, as this peer saw them
var _points: Array = []  # {game, round, points}: host only
var _callouts: Array = []
var _tabs: Array = []  # {title, rows}: every drink tab shown on this peer
var _gives: Array = []  # {giver_peer, remaining, ms}: every give-turn state shown on this peer
var _picks: Array = []  # {next, landed, icons}: the picker at each briefing
var _remote_peak: Dictionary = {}  # game -> highest live value seen for the other player
var _remote_start: Dictionary = {}  # arena games: player id -> where this peer first saw them
var _bot: RefCounted  # arena games, guest: fetches items and throws them at the host
var _states_seen: Dictionary = {}  # "<game>:<state>" -> true
var _facts: Dictionary = {}  # scenario observations for the checks
var _play_started_ms: int = 0
var _briefing_seen_ms: int = 0
var _last_ready_ms: int = 0
var _start_ms: int
var _host_started: bool = false
var _dropping: bool = false
var _done: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_start_ms = Time.get_ticks_msec()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--malort-net-scenario="):
			scenario = arg.trim_prefix("--malort-net-scenario=")
		elif arg.begins_with("--malort-net-phase="):
			phase = int(arg.trim_prefix("--malort-net-phase="))
	var drinking = get_parent().drinking
	drinking.state_shown.connect(_on_drinking_state)
	drinking.give_turn_started.connect(_on_host_give_turn)
	get_tree().node_added.connect(_on_node_added)
	multiplayer.server_disconnected.connect(func() -> void: _note("server disconnected"))
	multiplayer.peer_connected.connect(func(id: int) -> void:
		_facts["peer_connects"] = int(_facts.get("peer_connects", 0)) + 1
		_note("peer %d connected" % id))
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	NetworkManager.join_refused.connect(func(_id: int, reason: int) -> void:
		_facts["refused_reason"] = reason
		_note("join refused, reason %d" % reason)
		if role == "join" and scenario == "mismatch":
			_finish("completed"))
	# Let the main menu settle first (changing scene during its intro is crash-prone).
	while not _scene_is("main_menu"):
		await get_tree().process_frame
	await get_tree().create_timer(6.0).timeout
	_note("opening the developer lobby (ENet), scenario %s, phase %d" % [scenario, phase])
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
		if scenario == "mismatch":
			get_tree().create_timer(40.0).timeout.connect(_finish.bind("completed"))
	else:
		if scenario == "mismatch":
			Globals.game_version += "-mismatch"
			_note("joining as %s" % Globals.game_version)
			get_tree().create_timer(30.0).timeout.connect(_finish.bind("completed"))
		_menu._on_join_button_pressed()


func _scene_is(fragment: String) -> bool:
	var s := get_tree().current_scene
	return s != null and s.scene_file_path.contains(fragment)


func _note(msg: String) -> void:
	var line := "%6.1fs [%s%s] %s" % [(Time.get_ticks_msec() - _start_ms) / 1000.0, role,
		"" if phase == 1 else str(phase), msg]
	_log.append(line)
	push_warning("[Malort net test] " + line)


func _me() -> int:
	return multiplayer.get_unique_id()


# --- Lobby -> session ------------------------------------------------------------------------

func _start_session() -> void:
	var players: Dictionary = NetworkManager.active_backend.connected_players
	_note("all %d players connected: %s; starting" % [players.size(), players.keys()])
	GameManager.custom_game = true
	GameManager.arcade_game = false
	GameManager.custom_shuffled = false
	var playlist: Array[MinigameListResource] = []
	for entry in PLAYLISTS[scenario]:
		playlist.append(MinigameListResource.create(Globals.MinigameIdentifier[entry[0]], entry[1]))
	Globals.session_playlist = playlist
	_menu.start_game.rpc()


func _on_node_added(node: Node) -> void:
	if node is Game:
		_controller = node
		_note("game scene loaded (peer id %d)" % _me())
	elif node.has_method("setup_icons_from_data_rpc"):  # the picker (no class check: we replace its script)
		_picker = node
	elif node is Minigame and node.has_signal("malort_event"):
		_note("minigame node added: %s" % node.name)
		_minigame = node
		node.ready.connect(_on_minigame_ready.bind(node), CONNECT_ONE_SHOT)


func _on_minigame_ready(mg: Node) -> void:
	mg.state_machine.state_changed.connect(_on_minigame_state.bind(mg))
	if multiplayer.is_server() and mg.has_signal("item_landed"):
		mg.item_landed.connect(func(kind: String, _at: Vector3, hit_id: int, thrower: int) -> void:
			_note("%s thrown by %d hit %d" % [kind, thrower, hit_id])
			if thrower != 1 and hit_id == 1 and not _facts.has("guest_hit_host"):
				_facts["guest_hit_host"] = thrower  # the kill waits for the push, see _drive_arena
		)
	if mg.has_signal("item_thrown"):  # every peer runs the throw
		mg.item_thrown.connect(func(_kind: String, _by: int) -> void: _facts["saw_throw"] = true)
	if mg.has_signal("drank"):  # every peer plays the reveal
		mg.drank.connect(func(id: int, malort: bool) -> void:
			if malort:
				_facts["downed:%d" % id] = true
			_note("ShotRoulette: %d downed the %s" % [id, "Malort" if malort else "water"]))
	if mg.has_signal("shot_by_fed"):  # every peer plays the shot, the escape and the phases
		mg.shot_by_fed.connect(func(id: int) -> void:
			_facts["fed_shot:%d" % id] = true
			_note("Bootlegging: the fed shot %d" % id))
		mg.escaped.connect(func(id: int, points: int) -> void:
			_facts["escaped:%d" % id] = points
			_facts["bottles:%d" % id] = int(mg.carried.get(id, 0))
			_note("Bootlegging: %d reached the truck for %d" % [id, points]))
		mg.phase_changed.connect(func(p: int) -> void: _facts["phase:%d" % p] = true)
		mg.shove_started.connect(func(id: int) -> void:
			if id != _me() and mg.phase == mg.FREEZE and not _facts.has("brace_at"):
				_facts["brace_at"] = Time.get_ticks_msec() + 120)  # the guest sees it coming: brace
		mg.shove_landed.connect(func(pusher: int, _hits: Array, braced_by: int) -> void:
			if braced_by != mg.NOBODY:
				_facts["bounced:%d" % pusher] = braced_by
				_note("Bootlegging: %d's shove bounced off %d" % [pusher, braced_by]))
		if multiplayer.is_server():
			mg.malort_event.connect(func(id: int, _units: int, reason: String, _give: bool) -> void:
				_facts["event:%s:%d" % [reason, id]] = true)
	if mg.has_signal("went_in"):  # Mash Tun
		mg.shove_landed.connect(func(pusher: int, hits: Array) -> void:
			for h in hits:
				_facts["shoved:%d:%d" % [pusher, h]] = true
			_note("MashTun: %d's shove hit %s" % [pusher, hits]))
		mg.surged.connect(func(index: int) -> void:
			_facts["surges"] = index + 1
			get_tree().create_timer(mg.WARN_S + mg.RISE_S + 0.3).timeout.connect(func() -> void:
				if is_instance_valid(mg) and index == 0:
					_facts["level_after_surge"] = mg.level))
		if multiplayer.is_server():
			mg.went_in.connect(func(id: int, by: int) -> void:
				_facts["in:%d:by:%d" % [id, by]] = true
				_note("MashTun: %d went in (shoved by %d)" % [id, by]))
			mg.climbed_out.connect(func(id: int) -> void:
				_facts["out:%d" % id] = true
				_note("MashTun: %d climbed out" % id))
			mg.fished_out.connect(func(id: int) -> void:
				_facts["fished:%d" % id] = true
				_note("MashTun: %d fished out" % id))
			mg.malort_event.connect(func(id: int, _units: int, reason: String, _give: bool) -> void:
				_facts["event:%s:%d" % [reason, id]] = true)
	if mg.has_signal("judged"):  # Slide the Glass, on every peer
		mg.judged.connect(func(n: int, shot: Array, tie: bool) -> void:
			_facts["judged:%d" % n] = "tie" if tie else ",".join(shot.map(func(id): return str(id)))
			_note("SlideTheGlass throw %d: %s" % [n, _facts["judged:%d" % n]]))
	if mg.has_signal("bartender_shot"):
		mg.bartender_shot.connect(func(id: int) -> void:
			_facts["shot:%s:%d" % [mg.name, id]] = true
			_note("%s: %d was shot" % [mg.name, id]))
	if multiplayer.is_server():
		mg.player_scores_finalized.connect(func(points: Dictionary) -> void:
			_points.append({"game": String(mg.name), "round": mg.round_number, "points": points})
			_note("%s round %d points %s" % [mg.name, mg.round_number, points]))


func _on_minigame_state(state_name: StringName, mg: Node) -> void:
	_states_seen["%s:%s" % [mg.name, state_name]] = true
	if state_name == &"Play":
		_play_started_ms = Time.get_ticks_msec()
		_note("%s round %d: play (params %s)" % [mg.name, mg.round_number, mg.params])
		if mg.name == "ShotRoulette":  # first-person views: this peer's own player only
			var grid: Node = mg._views.get_child(0) if mg._views else null
			_facts["views"] = grid.get_child_count() if grid else 0
		for id in mg.player_ids:
			if id != 1:
				_facts["guest"] = id
		if role == "join" and scenario == "drop-play" and mg.name == "SteadyPour":
			get_tree().create_timer(1.0).timeout.connect(_drop.bind("mid-pour"))
	elif state_name == &"Finish" and "_station_labels" in mg:
		var seen: Array = []
		for id in mg.player_ids:
			var l: Label3D = mg._station_labels.get(id)
			var text := l.text.replace("\n", " | ") if l else ""
			seen.append(text)
			_results.append({"game": String(mg.name), "round": mg.round_number, "id": id, "text": text})
		_note("%s round %d finished: %s" % [mg.name, mg.round_number, seen])


func _on_peer_disconnected(id: int) -> void:
	_note("peer %d disconnected" % id)
	_facts["disconnect_ms"] = Time.get_ticks_msec()
	_facts["disconnected_during"] = _minigame.name + ":" + String(_minigame.state_machine.current_state.name) \
		if is_instance_valid(_minigame) and _minigame.state_machine.get("current_state") else "intermission"
	if role == "host" and scenario == "mismatch":
		get_tree().create_timer(2.0).timeout.connect(_finish.bind("completed"))


# --- Every frame -------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if _done or role == "lobby" or role == "" or _dropping:
		return
	if Time.get_ticks_msec() - _start_ms > TIMEOUT_MS:
		_finish("timeout")
		return
	if role == "host" and not _host_started and scenario != "mismatch" and _scene_is("debug_lobby") \
			and NetworkManager.active_backend and NetworkManager.active_backend.connected_players.size() >= 2:
		_host_started = true
		get_tree().create_timer(2.0).timeout.connect(_start_session)
	_at_briefing()
	if is_instance_valid(_minigame) and _minigame.playing:
		_drive(_minigame)
		_watch_remote(_minigame)


## At each briefing: record the picker, then press READY a few seconds later (this peer only).
func _at_briefing() -> void:
	if not (is_instance_valid(_controller) and _controller.is_node_ready()):
		return
	var briefing = _controller.intermission_manager.screen_briefing
	if not (briefing.brief_controls_container.visible and not briefing.all_ready):
		_briefing_seen_ms = 0
		return
	var now := Time.get_ticks_msec()
	if _briefing_seen_ms == 0:
		_briefing_seen_ms = now
		_last_ready_ms = 0
		_record_pick()
		if role == "join" and scenario == "reconnect" and phase == 1 and _next_is("SlideTheGlass"):
			_drop("briefing for the second game")
		return
	if _controller.intermission_manager.screen_briefing.has_drinking_page():
		_facts["saw_rules_page"] = true
	if now - _briefing_seen_ms < 3000 or now - _last_ready_ms < 3000:
		return
	if role == "host" and scenario == "reconnect" and _next_is("SlideTheGlass") \
			and PlayerManager.player_presences.size() < 2 and now - _briefing_seen_ms < 150000:
		return  # wait for the guest to come back (the game only admits rejoins at the briefing)
	# Press READY whenever this player isn't ready: a (re)join resets everyone, as players would see.
	if briefing.players_ready.get(_me(), false):
		return
	_last_ready_ms = now
	_note("ready at briefing (%d players)" % PlayerManager.player_presences.size())
	briefing.set_ready_rpc.rpc(_me(), true)


func _session_rules_pending() -> bool:
	return get_parent().drinking._session_intensity != ""


func _next_is(key: String) -> bool:
	return int(_controller.session_next_minigame_identifier) == int(Globals.MinigameIdentifier[key])


func _record_pick() -> void:
	if not is_instance_valid(_picker):
		return
	var icons: Array = []
	var landed: int = -1
	for icon in _picker.active_icons:
		if is_instance_valid(icon):
			icons.append(int(icon.minigame_identifier))
			if icon.z_index == 2:
				landed = int(icon.minigame_identifier)
	var next := int(_controller.session_next_minigame_identifier)
	_picks.append({"next": next, "landed": landed, "icons": icons})
	_note("picker: next %s, landed on %s, %d icons" % [next, landed, icons.size()])


## Who aims for a perfect result. Everyone else spills (pour) or never slides.
func _aims(mg: Node) -> bool:
	var guest := role == "join"
	if scenario == "reconnect":
		if mg.name == "SteadyPour":
			return guest == (mg.round_number == 1)  # guest wins round 1, host round 2
		return guest
	return guest == (mg.name == "SteadyPour")  # guest wins the pour, host the slide


func _drive(mg: Node) -> void:
	var me := _me()
	if mg.name == "Firewater":
		_drive_arena(mg)
		return
	if mg.name == "Bootlegging":
		_drive_bootleg(mg, me)
		return
	if mg.name == "MashTun":
		_drive_mash(mg, me)
		return
	if mg.is_done(me) or not me in mg.player_ids:
		return
	if mg.name == "ShotRoulette":
		_drive_roulette(mg, me)
		return
	var t := (Time.get_ticks_msec() - _play_started_ms) / 1000.0
	var aim := _aims(mg)
	if mg.name == "SteadyPour":
		if not aim:
			mg.debug_inputs[me] = t > 0.3  # hold until it overflows
		elif t > 0.5:
			var stop_at: float = mg.params.target - mg.params.drip
			mg.debug_inputs[me] = mg._level.get(me, 0.0) < stop_at - 0.03
	elif mg.name == "SlideTheGlass":
		if scenario == "basic" and mg.throw_number == 1:
			mg.debug_inputs[me] = false  # nobody slides: all tied, so they slide again
		elif not aim:
			mg.debug_inputs[me] = false
		elif t > 0.5:
			var want: float = (0.95 / mg.params.slick - 0.2) / 0.95
			mg.debug_inputs[me] = mg._power.get(me, 0.0) < want - 0.04  # power only climbs


## Shot Roulette, from this peer's own copy of the shuffle: the host follows the water and locks in
## first, the guest goes for the cup after it (a Malort). A pick that starts on its target takes a detour
## first, so the other peer always sees it move.
func _drive_roulette(mg: Node, me: int) -> void:
	if not mg.picking():
		return
	var n: int = mg.params.cups
	var target: int = mg.safe_slot() if role == "host" else (mg.safe_slot() + 1) % n
	if not _facts.has("pick_ms"):
		_facts["pick_ms"] = Time.get_ticks_msec()
		mg.debug_cursor[me] = target if target != mg._cursor.get(me) else (target + 1) % n
	var t := (Time.get_ticks_msec() - int(_facts.pick_ms)) / 1000.0
	if t > 0.8:
		mg.debug_cursor[me] = target
	var lock_at := 1.4 if role == "host" else 2.4
	mg.debug_inputs[me] = t > lock_at and mg._cursor.get(me) == target


## Firewater: the host runs a lap and stops; the guest fetches the nearest item, walks up to the
## host and throws it until one hits (the host then kills the host player, see _on_minigame_ready).
func _drive_arena(mg: Node) -> void:
	var me := _me()
	if not mg.is_alive(me):
		return
	var t := (Time.get_ticks_msec() - _play_started_ms) / 1000.0
	if role == "host":
		var run := Vector2(0, 1) if t < 1.2 else (Vector2(1, 0) if t < 2.4 else Vector2.ZERO)
		mg.debug_inputs[me] = {"move": run}
		if t > 3.0 and not _facts.has("pushed_guest"):
			_try_push_guest(mg, me)
		# A hit kills the host only once the push is in and the guest has had a second to feel it
		# (a quick first throw would otherwise end the round before any push).
		var pushed_ms: int = _facts.get("pushed_guest", 0)
		if _facts.has("guest_hit_host") and ((pushed_ms > 0 and Time.get_ticks_msec() - pushed_ms > 1000) or t > 20.0):
			mg.kill(me, int(_facts.guest_hit_host), "test")
			return
		if t > 45.0 and not mg.round_over:  # the guest never hit: end it (the checks then fail) rather than time out
			for id in mg.alive_ids():
				if id != me:
					mg.kill(id, me, "test")
		return
	if _bot == null:
		_bot = ArenaBot.new(me, 1)
	mg.debug_inputs[me] = _bot.think(mg, get_process_delta_time())
	if mg.players[me].knock_velocity.length() > 1.0 and not _facts.has("got_pushed"):
		_facts["got_pushed"] = true  # the host's push reached this peer, which moves this player
		_note("pushed by the host")


var _next_push_ms: int = 0


## Host, once a second until it works: step up behind the guest and push (empty-handed: drop
## anything picked up on the lap first). The guest's peer must apply the knockback.
func _try_push_guest(mg: Node, me: int) -> void:
	if Time.get_ticks_msec() < _next_push_ms:
		return
	_next_push_ms = Time.get_ticks_msec() + 1000
	if not mg.player_pushed.is_connected(_on_pushed):
		mg.player_pushed.connect(_on_pushed)
	if mg.held.has(me):
		mg._knock_loose_rpc.rpc(me, mg.players[me].position)
	for id in mg.alive_ids():
		if id == me:
			continue
		var guest: Vector3 = mg.players[id].position
		for i in 8:
			var dir := Vector3(sin(TAU * i / 8.0), 0.0, cos(TAU * i / 8.0))
			var at := guest + dir * 0.8
			if absf(at.x) > mg.ROOM.x / 2.0 - 0.4 or absf(at.z) > mg.ROOM.y / 2.0 - 0.4:
				continue
			if mg.TABLES.any(func(tb: Vector3) -> bool: return absf(at.x - tb.x) < 0.95 and absf(at.z - tb.z) < 0.95):
				continue
			var p: Node3D = mg.players[me]
			p.position = at
			p.net_position = at
			p.net_facing = atan2(-dir.x, -dir.z)
			mg.debug_inputs[me] = {"move": Vector2.ZERO, "action": true}
			return


## Bootlegging (see the header). Directions: x = right, y = toward the camera (down the alley).
func _drive_bootleg(mg: Node, me: int) -> void:
	var p: Node3D = mg.players.get(me)
	if p == null or not mg.is_alive(me) or mg.escaped_ids.has(me):
		return
	var t := (Time.get_ticks_msec() - _play_started_ms) / 1000.0
	if role == "host":
		var guest_id: int = mg.player_ids.filter(func(id): return id != me).front()
		var guest: Node3D = mg.players[guest_id]
		if t > 0.8 and not _facts.has("shove_at") and mg.phase == mg.SNEAK:
			_facts["shove_at"] = t  # right behind the guest, facing up the alley
			var at: Vector3 = guest.position + Vector3(0, 0, 0.8)
			p.position = at
			p.net_position = at
			p.net_facing = PI
			mg.debug_inputs[me] = {"move": Vector2.ZERO, "action": true}
			_note("host shoves the guest")
			return
		mg.debug_inputs[me] = {"move": Vector2.ZERO}
		if mg.phase == mg.WARN and _facts.has("shove_at") and not _facts.has("second_at"):
			_facts["second_at"] = t  # behind the guest again, while it stops for the warning
			var at2: Vector3 = guest.position + Vector3(0, 0, 0.8)
			p.position = at2
			p.net_position = at2
			p.net_facing = PI
		elif mg.phase == mg.FREEZE and _facts.has("second_at") and not _facts.has("second_shove"):
			if not _facts.has("freeze_at"):
				_facts["freeze_at"] = t
			elif t - float(_facts.freeze_at) > 0.7:  # the light's been on a while: shove
				_facts["second_shove"] = t
				mg.debug_inputs[me]["action"] = true
				_note("host shoves the guest under the light")
		return
	if p.knock_velocity.length() > 1.0 and not _facts.has("got_pushed"):
		_facts["got_pushed"] = true  # the host's shove reached this peer, which moves this player
		_note("shoved by the host")
	if mg.phase != mg.SNEAK:
		mg.debug_inputs[me] = {"move": Vector2.ZERO}
		if _facts.has("brace_at") and not _facts.has("braced") and Time.get_ticks_msec() >= int(_facts.brace_at):
			_facts["braced"] = true
			mg.debug_inputs[me]["brace"] = true
			_note("guest braces")
		return
	if not _facts.has("got_pushed") and t < 2.5:  # wait for the host's first shove (no dodging it)
		mg.debug_inputs[me] = {"move": Vector2.ZERO}
		return
	var goal := Vector3(clampf(p.position.x, -1.5, 1.5), 0, mg.FINISH_Z - 2.0)  # the truck, or a bottle on the way
	var best := 1e9
	for i in mg.bottles:
		var b: Vector3 = mg.bottles[i].position
		if absf(b.x) < 2.2 and b.z < p.position.z + 0.3 and absf(b.x - p.position.x) < 2.5 \
				and Vector2(b.x - p.position.x, b.z - p.position.z).length() < best:
			best = Vector2(b.x - p.position.x, b.z - p.position.z).length()
			goal = b
	var to := Vector2(goal.x - p.position.x, goal.z - p.position.z)
	mg.debug_inputs[me] = {"move": to.normalized() if to.length() > 0.05 else Vector2.ZERO}


## Mash Tun (see the header). Also samples whether the other player, standing on a cask as it sees
## them, stands on one of this peer's casks.
func _drive_mash(mg: Node, me: int) -> void:
	var p: Node3D = mg.players.get(me)
	if p == null or not mg.is_alive(me):
		return
	mg.debug_inputs[me] = {"move": Vector2.ZERO}
	var other_id: int = mg.player_ids.filter(func(id): return id != me).front()
	var other: Node3D = mg.players[other_id]
	var seen := "min_lives:%d" % other_id  # as the host's _lives_rpc got here
	_facts[seen] = mini(int(_facts.get(seen, 99)), int(mg.lives.get(other_id, 99)))
	if other.alive and other.net_state == 0 and p.knock_velocity.length() < 0.1:
		_facts["cask_samples"] = int(_facts.get("cask_samples", 0)) + 1
		if mg._cask_under(other.position) >= 0:
			_facts["cask_hits"] = int(_facts.get("cask_hits", 0)) + 1
		elif int(_facts.get("cask_samples", 0)) % 40 == 0:  # why not: the nearest cask, as this peer has it
			var near: Array = mg.casks.map(func(k): return [Vector2(k.position.x - other.position.x, k.position.z - other.position.z).length(),
				k.position.y - other.position.y])
			near.sort_custom(func(x, y): return x[0] < y[0])
			_note("cask miss: other at %s, nearest cask %.2f m off, %.2f above, play %.1f" % [other.position, near[0][0], near[0][1], mg.play_time()])
	if p.knock_velocity.length() > 1.0 and not _facts.has("got_pushed"):
		_facts["got_pushed"] = true
		_note("shoved")
	var t: float = mg.play_time()
	if role == "host":
		if not _facts.has("shove1") and t > 1.0 and p.net_state == 0 and other.net_state == 0:
			if _step_behind(mg, p, other):
				_facts["shove1"] = t
				mg.debug_inputs[me]["action"] = true
				_note("host shoves the guest")
		return
	if p.net_state == 2:  # SWIM: back to the nearest cask, then hop to climb out
		_facts["was_in"] = true
		if not mg.climb_target(me, p.position).is_empty():
			mg.debug_inputs[me]["hop"] = (Time.get_ticks_msec() / 150) % 2 == 0
		else:
			var best := Vector3.ZERO
			var best_d := 1e9
			for c in mg.casks:
				var d: float = Vector2(c.position.x - p.position.x, c.position.z - p.position.z).length()
				if c.visible and d < best_d:
					best_d = d
					best = c.position
			mg.debug_inputs[me]["move"] = Vector2(best.x - p.position.x, best.z - p.position.z).normalized()
		return
	if _facts.has("was_in") and p.net_state == 0 and not _facts.has("climbed"):
		_facts["climbed"] = t
		_note("guest climbed out")
	if _facts.has("climbed") and int(_facts.get("surges", 0)) >= 1 and t > float(_facts.climbed) + 1.0 \
			and t > float(_facts.get("last_shove", -10.0)) + 1.5 and other.alive and other.net_state == 0:
		if _step_behind(mg, p, other):  # again whenever the host is back on its feet
			if not _facts.has("shove2"):
				_facts["shove2"] = t
			_facts["last_shove"] = t
			mg.debug_inputs[me]["action"] = true
			_note("guest shoves the host")


## Mash Tun: put this peer's player just behind `other` on their cask, facing them and the mash
## beyond. False if they aren't on a cask (as this peer sees it), or it's under a wall ledge (the
## ledge would stop them going in).
func _step_behind(mg: Node, p: Node3D, other: Node3D) -> bool:
	var c: int = mg._cask_under(other.position)
	if c < 0:
		return false
	var top: Vector3 = mg.casks[c].position
	for l in mg.LEDGES:
		if absf(angle_difference(atan2(top.x, top.z), deg_to_rad(float(l[0])))) < deg_to_rad(35.0):
			return false
	var out := Vector3(other.position.x - top.x, 0, other.position.z - top.z)
	if out.length() < 0.15:
		out = Vector3(top.x, 0, top.z)
	out = out.normalized()
	var at := Vector3(other.position.x, top.y + 0.05, other.position.z) - out * 0.6
	p.position = at
	p.net_position = at
	p.velocity = Vector3.ZERO
	p.net_facing = atan2(out.x, out.z)
	return true


func _on_pushed(_by: int, victim: int) -> void:
	if victim != 1:
		_facts["pushed_guest"] = Time.get_ticks_msec()
		_note("host pushed the guest")


## The other player's live value as streamed to this peer (proves _live_rpc works both ways).
## Arena games: how far this peer saw the other player move (throws: the item_thrown hookup).
func _watch_remote(mg: Node) -> void:
	if mg.name == "ShotRoulette":  # the other player's pick, moved off its first cup
		for id in mg.player_ids:
			if id != _me() and mg.picking():
				if not _remote_start.has(id):
					_remote_start[id] = mg._cursor.get(id)
				elif mg._cursor.get(id) != _remote_start[id]:
					_facts["saw_other_pick_move"] = true
		return
	if mg.name in ["Firewater", "Bootlegging"]:
		var key := String(mg.name)
		for id in mg.players:
			if id == _me():
				continue
			var at: Vector3 = mg.players[id].position
			if not _remote_start.has(id):
				_remote_start[id] = at
			_remote_peak[key] = maxf(float(_remote_peak.get(key, 0.0)), at.distance_to(_remote_start[id]))
		return
	for id in mg.player_ids:
		if id == _me():
			continue
		var v: float = mg._level.get(id, 0.0) if mg.name == "SteadyPour" else mg._power.get(id, 0.0)
		_remote_peak[String(mg.name)] = maxf(float(_remote_peak.get(String(mg.name), 0.0)), v)


# --- Drinking ----------------------------------------------------------------------------------

func _on_host_give_turn(giver: int) -> void:
	if giver != _me():
		return  # a guest's turn: the guest presses, over the network
	for i in 20:
		await get_tree().create_timer(0.3).timeout
		get_parent().drinking._give_input("give")


func _on_drinking_state(state: Dictionary) -> void:
	if state.has("give"):
		_gives.append({"giver_peer": state.give.giver_peer, "remaining": state.give.remaining,
			"ms": Time.get_ticks_msec()})
		if state.give.giver_peer == _me() and not multiplayer.is_server():
			if scenario == "drop-give":
				_drop("own give turn")
				return
			await get_tree().create_timer(0.3).timeout
			_note("my give turn (%d left): sending give" % state.give.remaining)
			get_parent().drinking._give_input_rpc.rpc_id(1, "give")
		return
	if state.has("tally"):
		_tabs.append({"title": state.get("title", ""), "rows": state.tally, "ms": Time.get_ticks_msec()})
		_note("TAB %s: %s" % [state.get("title", ""), state.tally.map(func(r): return "%s %d" % [r.name, r.sips])])
		if state.get("title", "") == "LAST CALL":
			await get_tree().create_timer(8.0 if role == "host" else 4.0).timeout
			_finish("completed")
		return
	var texts: Array = state.get("lines", []).map(func(l): return l.text)
	_callouts.append({"title": state.title, "lines": texts})
	_note("CALLOUT %s: %s" % [state.title, texts])
	if multiplayer.is_server() and is_instance_valid(_controller):
		var scores: Dictionary = _controller.total_score_by_network_id.duplicate()
		_facts["scores_at_last_callout"] = scores
		if not _facts.has("scores_at_first_callout"):
			_facts["scores_at_first_callout"] = scores


## Guest: leave on purpose (closing the peer tells the host at once instead of after a timeout).
func _drop(why: String) -> void:
	if _dropping or _done:
		return
	_dropping = true
	_note("dropping out: " + why)
	_facts["dropped"] = why
	_finish("dropped")


# --- Report ------------------------------------------------------------------------------------

func _checks() -> Dictionary:
	var me := _me()
	var texts := str(_results)
	var last_call: Array = _tabs.filter(func(t): return t.title == "LAST CALL")
	var final_rows: Array = last_call.back().rows if not last_call.is_empty() else []
	var guest_rows: Array = final_rows.filter(func(r): return r.name == "GUEST")
	var c := {}
	match scenario:
		"basic":
			c["both_games_played"] = _states_seen.has("SteadyPour:Finish") and _states_seen.has("SlideTheGlass:Finish")
			c["saw_other_player_live"] = float(_remote_peak.get("SteadyPour", 0.0)) > 0.3
			c["host_spilled_guest_never_slid"] = "SPILLED!" in texts and "NEVER SLID" in texts
			c["house_gun_shot_host"] = _facts.has("shot:SteadyPour:1")  # every peer plays the death
			# Slide the Glass: the first slide nobody takes (all tied), then the guest never slides
			# and the barkeep shoots it: on both peers.
			var slide_shot: Array = _facts.keys().filter(func(k): return str(k).begins_with("shot:SlideTheGlass:"))
			c["slide_tie_then_guest_shot"] = str(_facts.get("judged:1", "")) == "tie" \
				and str(_facts.get("judged:2", "")) not in ["", "tie", "1"] \
				and slide_shot.size() == 1 and slide_shot[0] != "shot:SlideTheGlass:1"
			c["nobody_else_shot"] = _facts.keys().filter(func(k): return str(k).begins_with("shot:")).size() == 2
			c["callouts_shown"] = not _callouts.is_empty()
			c["last_call_tab"] = final_rows.size() == 2
			c["picker_landed_on_next_game"] = not _picks.is_empty() \
				and _picks.all(func(p): return p.landed == p.next and p.icons.size() == 15)
			if role == "host":
				var pour: Array = _points.filter(func(p): return p.game == "SteadyPour")
				var slide: Array = _points.filter(func(p): return p.game == "SlideTheGlass")
				c["guest_won_pour"] = pour.size() == 1 and int(pour[0].points.get(1, -1)) == 0
				c["host_won_slide"] = slide.size() == 1 and int(slide[0].points.get(1, 0)) == 1
				# Gives are broadcast after each press, so a falling count during the guest's turn
				# means its _give_input_rpc presses reached the host (a timeout assigns all at once).
				var other: Array = _gives.filter(func(g): return g.giver_peer > 1)
				c["guest_gave_over_network"] = other.size() >= 2 and other.back().remaining < other.front().remaining
			else:
				c["had_give_turn"] = _gives.any(func(g): return g.giver_peer == me)
		"mismatch":
			if role == "host":
				c["guest_tried_to_connect"] = int(_facts.get("peer_connects", 0)) >= 1
				c["guest_never_admitted"] = not _host_started and _scene_is("debug_lobby")
			else:
				c["refused_for_version"] = int(_facts.get("refused_reason", -1)) == REFUSE_VERSION_MISMATCH
				c["never_reached_game"] = not is_instance_valid(_controller)
		"drop-play", "drop-give":
			if role == "host":
				c["guest_dropped"] = _facts.has("disconnect_ms")
				c["pour_finished"] = _states_seen.has("SteadyPour:Finish")
				c["session_continued"] = _states_seen.has("SlideTheGlass:Finish")
				c["last_call_reached"] = not last_call.is_empty()
				c["no_ghost_rows"] = final_rows.all(func(r): return not r.name.begins_with("PLAYER "))
				if scenario == "drop-play":
					c["dropped_mid_pour"] = str(_facts.get("disconnected_during", "")) == "SteadyPour:Play"
				else:
					# The guest's turn must end right away, not after the 15 s clock.
					var drop_ms := int(_facts.get("disconnect_ms", 0))
					var next_tab: Array = _tabs.filter(func(t): return t.ms > drop_ms)
					c["give_turn_ended_at_once"] = drop_ms > 0 and not next_tab.is_empty() \
						and next_tab[0].ms - drop_ms < 4000
					c["guest_kept_tab_row"] = guest_rows.size() == 1
			else:
				c["dropped_as_planned"] = _facts.has("dropped")
		"reconnect":
			if role == "host":
				var before: Dictionary = _facts.get("scores_at_first_callout", {})
				var old_ids: Array = before.keys().filter(func(id): return id != 1)
				# The rejoined guest, as scored in Slide the Glass (it may have quit by now).
				var slide: Array = _points.filter(func(p): return p.game == "SlideTheGlass")
				var new_ids: Array = slide[0].points.keys().filter(func(id): return id != 1) if not slide.is_empty() else []
				var after: Dictionary = _facts.get("scores_at_last_callout", {})
				c["guest_rejoined"] = new_ids.size() == 1 and old_ids.size() == 1 and new_ids[0] != old_ids[0]
				c["score_restored"] = c.guest_rejoined and int(before[old_ids[0]]) > 0 \
					and int(after.get(new_ids[0], -1)) >= int(before[old_ids[0]])
				var first_tab: Array = _tabs.filter(func(t): return t.title == "DRINKS")
				var guest_before: Array = first_tab[0].rows.filter(func(r): return r.name == "GUEST") if not first_tab.is_empty() else []
				c["tab_followed_guest"] = final_rows.size() == 2 and guest_rows.size() == 1 \
					and guest_before.size() == 1 and int(guest_rows[0].sips) >= int(guest_before[0].sips)
				c["slide_played_by_both"] = _points.any(func(p): return p.game == "SlideTheGlass" and p.points.size() == 2)
			elif phase == 1:
				c["dropped_as_planned"] = _facts.has("dropped")
			else:
				c["rejoined_game"] = is_instance_valid(_controller)
				c["got_drinking_config"] = _session_rules_pending()
				c["saw_rules_page"] = _facts.has("saw_rules_page")
				c["played_slide"] = _states_seen.has("SlideTheGlass:Finish")
				c["last_call_tab"] = final_rows.size() == 2
		"roulette":
			var guest: int = me if role == "join" else int(_facts.get("guest", -999))
			c["played"] = _states_seen.has("ShotRoulette:Finish")
			c["one_first_person_view"] = int(_facts.get("views", 0)) == 1
			c["saw_other_pick_move"] = _facts.has("saw_other_pick_move")
			c["saw_guest_down_it"] = _facts.has("downed:%d" % guest) and not _facts.has("downed:1")
			c["last_call_tab"] = final_rows.size() == 2
			if role == "host":
				var rr: Array = _points.filter(func(p): return p.game == "ShotRoulette")
				c["guest_0_host_1"] = rr.size() == 1 and int(rr[0].points.get(guest, -1)) == 0 \
					and int(rr[0].points.get(1, 0)) == 1
		"bootlegging":
			var guest: int = me if role == "join" else int(_facts.get("guest", -999))
			c["played"] = _states_seen.has("Bootlegging:Finish")
			c["saw_other_player_move"] = float(_remote_peak.get("Bootlegging", 0.0)) > 2.0
			c["saw_all_phases"] = _facts.has("phase:0") and _facts.has("phase:1") and _facts.has("phase:2")
			c["saw_host_shot"] = _facts.has("fed_shot:1") and _facts.keys().filter(func(k): return str(k).begins_with("fed_shot:")).size() == 1
			c["saw_guest_escape_with_whiskey"] = int(_facts.get("bottles:%d" % guest, 0)) >= 1 \
				and int(_facts.get("escaped:%d" % guest, 0)) == int(_facts.get("bottles:%d" % guest, 0)) + 1
			c["saw_host_bounce_off_guest"] = int(_facts.get("bounced:1", -999)) == guest
			c["last_call_tab"] = final_rows.size() == 2
			if role == "host":
				var br: Array = _points.filter(func(p): return p.game == "Bootlegging")
				c["guest_banked_and_got_the_kill_host_0"] = br.size() == 1 and int(br[0].points.get(1, -1)) == 0 \
					and int(br[0].points.get(guest, 0)) == int(_facts.get("escaped:%d" % guest, -1)) + 1
				c["bounce_kill_event"] = _facts.has("event:bounced someone into the light:%d" % guest)
			else:
				c["got_pushed"] = _facts.has("got_pushed")
		"mash":
			var guest: int = me if role == "join" else int(_facts.get("guest", -999))
			c["played"] = _states_seen.has("MashTun:Finish")
			c["casks_agree"] = int(_facts.get("cask_samples", 0)) >= 30 \
				and float(_facts.get("cask_hits", 0)) / float(_facts.get("cask_samples", 1)) >= 0.9
			c["saw_both_shoves_land"] = _facts.has("shoved:1:%d" % guest) and _facts.has("shoved:%d:1" % guest)
			c["saw_surge_raise_mash"] = float(_facts.get("level_after_surge", -1.0)) >= 0.5
			c["got_pushed"] = _facts.has("got_pushed")
			c["last_call_tab"] = final_rows.size() == 2
			if role == "host":
				var mr: Array = _points.filter(func(p): return p.game == "MashTun")
				c["guest_in_by_host_then_out"] = _facts.has("in:%d:by:1" % guest) and _facts.has("out:%d" % guest)
				c["host_in_by_guest"] = _facts.has("in:1:by:%d" % guest)
				c["guest_won_2_0"] = mr.size() == 1 and int(mr[0].points.get(guest, -1)) == 2 \
					and int(mr[0].points.get(1, -1)) == 0
				c["drink_events"] = _facts.has("event:knocked someone out:%d" % guest) and _facts.has("event:out of lives:1")
				c["host_fished_out"] = _facts.has("fished:1") and not _facts.has("fished:%d" % guest)
				c["saw_guest_lose_one"] = int(_facts.get("min_lives:%d" % guest, 99)) == 2
			else:
				c["climbed_out"] = _facts.has("climbed")
				c["saw_host_lose_two"] = int(_facts.get("min_lives:1", 99)) <= 1  # the last goes as the round ends
		"firewater":
			c["played"] = _states_seen.has("Firewater:Finish")
			c["saw_other_player_move"] = float(_remote_peak.get("Firewater", 0.0)) > 2.0
			c["saw_throw"] = _facts.has("saw_throw")
			c["last_call_tab"] = final_rows.size() == 2
			if role == "host":
				c["pushed_guest"] = _facts.has("pushed_guest")
			else:
				c["got_pushed"] = _facts.has("got_pushed")
			if role == "host":
				c["guest_hit_host"] = _facts.has("guest_hit_host")
				var fire: Array = _points.filter(func(p): return p.game == "Firewater")
				c["guest_won_2_0"] = fire.size() == 1 and int(fire[0].points.get(1, -1)) == 0 \
					and fire[0].points.values().has(2)
	return c


func _finish(outcome: String) -> void:
	if _done:
		return
	_done = true
	var checks := _checks()
	var passed: bool = outcome in ["completed", "dropped"] and not checks.is_empty() and not checks.values().has(false)
	var tag := role + ("" if phase == 1 else str(phase))
	var report := {"role": tag, "scenario": scenario, "peer_id": _me(), "outcome": outcome, "passed": passed,
		"checks": checks, "results": _results, "points": _points, "callouts": _callouts, "tabs": _tabs,
		"gives": _gives, "picks": _picks, "remote_peak": _remote_peak, "facts": _facts, "log": _log}
	var f := FileAccess.open("user://malort_net_test_%s.json" % tag, FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	_note("DONE %s passed=%s %s" % [outcome, passed, checks])
	if role == "join":
		# Graceful disconnect, so the host hears about it now rather than after an ENet timeout
		# (close() alone can drop the notice). Then give ENet a moment to send it.
		if multiplayer.has_multiplayer_peer() and multiplayer.multiplayer_peer.get_connection_status() \
				== MultiplayerPeer.CONNECTION_CONNECTED:
			multiplayer.multiplayer_peer.disconnect_peer(1)
		await get_tree().create_timer(1.5).timeout
	get_tree().quit.call_deferred()
