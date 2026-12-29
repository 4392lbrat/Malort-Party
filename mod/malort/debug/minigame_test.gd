extends Node
## Test harness for Malort's own minigames (inert unless launched with `-- --malort-minigame-test`).
## Plays a local session of Steady Pour then Slide the Glass (2 rounds each) with two fake players,
## pressing the button through BarMinigame.debug_inputs:
##   ALICE aims for a perfect result every round; BOB overdoes it (spills) or never plays.
## Then one round of Firewater: both run (ArenaMinigame.debug_inputs), then BOB stands still while
## ALICE (debug/arena_bot.gd) fetches vodka and matches and throws them at him until he burns to
## death: 2-0 (kill + last one standing), with the burned / kill / last-one-standing drink events.
## Round 2 skips straight to sudden death, which must light puddles and end the round.
## Round 3: a matchbox drops on BOB (stunned), he's handed it and soaked, and ALICE pushes him into a
## fire nobody lit: he drops it, slides back and burns, and the kill is ALICE's.
## Writes user://malort_minigame_test.json. Without --headless it also saves screenshots
## (user://malort_shot_*.png) so the scenes can be checked by eye.

const TIMEOUT_MS: int = 6 * 60 * 1000
const PLAYERS: Dictionary = {-1: "ALICE", 0: "BOB"}
const ROUNDS: int = 2
const ArenaBot = preload("res://malort/debug/arena_bot.gd")

var _controller: Node
var _minigame: Node
var _log: Array = []
var _results: Array = []  # {game, round, id, result}
var _points: Array = []  # {game, round, points}
var _callouts: Array = []
var _shots: Array = []
var _drink_shots: Dictionary = {}  # kind of drinking-break screen -> already screenshotted
var _paging := false  # screenshotting the briefing's later pages (the controls box is hidden meanwhile)
var _play_started_ms: int = 0
var _round_seen: Dictionary = {}
var _start_ms: int
var _briefing_seen_ms: int = 0
var _done: bool = false
var _arena_start: Dictionary = {}  # id -> position when Firewater play started
var _arena_moved: Dictionary = {}  # id -> metres moved
var _arena_throws: Array = []  # {kind, hit, by}
var _arena_picked: bool = false
var _alice_bot = ArenaBot.new(-1, 0)
var _arena_states: Array = []  # "BOB wet", "BOB burning"...
var _events: Array = []  # malort_event emissions
var _sudden: Dictionary = {}  # Firewater round 2: "shown", "fire"
var _push: Dictionary = {}  # Firewater round 3: what happened, step by step
var _shots_fired: Array = []  # bar games: {game, round, who} for every bartender shot


func _ready() -> void:
	get_parent().drinking.state_shown.connect(_on_drinking_state)
	get_parent().drinking.give_turn_started.connect(func(_id) -> void: _give_all())
	get_tree().node_added.connect(_on_node_added)
	_start_ms = Time.get_ticks_msec()
	await get_tree().create_timer(12.0).timeout
	_start_session()


func _note(msg: String) -> void:
	var line := "%6.1fs %s" % [(Time.get_ticks_msec() - _start_ms) / 1000.0, msg]
	_log.append(line)
	push_warning("[Malort minigame test] " + line)


func _start_session() -> void:
	_note("starting local session")
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	GameManager.custom_game = true
	GameManager.arcade_game = false
	GameManager.custom_shuffled = false
	GameManager.local_game = true
	Globals.skipping_intro_cutscene = true
	var playlist: Array[MinigameListResource] = []
	for key in ["SteadyPour", "SlideTheGlass"]:
		playlist.append(MinigameListResource.create(Globals.MinigameIdentifier[key], ROUNDS))
	playlist.append(MinigameListResource.create(Globals.MinigameIdentifier["Firewater"], 3))
	Globals.session_playlist = playlist
	PlayerManager.player_presences.clear()
	var suits := ["red", "blue"]
	for id in PLAYERS:
		var p := PlayerPresence.new()
		p.local = true
		p.local_main = id == -1
		p.device_id = id
		p.network_id = id
		p.network_name = PLAYERS[id]
		p.customization = ["tophat" if id == -1 else "", "none", suits[PLAYERS.keys().find(id)]]
		p.set_local()
		PlayerManager.player_presences[id] = p
	get_tree().change_scene_to_file("res://scenes/local_game/local_game.tscn")


func _on_node_added(node: Node) -> void:
	if node is LocalGame:
		_controller = node
	elif node is Minigame and node.has_signal("malort_event"):
		_minigame = node
		node.ready.connect(_on_minigame_ready.bind(node), CONNECT_ONE_SHOT)


func _on_minigame_ready(mg: Node) -> void:
	mg.state_machine.state_changed.connect(_on_minigame_state.bind(mg))
	mg.malort_event.connect(func(id, units, reason, give) -> void:
		_events.append({"game": String(mg.name), "who": PLAYERS.get(id, id), "reason": reason, "units": units, "give": give})
		_note("event %s %s x%d give=%s" % [PLAYERS.get(id, id), reason, units, give]))
	mg.player_scores_finalized.connect(func(points: Dictionary) -> void:
		_points.append({"game": mg.name, "round": mg.round_number, "points": points})
		_screenshot("%s_r%d_result" % [mg.name, mg.round_number], 1.5)
		_note("%s round %d points %s" % [mg.name, mg.round_number, points]))
	if mg.has_signal("bartender_shot"):
		mg.bartender_shot.connect(func(id: int) -> void:
			_shots_fired.append({"game": String(mg.name), "round": mg.round_number, "who": PLAYERS.get(id, id)})
			_note("%s round %d: %s was shot" % [mg.name, mg.round_number, PLAYERS.get(id, id)])
			_screenshot("%s_r%d_shot" % [mg.name, mg.round_number], 0.03)
			_screenshot("%s_r%d_dead" % [mg.name, mg.round_number], 2.2))


func _on_minigame_state(state_name: StringName, mg: Node) -> void:
	if state_name == &"Play":
		_play_started_ms = Time.get_ticks_msec()
		_note("%s round %d: play (params %s)" % [mg.name, mg.round_number, mg.params])
		_screenshot("%s_r%d_play" % [mg.name, mg.round_number], 2.0)
		if mg.name == "SlideTheGlass":  # ALICE winding up; in round 2 BOB straining at full power
			_screenshot("%s_r%d_windup" % [mg.name, mg.round_number], 1.4)
			if mg.round_number >= 2:
				_screenshot("%s_r%d_strain" % [mg.name, mg.round_number], 2.05)
				_closeup(mg, 0, "%s_r%d_hand" % [mg.name, mg.round_number], 1.7)
	elif state_name == &"Finish":
		if not ("_station_labels" in mg):  # bar games only
			return
		for id in PLAYERS:
			var l: Label3D = mg._station_labels.get(id)
			_results.append({"game": String(mg.name), "round": mg.round_number, "id": id, "text": l.text if l else ""})
		_note("%s round %d finished: %s" % [mg.name, mg.round_number, _results.slice(-2).map(func(r): return r.text.replace("\n", " | "))])


func _process(_delta: float) -> void:
	if _done:
		return
	if Time.get_ticks_msec() - _start_ms > TIMEOUT_MS:
		_finish("timeout")
		return
	_auto_ready()
	if is_instance_valid(_minigame) and _minigame.playing:
		_drive(_minigame)


func _auto_ready() -> void:
	if not (is_instance_valid(_controller) and _controller.is_node_ready()):
		return
	var briefing = _controller.intermission_manager.screen_briefing
	if _paging:
		return
	if briefing.brief_controls_container.visible and not briefing.all_ready:
		var now := Time.get_ticks_msec()
		if _briefing_seen_ms == 0:
			_briefing_seen_ms = now
			var shot := "briefing_%d" % _shots.size()
			_screenshot(shot, 1.5)
			_briefing_pages(briefing, shot)
		elif now - _briefing_seen_ms > 4500:
			for id in PLAYERS:
				briefing.set_ready_rpc(id, true)
			_briefing_seen_ms = 0
	else:
		_briefing_seen_ms = 0


## The briefing's later pages (how to play, and anything after it), one screenshot each.
func _briefing_pages(briefing, name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	_paging = true
	await get_tree().create_timer(1.7).timeout
	for page in range(1, briefing.active_num_of_total_pages):
		briefing.page_right_pressed()
		await get_tree().create_timer(0.4).timeout
		var path := "user://malort_shot_%s_p%d.png" % [name, page + 1]
		get_viewport().get_texture().get_image().save_png(path)
		_shots.append(ProjectSettings.globalize_path(path))
	while briefing.active_page_index > 0:
		briefing.page_left_pressed()
	_paging = false


## ALICE: aim for perfect. BOB: hold forever in Steady Pour (spill); in Slide the Glass, never press
## (round 1), then hold forever (round 2).
func _drive(mg: Node) -> void:
	var t := (Time.get_ticks_msec() - _play_started_ms) / 1000.0
	if mg.name == "SteadyPour":
		mg.debug_inputs[0] = t > 0.3
		if t > 0.5 and not mg.is_done(-1):
			var stop_at: float = mg.params.target - mg.params.drip
			mg.debug_inputs[-1] = mg._level.get(-1, 0.0) < stop_at - 0.004
	elif mg.name == "SlideTheGlass":
		# BOB: never slides in round 1; holds forever in round 2 (the auto-release: HELD TOO LONG).
		mg.debug_inputs[0] = mg.round_number >= 2 and t > 0.3
		if t > 0.5 and not mg.is_done(-1):
			# ALICE: let go just short of the edge (power only climbs, so release on the way up).
			var want: float = (0.95 / mg.params.slick - 0.2) / 0.95
			mg.debug_inputs[-1] = mg._power.get(-1, 0.0) < want - 0.04
	elif mg.name == "Firewater" and mg.round_number == 3:
		_drive_push(mg, t)
	elif mg.name == "Firewater" and mg.round_number == 2:
		# Round 2: nobody moves and time is up at once, so sudden death has to finish the round.
		for id in PLAYERS:
			mg.debug_inputs[id] = {"move": Vector2.ZERO}
		if t > 1.0 and not mg._time_up:
			mg._deadline_ms = 0
		if mg._info_label.text == "SUDDEN DEATH" and not _sudden.has("shown"):
			_sudden["shown"] = true
			_note("Firewater: sudden death")
		for p in mg.puddles.values():
			if p.fire and not _sudden.has("fire"):
				_sudden["fire"] = true
				_note("Firewater: a sudden-death puddle caught fire")
				_screenshot("Firewater_sudden_death", 0.6)
	elif mg.name == "Firewater":
		if _arena_start.is_empty():
			for id in PLAYERS:
				_arena_start[id] = mg.players[id].position
			_screenshot("Firewater_running", 1.2)
		if t < 2.5:  # both run: ALICE right, BOB away from the camera
			mg.debug_inputs[-1] = {"move": Vector2(1, 0)}
			mg.debug_inputs[0] = {"move": Vector2(0, -1)}
			return
		mg.debug_inputs[0] = {"move": Vector2.ZERO}
		if _arena_moved.is_empty():
			for id in PLAYERS:
				_arena_moved[id] = snappedf(mg.players[id].position.distance_to(_arena_start[id]), 0.01)
			_note("Firewater moved %s" % _arena_moved)
			mg.item_landed.connect(func(kind, at, hit_id, thrower) -> void:
				_arena_throws.append({"kind": kind, "hit": hit_id, "by": thrower})
				_note("Firewater: %s by %s landed at %s, hit %s" % [kind, PLAYERS.get(thrower), at, PLAYERS.get(hit_id, "nobody")]))
		# ALICE fetches the nearest item, walks up to BOB and throws it at him until he burns.
		_arena_picked = _arena_picked or mg.held.has(-1)
		mg.debug_inputs[-1] = _alice_bot.think(mg, get_process_delta_time())
		for id in mg.status:
			for state in ["wet", "singed", "burning"]:
				if mg.status[id][state] and not _arena_states.has("%s %s" % [PLAYERS[id], state]):
					_arena_states.append("%s %s" % [PLAYERS[id], state])
					_note("Firewater: %s is %s" % [PLAYERS[id], state])
					if state == "burning":
						_screenshot("Firewater_burning", 0.4)
		if t > 60.0 and not mg.round_over:
			_note("Firewater: BOB never burned, ending the round")
			mg.kill(0, mg.NOBODY, "timeout")


## Firewater round 3 (see the header). Items stop respawning so nothing else lands on anyone.
func _drive_push(mg: Node, t: float) -> void:
	for id in PLAYERS:
		mg.debug_inputs[id] = {"move": Vector2.ZERO}
	var alice: Node3D = mg.players[-1]
	var bob: Node3D = mg.players[0]
	if t > 0.5 and not _push.has("setup"):
		_push["setup"] = true
		mg._respawn_left = 9999.0
		for item_id in mg.items.keys():
			mg._land_rpc.rpc(item_id, Vector3.ZERO, mg.NOBODY)
		# In the open lane in front of the bar: ALICE, then BOB, then (later) the fire, along +x.
		_place(bob, Vector3(-1.0, 0, -0.5), PI / 2.0)
		_place(alice, Vector3(-1.9, 0, -0.5), PI / 2.0)
		mg.player_stunned.connect(func(id: int) -> void:
			if id == 0:
				_push["stunned"] = true
				_note("Firewater: a matchbox fell on BOB"))
		mg.player_pushed.connect(func(by: int, id: int) -> void:
			if by == -1 and id == 0:
				_push["pushed_from"] = bob.position
				_note("Firewater: ALICE pushed BOB"))
		mg._spawn_item_rpc.rpc(9001, mg.MATCHES, bob.position + Vector3(0, 0, -0.2))
		mg._spawn_item_rpc.rpc(9002, mg.VODKA, Vector3(0.6, 0, 1.0))  # on open floor, for the shadow
		_screenshot("Firewater_falling", 0.7)
	elif t > 2.8 and not _push.has("armed"):
		_push["armed"] = true
		if mg.items.has(9001):
			mg._pickup_rpc.rpc(9001, 0)
		_push["held_before"] = mg.held.has(0)
		mg._make_wet(0)
		var pid: int = mg._add_puddle(Vector3(1.0, 0, -0.5), mg.PUDDLE_RADIUS)
		mg._ignite_puddle(pid, mg.NOBODY)
	elif t > 3.3 and not _push.has("pressed"):
		_push["pressed"] = true
		mg.debug_inputs[-1] = {"move": Vector2.ZERO, "action": true}
		_screenshot("Firewater_push", 0.12)
	elif t > 3.9 and not _push.has("moved") and _push.has("pushed_from"):
		_push["moved"] = snappedf(_flat_distance(bob.position, _push.pushed_from), 0.01)
		_push["dropped"] = not mg.held.has(0)
		_note("Firewater: BOB slid %s m, dropped his matches: %s" % [_push.moved, _push.dropped])
	if t > 20.0 and not mg.round_over:
		_note("Firewater: BOB never burned after the push, ending the round")
		mg.kill(0, mg.NOBODY, "timeout")


## Local play: the host moves everyone, so a player can be put anywhere.
func _place(p: Node3D, at: Vector3, facing: float) -> void:
	p.position = at
	p.net_position = at
	p.net_facing = facing
	p.pivot.rotation.y = facing


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _has_event(who: String, reason: String, give: bool) -> bool:
	return _events.any(func(e): return e.game == "Firewater" and e.who == who and e.reason == reason and e.give == give)


func _give_all() -> void:
	for i in 20:
		await get_tree().create_timer(0.3).timeout
		get_parent().drinking._give_input("give")


func _on_drinking_state(state: Dictionary) -> void:
	var kind := "tab" if state.has("tally") else ("give" if state.has("give") else "callout")
	if not _drink_shots.has(kind):
		_drink_shots[kind] = true
		_screenshot("drinks_%s" % kind, 0.5)
		if kind == "tab":
			_stress_shot()
	if state.has("give") or state.has("tally"):
		if state.get("title", "") == "LAST CALL" and state.has("tally"):
			await get_tree().create_timer(8.0).timeout
			_finish("completed")
		return
	var texts: Array = state.get("lines", []).map(func(l): return l.text)
	_callouts.append({"title": state.title, "lines": texts})
	_note("CALLOUT %s: %s" % [state.title, texts])


func _screenshot(name: String, delay: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().create_timer(delay).timeout
	var path := "user://malort_shot_%s.png" % name
	get_viewport().get_texture().get_image().save_png(path)
	_shots.append(ProjectSettings.globalize_path(path))


## A close-up of a bartender's glass hand (two angles), to check the glass sits in the hand.
func _closeup(mg: Node, id: int, name: String, delay: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().create_timer(delay).timeout
	if not is_instance_valid(mg) or not mg._glass.has(id):
		return
	var glass: Node3D = mg._glass[id]
	var old := get_viewport().get_camera_3d()
	var cam := Camera3D.new()
	cam.fov = 35
	mg.add_child(cam)
	cam.make_current()
	for view in [["front", Vector3(0.3, 0.3, 1.4)], ["behind", Vector3(-1.2, 0.5, 0.7)]]:
		var at := glass.global_position + Vector3(0, 0.12, 0)
		cam.look_at_from_position(at + (view[1] as Vector3), at)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var path := "user://malort_shot_%s_%s.png" % [name, view[0]]
		get_viewport().get_texture().get_image().save_png(path)
		_shots.append(ProjectSettings.globalize_path(path))
	if is_instance_valid(old):
		old.make_current()
	cam.queue_free()


func _finish(outcome: String) -> void:
	if _done:
		return
	_done = true
	var texts := str(_results)
	var calls := str(_callouts)
	var pour_points := _points.filter(func(p): return p.game == "SteadyPour")
	var slide_points := _points.filter(func(p): return p.game == "SlideTheGlass")
	var fire_points := _points.filter(func(p): return p.game == "Firewater")
	var checks := {
		"both_games_all_rounds": pour_points.size() == ROUNDS and slide_points.size() == ROUNDS,
		"alice_wins_every_round": (pour_points + slide_points).all(func(p): return p.points.get(-1, 0) == 1 and p.points.get(0, 0) == 0),
		"bob_spills": "SPILLED!" in texts,
		"bob_never_slid": "NEVER SLID" in texts,
		"bob_held_too_long": "HELD TOO LONG" in texts,
		"alice_close": _results.filter(func(r): return r.id == -1).all(func(r): return "PERFECT" in r.text or "%" in r.text or "CM SHORT" in r.text),
		"drink_callouts_for_events": "spilled" in calls and ("perfect pour" in calls or "perfect slide" in calls or "%" in texts),
		"firewater_players_ran": _arena_moved.size() == 2 and _arena_moved.values().all(func(d): return d > 2.0),
		"firewater_alice_picked_up": _arena_picked,
		"firewater_throw_hit_bob": _arena_throws.any(func(th): return th.hit == 0 and th.by == -1),
		"firewater_bob_wet_or_singed": "BOB wet" in _arena_states or "BOB singed" in _arena_states,
		"firewater_bob_burned": "BOB burning" in _arena_states,
		"firewater_drink_events": _has_event("BOB", "burned", false) and _has_event("ALICE", "kill", true) \
			and _has_event("ALICE", "last one standing", true),
		"firewater_sudden_death": _sudden.has("shown") and _sudden.has("fire") and fire_points.size() >= 2,
		"firewater_kill_ends_round": fire_points.size() >= 1 and fire_points[0].points.get(-1, 0) == 2 and fire_points[0].points.get(0, 0) == 0,
		# BOB spills every pour (the house gun) and smashes in slide round 2 (the barkeep); ALICE never.
		"pour_spiller_shot_each_round": _shots_fired.filter(func(s): return s.game == "SteadyPour" and s.who == "BOB").size() == ROUNDS,
		"slide_smasher_shot": _shots_fired.any(func(s): return s.game == "SlideTheGlass" and s.who == "BOB" and s.round == 2),
		"careful_player_never_shot": not _shots_fired.any(func(s): return s.who == "ALICE"),
		"firewater_falling_item_stuns": _push.has("stunned"),
		"firewater_push_knocks_back": float(_push.get("moved", 0.0)) > 1.0,
		"firewater_push_knocks_item_loose": _push.get("held_before", false) and _push.get("dropped", false),
		"firewater_push_kill_is_pushers": fire_points.size() == 3 and fire_points[2].points.get(-1, 0) == 2 \
			and fire_points[2].points.get(0, 0) == 0,
	}
	var passed := outcome == "completed" and not checks.values().has(false)
	var report := {"outcome": outcome, "passed": passed, "checks": checks, "results": _results,
		"points": _points, "callouts": _callouts, "screenshots": _shots, "log": _log}
	var f := FileAccess.open("user://malort_minigame_test.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	_note("DONE %s passed=%s" % [outcome, passed])
	get_tree().quit.call_deferred()


## The drinking screen at its fullest: four players with long names, long reasons and a give turn.
func _stress_shot() -> void:
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().create_timer(1.0).timeout
	var reasons := "spilled x2, blank round, glass off the end, last place"
	get_parent().drinking._overlay.show_state({
		"title": "LAST CALL",
		"lines": [
			{"name": "XX_PARTYMONSTER_9000_XX", "action": "FINISH YOUR DRINK", "reasons": reasons, "big": true},
			{"name": "BOB", "action": "DRINK 5, GIVE 2", "reasons": "perfect pour, spilled", "big": false},
			{"name": "CAROLINE", "action": "DRINK 2", "reasons": "last place", "big": false},
			{"name": "ALICE", "action": "GIVE 4", "reasons": "perfect pour x2, winner", "big": false},
		],
		"give": {"giver": "ALICE", "remaining": 3, "targets": ["XX_PARTYMONSTER_9000_XX", "BOB", "CAROLINE"], "index": 1,
			"seconds": 12, "hint": "LEFT/RIGHT choose  -  READY gives a sip"},
	})
	await get_tree().create_timer(0.3).timeout
	var path := "user://malort_shot_drinks_stress.png"
	get_viewport().get_texture().get_image().save_png(path)
	_shots.append(ProjectSettings.globalize_path(path))
