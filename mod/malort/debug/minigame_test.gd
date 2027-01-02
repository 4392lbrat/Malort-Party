extends Node
## Test harness for Malort's own minigames (inert unless launched with `-- --malort-minigame-test`).
## Plays a local session of Steady Pour then Slide the Glass (2 rounds each) with two fake players,
## pressing the button through BarMinigame.debug_inputs:
##   ALICE aims for a perfect result every round; BOB overdoes it (spills) or never plays.
##   Slide the Glass is last one standing: round 1 opens with a slide nobody takes (all tied: they
##   slide again), then BOB is shot; in a full lobby CARL aims a little short, so he goes last.
## Then one round of Firewater: both run (ArenaMinigame.debug_inputs), then BOB stands still while
## ALICE (debug/arena_bot.gd) fetches vodka and matches and throws them at him until he burns to
## death: 2-0 (kill + last one standing), with the burned / kill / last-one-standing drink events.
## Round 2 skips straight to sudden death, which must light puddles and end the round.
## Round 3: a matchbox drops on BOB (stunned), he's handed it and soaked, and ALICE pushes him into a
## fire nobody lit: he drops it, slides back and burns, and the kill is ALICE's.
## Then two rounds of Shot Roulette: ALICE follows the water and locks in first while BOB picks a Malort
## and dies of it; then nobody finds the water, everyone dies and the barkeep drinks it. The barkeep's
## hands must stay on the bottle and the cups.
## Then two rounds of Bootlegging: ALICE only moves while the fed has his back turned, grabs whiskey
## and reaches the truck first; BOB never stops in round 1 (shot), and in round 2 ALICE shoves him
## into the searchlight (shot, and the kill is hers). Round 2 opens with a brace drill: BOB shoves
## ALICE, who braces in time (he bounces back), then again while she braces too early and mashes it
## (the cooldown eats the mash): she goes flying.
## Then two rounds of Mash Tun. Round 1, a drill: ALICE hops; then BOB is put on her cask in front of
## her and she shoves him into the mash (a life); he swims back and climbs out; she shoves him in
## again (another) and he stays put till his time runs out (his last: her kill, 2-0). Round 2: ALICE
## is put on the first float to waterlog and everyone else on ones that stay. She goes in with it,
## waits to be fished out, then walks off into the mash till she's out of lives; BOB wins.
## Writes user://malort_minigame_test.json. Without --headless it also saves screenshots
## (user://malort_shot_*.png) so the scenes can be checked by eye.
##
## --malort-players=4: a full lobby, for screenshots (crowding, framing). CARL plays like ALICE and
## DANA like BOB (in Bootlegging round 1); Firewater is one round, cut short by sudden death. Only
## the flow is checked. In Mash Tun round 1 ALICE, BOB and CARL crowd onto one float, which sinks,
## then walk off into the mash till they're out of lives; in round 2 all but DANA do. DANA wins both.

const TIMEOUT_MS: int = 12 * 60 * 1000
const FOUR: Dictionary = {-1: "ALICE", 0: "BOB", 1: "CARL", 2: "DANA"}
const CAREFUL: Array = [-1, 1]  # play to win (ALICE, CARL)
const RECKLESS: Array = [0, 2]  # spill, smash, follow the Malort (BOB, DANA)

var PLAYERS: Dictionary = {-1: "ALICE", 0: "BOB"}
var _four := false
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
var _arrow_pages: Array = []  # the page a click on the briefing's right arrow went to, from page 1 (index 0)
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
var _downed: Array = []  # Shot Roulette: {round, who, malort, grab (hand off the shot, m)} per shot downed
var _roulette: Dictionary = {}  # Shot Roulette: what the harness saw this round
var _hand_miss: Array = []  # Shot Roulette: {round, miss}: the barkeep's hands, furthest off their goal
var _bootleg: Dictionary = {}  # Bootlegging: what the harness saw this round
var _bootleg_shot: Array = []  # Bootlegging: {round, who} for everyone the fed shot
var _bootleg_out: Array = []  # Bootlegging: {round, who, points} for everyone who reached the truck
var _drill: Dictionary = {}  # Bootlegging round 2: the brace drill (see the header)
var _mash: Dictionary = {}  # Mash Tun: the drill's steps and what was seen (see the header)
var _mash_seen: Array = []  # Mash Tun: {round, what ("in"/"out"), who, by, ms}
var _slide_throw: Dictionary = {}  # Slide the Glass: the throw being driven ("round:throw") and when it began
var _slide_judged: Array = []  # Slide the Glass: {round, throw, shot (names), tie}


func _ready() -> void:
	if "--malort-players=4" in OS.get_cmdline_user_args():
		_four = true
		PLAYERS = FOUR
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
	playlist.append(MinigameListResource.create(Globals.MinigameIdentifier["Firewater"], 1 if _four else 3))
	playlist.append(MinigameListResource.create(Globals.MinigameIdentifier["ShotRoulette"], ROUNDS))
	playlist.append(MinigameListResource.create(Globals.MinigameIdentifier["Bootlegging"], ROUNDS))
	playlist.append(MinigameListResource.create(Globals.MinigameIdentifier["MashTun"], ROUNDS))
	for arg in OS.get_cmdline_user_args():  # dev: --malort-only=ShotRoulette,... (other games' checks fail)
		if arg.begins_with("--malort-only="):
			var keep: PackedStringArray = arg.trim_prefix("--malort-only=").split(",")
			playlist = playlist.filter(func(m): return Globals.MinigameIdentifier.find_key(m.game_identifier) in keep)
	Globals.session_playlist = playlist
	PlayerManager.player_presences.clear()
	var suits := ["red", "blue", "green", "yellow"]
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
	if mg.has_signal("drank"):
		mg.drank.connect(func(id: int, malort: bool) -> void:
			_downed.append({"round": mg.round_number, "who": PLAYERS.get(id, "BARKEEP"), "malort": malort,
				"grab": float(mg.grab_miss.get(id, 1.0))})
			_note("ShotRoulette round %d: %s downed the %s (hand %.3f m off the shot)" % [mg.round_number, PLAYERS.get(id, "BARKEEP"),
				"Malort" if malort else "water", mg.grab_miss.get(id, -1.0)])
			if id != mg.NO_ID:
				_screenshot("ShotRoulette_r%d_dead" % mg.round_number, 1.6))
		mg.player_scores_finalized.connect(func(_points: Dictionary) -> void:  # the reveal
			for shot in [["reveal", 0.5], ["slide", 1.3], ["sip", 2.2], ["gag", 3.0]]:
				_screenshot("ShotRoulette_r%d_%s" % [mg.round_number, shot[0]], shot[1]))
	if mg.has_signal("judged"):  # Slide the Glass
		mg.judged.connect(func(n: int, shot: Array, tie: bool) -> void:
			var names: Array = shot.map(func(id): return PLAYERS.get(id, id))
			names.sort()
			_slide_judged.append({"round": mg.round_number, "throw": n, "shot": names, "tie": tie})
			_note("SlideTheGlass round %d throw %d: shot %s%s" % [mg.round_number, n, names, " (all tied)" if tie else ""])
			if not shot.is_empty():
				_screenshot("SlideTheGlass_r%d_t%d_shot" % [mg.round_number, n], 0.9))
	if mg.has_signal("went_in"):  # Mash Tun
		mg.went_in.connect(func(id: int, by: int) -> void:
			var entry := {"round": mg.round_number, "what": "in", "who": PLAYERS.get(id, id), "by": PLAYERS.get(by, ""),
				"ms": Time.get_ticks_msec()}
			_mash_seen.append(entry)
			(func() -> void: entry["lives"] = int(mg.lives.get(id, -1))).call_deferred()  # after the life it cost
			_note("MashTun round %d: %s went in (shoved by %s)" % [mg.round_number, PLAYERS.get(id, id), PLAYERS.get(by, "nobody")])
			var ins := _mash_seen.filter(func(m): return m.round == mg.round_number and m.what == "in").size()
			if ins == 1:
				_screenshot("MashTun_r%d_in" % mg.round_number, 0.5)
			elif ins == 2 and mg.round_number == 1 and not _four:
				_screenshot("MashTun_r1_drowning", 2.4))
		mg.climbed_out.connect(func(id: int) -> void:
			_mash_seen.append({"round": mg.round_number, "what": "out", "who": PLAYERS.get(id, id), "by": "", "ms": Time.get_ticks_msec()})
			_note("MashTun round %d: %s climbed out" % [mg.round_number, PLAYERS.get(id, id)]))
		mg.fished_out.connect(func(id: int) -> void:
			_mash_seen.append({"round": mg.round_number, "what": "fished", "who": PLAYERS.get(id, id), "by": "", "ms": Time.get_ticks_msec()})
			_note("MashTun round %d: %s fished out (%d lives)" % [mg.round_number, PLAYERS.get(id, id), int(mg.lives.get(id, -1))])
			if not _mash.has("fished_shot"):
				_mash["fished_shot"] = true
				_screenshot("MashTun_r%d_fished" % mg.round_number, 0.6))
		mg.surged.connect(func(index: int) -> void:
			_note("MashTun round %d: surge %d (level %.2f)" % [mg.round_number, index + 1, mg.level])
			if index == 0:
				_screenshot("MashTun_r%d_surge" % mg.round_number, mg.WARN_S + 1.0)
				get_tree().create_timer(mg.WARN_S + mg.RISE_S + 0.3).timeout.connect(func() -> void:
					if is_instance_valid(mg):
						_mash["r%d_level_after" % mg.round_number] = mg.level))
	if mg.has_signal("bartender_shot"):
		mg.bartender_shot.connect(func(id: int) -> void:
			_shots_fired.append({"game": String(mg.name), "round": mg.round_number, "who": PLAYERS.get(id, id)})
			_note("%s round %d: %s was shot" % [mg.name, mg.round_number, PLAYERS.get(id, id)])
			_screenshot("%s_r%d_shot" % [mg.name, mg.round_number], 0.03)
			_screenshot("%s_r%d_dead" % [mg.name, mg.round_number], 2.2))
	if mg.has_signal("shot_by_fed"):
		mg.shot_by_fed.connect(func(id: int) -> void:
			_bootleg_shot.append({"round": mg.round_number, "who": PLAYERS.get(id, id)})
			_note("Bootlegging round %d: the fed shot %s" % [mg.round_number, PLAYERS.get(id, id)])
			if _bootleg_shot.filter(func(s): return s.round == mg.round_number).size() == 1:
				_screenshot("Bootlegging_r%d_shot" % mg.round_number, 0.05)
				_screenshot("Bootlegging_r%d_dead" % mg.round_number, 1.5))
		mg.escaped.connect(func(id: int, points: int) -> void:
			_bootleg_out.append({"round": mg.round_number, "who": PLAYERS.get(id, id), "points": points})
			_note("Bootlegging round %d: %s reached the truck for %d" % [mg.round_number, PLAYERS.get(id, id), points])
			if _bootleg_out.filter(func(s): return s.round == mg.round_number).size() == 1:
				_screenshot("Bootlegging_r%d_truck" % mg.round_number, 0.8))
		mg.shove_started.connect(func(id: int) -> void:
			if id == 0 and _drill.has("step"):
				_drill["windup_ms"] = Time.get_ticks_msec()
				if not _drill.has("looked"):  # side on: BOB drawing back, ALICE braced
					_drill["looked"] = true
					var mid := func(): return (mg.players[0].global_position + mg.players[-1].global_position) / 2.0 + Vector3(0, 1.2, 0)
					_look(mg, mid, Vector3(4.8, 0.6, 0.3), "Bootlegging_brace", 0.25))
		mg.braced.connect(func(id: int) -> void:
			if id == -1 and _drill.has("step"):
				_drill["braces"] = int(_drill.get("braces", 0)) + 1)
		mg.shove_landed.connect(func(pusher: int, hits: Array, braced_by: int) -> void:
			if pusher != 0 or not _drill.has("step") or _drill.has("done"):
				return
			var landed: Array = _drill.get("landed", [])
			landed.append({"hits": hits.map(func(h): return PLAYERS.get(h, h)), "braced_by": PLAYERS.get(braced_by, ""),
				"bob_z": mg.players[0].position.z, "alice_z": mg.players[-1].position.z})
			_drill["landed"] = landed
			_drill["landed_ms"] = Time.get_ticks_msec()
			_note("Bootlegging drill: BOB's shove %d landed: hits %s, braced by %s" % [landed.size(), landed[-1].hits, landed[-1].braced_by])
			if landed.size() == 1:
				_screenshot("Bootlegging_r2_braced", 0.15))
		mg.phase_changed.connect(func(p: int) -> void:
			if _bootleg.get("round", 0) != mg.round_number:
				_bootleg = {"round": mg.round_number}
			_bootleg["phase"] = p
			_bootleg["phase_ms"] = Time.get_ticks_msec()
			if p == mg.FREEZE and not _bootleg.has("freeze_shot"):
				_bootleg["freeze_shot"] = true
				_screenshot("Bootlegging_r%d_freeze" % mg.round_number, 0.5)
				if mg.round_number == 1:  # the fed with his light on, and ALICE holding still with her whiskey
					_look(mg, func(): return mg._fed.global_position + Vector3(0, 1.0, 0), Vector3(1.5, 0.6, 3.5), "Bootlegging_fed", 0.8)
					_look(mg, func(): return mg.players[-1].global_position + Vector3(0, 0.9, 0), Vector3(1.6, 0.8, 2.2), "Bootlegging_alice", 1.2)
			elif p == mg.SNEAK and _bootleg.has("freeze_shot") and not _bootleg.has("sneak_shot"):
				_bootleg["sneak_shot"] = true
				_screenshot("Bootlegging_r%d_sneak" % mg.round_number, 1.2))


func _on_minigame_state(state_name: StringName, mg: Node) -> void:
	if state_name == &"Play":
		_play_started_ms = Time.get_ticks_msec()
		_note("%s round %d: play (params %s)" % [mg.name, mg.round_number, mg.params])
		_screenshot("%s_r%d_play" % [mg.name, mg.round_number], 2.0)
		if mg.name == "ShotRoulette":
			_roulette = {}
			for shot in [["pour", mg.POUR_FROM + mg.POUR_EACH + mg.MOVE_S + mg.TIP_S + 0.1], ["covered", mg.cover_at() + 0.5],
					["shuffle_start", mg.shuffle_at() + 0.12], ["shuffle", mg.shuffle_at() + 0.9]]:
				_screenshot("ShotRoulette_r%d_%s" % [mg.round_number, shot[0]], shot[1])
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
	if Time.get_ticks_msec() - _start_ms > TIMEOUT_MS * (1.5 if _four else 1.0):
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


## Clicks the briefing's right arrow once (it should turn one page), then screenshots the later
## pages (how to play, and anything after it), plus the end of any page that scrolls.
func _briefing_pages(briefing, name: String) -> void:
	_paging = true
	await get_tree().create_timer(1.7).timeout
	briefing.button_page_right.pressed.emit()  # as a mouse click does
	_arrow_pages.append(briefing.active_page_index)
	while briefing.active_page_index > 0:
		briefing.page_left_pressed()
	if DisplayServer.get_name() == "headless":
		_paging = false
		return
	for page in range(1, briefing.active_num_of_total_pages):
		briefing.page_right_pressed()
		await get_tree().create_timer(0.4).timeout
		var path := "user://malort_shot_%s_p%d.png" % [name, page + 1]
		get_viewport().get_texture().get_image().save_png(path)
		_shots.append(ProjectSettings.globalize_path(path))
		if briefing.can_scroll():
			briefing.scroll_to(999)
			await get_tree().create_timer(0.3).timeout
			path = "user://malort_shot_%s_p%d_end.png" % [name, page + 1]
			get_viewport().get_texture().get_image().save_png(path)
			_shots.append(ProjectSettings.globalize_path(path))
	while briefing.active_page_index > 0:
		briefing.page_left_pressed()
	_paging = false


## ALICE: aim for perfect. BOB: in Steady Pour, spill (round 1) then stop just over the line
## (round 2); in Slide the Glass, never press (round 1), then hold forever (round 2).
func _drive(mg: Node) -> void:
	var t := (Time.get_ticks_msec() - _play_started_ms) / 1000.0
	var careful := CAREFUL.filter(func(id): return PLAYERS.has(id))
	var reckless := RECKLESS.filter(func(id): return PLAYERS.has(id))
	if mg.name == "SteadyPour":
		# Round 1 BOB holds until it overflows (SPILLED); round 2 he stops a little over the line,
		# under the brim (OVER). Both get him shot. ALICE stops safely under the line.
		var line: float = mg.params.target - mg.params.drip
		for id in reckless:
			if mg.round_number == 1:
				mg.debug_inputs[id] = t > 0.3
			else:
				mg.debug_inputs[id] = t > 0.3 and mg._level.get(id, 0.0) < line + 0.06
		for id in careful:
			if t > 0.5 and not mg.is_done(id):
				mg.debug_inputs[id] = mg._level.get(id, 0.0) < line - 0.02
	elif mg.name == "SlideTheGlass":
		# Round 1's first slide: nobody slides (all tied: again). BOB: never slides in round 1; holds
		# forever in round 2 (the auto-release: HELD TOO LONG, smashed).
		if _slide_throw.get("key", "") != "%d:%d" % [mg.round_number, mg.throw_number]:
			_slide_throw = {"key": "%d:%d" % [mg.round_number, mg.throw_number], "ms": Time.get_ticks_msec()}
		var tt := (Time.get_ticks_msec() - int(_slide_throw.ms)) / 1000.0
		var sit_out: bool = mg.round_number == 1 and mg.throw_number == 1
		for id in reckless:
			mg.debug_inputs[id] = mg.round_number >= 2 and tt > 0.3
		for id in careful:
			mg.debug_inputs[id] = false
			if tt > 0.5 and not mg.is_done(id) and not sit_out:
				# ALICE: let go just short of the edge (power only climbs, so release on the way up);
				# CARL a little shorter, so he's shot once only the two of them are left.
				var want: float = (0.95 / mg.params.slick - 0.2) / 0.95 - (0.15 if id == 1 else 0.0)
				mg.debug_inputs[id] = mg._power.get(id, 0.0) < want - 0.04
	elif mg.name == "Bootlegging":
		_drive_bootleg(mg)
	elif mg.name == "MashTun":
		_drive_mash(mg, t)
	elif mg.name == "ShotRoulette":
		_drive_roulette(mg)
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
		if t < 2.5:  # both run: ALICE right, BOB away from the camera (CARL left, DANA towards it)
			mg.debug_inputs[-1] = {"move": Vector2(1, 0)}
			mg.debug_inputs[0] = {"move": Vector2(0, -1)}
			if _four:
				mg.debug_inputs[1] = {"move": Vector2(-1, 0)}
				mg.debug_inputs[2] = {"move": Vector2(0, 1)}
			return
		for id in PLAYERS:
			if id != -1:
				mg.debug_inputs[id] = {"move": Vector2.ZERO}
		if _four and t > 25.0 and not mg._time_up:  # a full lobby: sudden death ends it
			mg._deadline_ms = 0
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


## Shot Roulette. Until the pick opens: how far the barkeep's hands get from the bottle and the cups.
## Round 1: ALICE (and CARL) follow the water, ALICE locking in first; BOB (and DANA) pick a Malort.
## Round 2: everyone picks a Malort, so everyone dies and the barkeep drinks the water.
func _drive_roulette(mg: Node) -> void:
	if not mg.picking():
		var part := "pour" if mg._time() < mg.cover_at() else "shuffle"
		if mg.keep_hand_miss() > float(_roulette.get(part, 0.0)):
			_roulette[part + "_at"] = "t=%.2f x=%.2f L=%s R=%s" % [mg._time(), mg._keep.position.x, _ik_world(mg._keep_rig, "L"), _ik_world(mg._keep_rig, "R")]
		_roulette[part] = maxf(float(_roulette.get(part, 0.0)), mg.keep_hand_miss())
		_roulette["miss"] = maxf(float(_roulette.get("miss", 0.0)), mg.keep_hand_miss())
		if mg.keep_hands_crossed() > float(_roulette.get("crossed", 0.0)):
			_roulette["crossed"] = mg.keep_hands_crossed()
			_roulette["crossed_at"] = "t=%.2f x=%.2f L=%s R=%s" % [mg._time(), mg._keep.position.x, _ik_world(mg._keep_rig, "L"), _ik_world(mg._keep_rig, "R")]
		return
	var n: int = mg.params.cups
	var safe: int = mg.safe_slot()
	if not _roulette.has("pick_ms"):
		_roulette["pick_ms"] = Time.get_ticks_msec()
		_hand_miss.append({"round": mg.round_number, "miss": _roulette.get("miss", 0.0), "crossed": _roulette.get("crossed", 0.0)})
		_note("ShotRoulette round %d: barkeep's hands at most %.3f m off (pour %.3f, shuffle %.3f)" % [mg.round_number,
			_roulette.get("miss", 0.0), _roulette.get("pour", 0.0), _roulette.get("shuffle", 0.0)])
		_note("  worst: pour %s; shuffle %s" % [_roulette.get("pour_at", "-"), _roulette.get("shuffle_at", "-")])
		_note("  hands crossed by up to %.3f m (%s)" % [_roulette.get("crossed", 0.0), _roulette.get("crossed_at", "-")])
		var first: bool = mg.round_number == 1
		mg.debug_cursor[-1] = safe if first else (safe + 1) % n
		mg.debug_cursor[0] = (safe + 1) % n if first else (safe + 2) % n
		if _four:  # CARL finds the water with ALICE in round 1; DANA never does
			mg.debug_cursor[1] = safe if first else (safe + 1) % n
			mg.debug_cursor[2] = (safe + n - 1) % n
		_screenshot("ShotRoulette_r%d_pick" % mg.round_number, 0.9)
	var t := (Time.get_ticks_msec() - int(_roulette.pick_ms)) / 1000.0
	var lock_at := {-1: 1.2, 1: 1.6, 0: 2.0, 2: 2.4}  # ALICE first
	for id in PLAYERS:
		mg.debug_inputs[id] = t > lock_at[id] and mg._cursor.get(id) == mg.debug_cursor[id]


## Bootlegging. Careful players (ALICE, CARL) only move while the fed's back is turned, grabbing
## bottles in the lane on the way to the truck. Round 1: the reckless (BOB, DANA) never stop, so they
## get shot. Round 2: everyone is careful, but each time the fed starts turning ALICE steps up right
## behind BOB, and once the light is on she shoves him into it: his death is hers.
func _drive_bootleg(mg: Node) -> void:
	var sneaking: bool = mg.phase == mg.SNEAK
	var careful := CAREFUL.filter(func(id): return PLAYERS.has(id))
	if mg.round_number >= 2:
		careful = PLAYERS.keys()
	for id in PLAYERS:
		var p: Node3D = mg.players.get(id)
		if p == null or not p.alive or mg.escaped_ids.has(id):
			continue
		var go: bool = sneaking or not id in careful
		mg.debug_inputs[id] = {"move": _bootleg_heading(mg, p) if go else Vector2.ZERO}
	if mg.round_number == 2 and not _drill.has("done") and mg.is_alive(0) and mg.is_alive(-1):
		_brace_drill(mg)
		return
	if mg.round_number < 2 or _bootleg.has("pushed") or not mg.is_alive(0) or not mg.is_alive(-1):
		return
	var alice: Node3D = mg.players[-1]
	var bob: Node3D = mg.players[0]
	if mg.escaped_ids.has(0) or mg.escaped_ids.has(-1):
		return
	if mg.phase == mg.WARN and _bootleg.get("placed_ms", 0) < int(_bootleg.phase_ms):
		_bootleg["placed_ms"] = Time.get_ticks_msec()
		_place(alice, bob.position + Vector3(0, 0, 0.8), PI)  # right behind him, facing up the alley
	elif mg.phase == mg.FREEZE and _bootleg.get("placed_ms", 0) > 0 \
			and Time.get_ticks_msec() - int(_bootleg.phase_ms) > 700:
		_bootleg["pushed"] = true
		mg.debug_inputs[-1] = {"move": Vector2.ZERO, "action": true}
		_note("Bootlegging: ALICE shoved BOB under the light")
		_screenshot("Bootlegging_r2_shove", 0.1)


## Bootlegging round 2, while the fed's back is first turned: BOB, right behind ALICE, shoves her
## twice. The first time she braces 150 ms into his wind-up (it bounces). The second time she braces
## as he starts (too early: it's over before he lands) and again 150 ms in (too soon after the last
## one, so it doesn't count).
func _brace_drill(mg: Node) -> void:
	var alice: Node3D = mg.players[-1]
	var bob: Node3D = mg.players[0]
	var now := Time.get_ticks_msec()
	mg.debug_inputs[-1] = {"move": Vector2.ZERO}
	mg.debug_inputs[0] = {"move": Vector2.ZERO}
	var landed: Array = _drill.get("landed", [])
	var step: int = _drill.get("step", 0)
	if step == 0 and mg.phase == mg.SNEAK and now - _play_started_ms > 200:
		_drill["step"] = 1
		_place(bob, alice.position + Vector3(0, 0, 0.8), PI)
		mg.debug_inputs[0]["action"] = true
	elif step == 1 and _drill.has("windup_ms") and now - int(_drill.windup_ms) >= 150:
		_drill["step"] = 2
		mg.debug_inputs[-1]["brace"] = true  # in time
	elif step == 2 and landed.size() == 1 and now - int(_drill.landed_ms) >= 600:
		_drill["bob_back_z"] = bob.position.z  # where the bounce sent him
		_drill["step"] = 3
	elif step == 3 and now - int(_drill.landed_ms) >= 1250:
		_drill["step"] = 4
		_drill.erase("windup_ms")
		_place(bob, alice.position + Vector3(0, 0, 0.8), PI)
		mg.debug_inputs[0]["action"] = true
		mg.debug_inputs[-1]["brace"] = true  # too early
	elif step == 4 and _drill.has("windup_ms") and now - int(_drill.windup_ms) >= 150:
		_drill["step"] = 5
		mg.debug_inputs[-1]["brace"] = true  # mashed: still cooling down
	elif step == 5 and landed.size() == 2 and now - int(_drill.landed_ms) >= 400:
		_drill["done"] = true
		_drill["phase_at_end"] = mg.phase


## Where a Bootlegging bot heads: the nearest bottle ahead in the middle lane, else the truck.
func _bootleg_heading(mg: Node, p: Node3D) -> Vector2:
	var goal := Vector3(clampf(p.position.x, -1.5, 1.5), 0, mg.FINISH_Z - 2.0)
	var best := 1e9
	for i in mg.bottles:
		var b: Vector3 = mg.bottles[i].position
		if absf(b.x) > 2.2 or b.z > p.position.z + 0.3 or absf(b.x - p.position.x) > 2.5:
			continue
		var d := _flat_distance(b, p.position)
		if d < best:
			best = d
			goal = b
	var to := Vector2(goal.x - p.position.x, goal.z - p.position.z)
	return to.normalized() if to.length() > 0.05 else Vector2.ZERO


## Mash Tun (see the header). Everyone stands still unless the drill moves them.
func _drive_mash(mg: Node, t: float) -> void:
	for id in PLAYERS:
		mg.debug_inputs[id] = {"move": Vector2.ZERO}
	if _mash.get("round", 0) != mg.round_number:
		_mash = {"round": mg.round_number, "step": 0, "r1_level_after": _mash.get("r1_level_after", -1.0),
			"hop_air": _mash.get("hop_air", false), "hop_landed": _mash.get("hop_landed", false)}
	var ids: Array = mg.player_ids.duplicate()
	ids.sort()
	var keeper: int = ids.back()  # BOB, or DANA in a full lobby: never walks off
	var went_in := func(id: int) -> bool:
		return _mash_seen.any(func(m): return m.round == mg.round_number and m.what == "in" and m.who == PLAYERS.get(id, id))
	if mg.round_number != 1:
		if t > 0.5 and not _mash.has("placed"):  # ALICE on the first to waterlog, the rest on keepers
			_mash["placed"] = true
			var logged: Array = mg.params.logged
			var keep: Array = range(mg.casks.size()).filter(func(i): return not i in logged)
			for k in ids.size():
				var c: int = logged[0] if ids[k] == -1 else keep[k % keep.size()]
				_put(mg, ids[k], mg.casks[c].position + Vector3.UP * 0.05, 0.0)
		if _mash.has("placed"):  # ALICE once the mash has had her; everyone else but the keeper at once
			for id in ids:
				if id != keeper and (id != -1 or went_in.call(id)):
					_walk_off(mg, id)
		return
	if _four:
		if t > 1.0 and not _mash.has("crowded"):  # three on ALICE's cask: it goes under them
			_mash["crowded"] = true
			var c: int = mg._cask_under(mg.players[-1].position)
			if c >= 0:
				for k in 3:
					var a := TAU * k / 3.0
					_put(mg, [-1, 0, 1][k], mg.casks[c].position + Vector3(sin(a) * 0.3, 0.05, cos(a) * 0.3), a)
				_screenshot("MashTun_r1_crowd", 0.5)
		for id in [-1, 0, 1]:  # then they walk off till they're out of lives
			if went_in.call(id):
				_walk_off(mg, id)
		return
	var alice: Node3D = mg.players[-1]
	var bob: Node3D = mg.players[0]
	if alice.net_state == 1:  # AIR
		_mash["hop_air"] = true
	elif _mash.hop_air and alice.net_state == 0 and mg._cask_under(alice.position) >= 0:
		_mash["hop_landed"] = true
	var now := Time.get_ticks_msec()
	match int(_mash.step):
		0:  # ALICE hops on the spot (held a moment: the hop is read on physics frames)
			if t > 0.4:
				mg.debug_inputs[-1] = {"move": Vector2.ZERO, "hop": t < 0.55}
				if t >= 0.55:
					_mash["step"] = 1
		1, 4:  # once she's down: BOB in front of her on her cask, both facing out from the middle
			if t > 1.6 and alice.net_state == 0 and now - int(_mash.get("step_ms", 0)) > 800:
				var c: int = mg._cask_under(alice.position)
				if c < 0:
					c = mg._cask_under(bob.position)
				if c >= 0:
					var top: Vector3 = mg.casks[c].position
					var out := Vector3(top.x, 0, top.z).normalized()
					var facing := atan2(out.x, out.z)
					_put(mg, -1, top - out * 0.25 + Vector3.UP * 0.05, facing)
					_put(mg, 0, top + out * 0.3 + Vector3.UP * 0.05, facing)
					_mash["cask"] = c
					_mash["step"] = int(_mash.step) + 1
					_mash["step_ms"] = now
					if int(_mash.step) == 2:
						_screenshot("MashTun_r1_lineup", 0.2)
		2, 5:  # she shoves
			if now - int(_mash.step_ms) > 300:
				mg.debug_inputs[-1] = {"move": Vector2.ZERO, "action": true}
				_mash["step"] = int(_mash.step) + 1
				_mash["step_ms"] = now
		3:  # BOB, in the mash, swims back to the cask and climbs out
			var ins := _mash_seen.filter(func(m): return m.round == 1 and m.what == "in" and m.who == "BOB").size()
			if ins < 1:
				return
			if _mash_seen.any(func(m): return m.round == 1 and m.what == "out" and m.who == "BOB"):
				_mash["step"] = 4
				_mash["step_ms"] = now
				_screenshot("MashTun_r1_climbed", 0.3)
				return
			if bob.net_state == 3:  # CLIMB
				return
			if not mg.climb_target(0, bob.position).is_empty():
				mg.debug_inputs[0] = {"move": Vector2.ZERO, "hop": (now / 150) % 2 == 0}  # tap, tap
			else:
				var to: Vector3 = mg.casks[int(_mash.cask)].position - bob.position
				mg.debug_inputs[0] = {"move": Vector2(to.x, to.z).normalized()}
		_:  # BOB stays in and drowns
			pass


## Mash Tun drill: a player on their feet walks out toward the wall and into the mash (along the
## ring instead near a wall ledge, which would stop them); in the mash they wait to be fished out.
func _walk_off(mg: Node, id: int) -> void:
	var p: Node3D = mg.players.get(id)
	if p == null or not p.alive or p.net_state != 0:
		return
	var out := Vector2(p.position.x, p.position.z).normalized()
	var angle := atan2(out.x, out.y)
	for l in mg.LEDGES:
		if absf(angle_difference(angle, deg_to_rad(float(l[0])))) < deg_to_rad(40.0):
			out = Vector2(out.y, -out.x)
	mg.debug_inputs[id] = {"move": out}


## Mash Tun drill: put a player at `at`, facing `facing` (radians).
func _put(mg: Node, id: int, at: Vector3, facing: float) -> void:
	var p: Node3D = mg.players[id]
	p.position = at
	p.velocity = Vector3.ZERO
	p.knock_velocity = Vector3.ZERO
	p.net_facing = facing
	p.pivot.rotation.y = facing


func _event_count(game: String, who: String, reason: String, give: bool) -> int:
	return _events.filter(func(e): return e.game == game and e.who == who and e.reason == reason and e.give == give).size()


## Firewater round 3 (see the header). Items stop respawning so nothing else lands on anyone.
func _drive_push(mg: Node, t: float) -> void:
	for id in PLAYERS:
		mg.debug_inputs[id] = {"move": Vector2.ZERO}
	var alice: Node3D = mg.players[-1]
	var bob: Node3D = mg.players[0]
	if t > 0.5 and not _push.has("setup"):
		_push["setup"] = true
		for kind in mg._respawn_left:
			mg._respawn_left[kind] = 9999.0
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


## A one-frame close-up: a camera `offset` from where `at` (a Callable) says, looking at it.
func _look(mg: Node, at: Callable, offset: Vector3, name: String, delay: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().create_timer(delay).timeout
	if not is_instance_valid(mg):
		return
	var old := get_viewport().get_camera_3d()
	var cam := Camera3D.new()
	cam.fov = 40
	mg.add_child(cam)
	var target: Vector3 = at.call()
	cam.look_at_from_position(target + offset, target)
	cam.make_current()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var path := "user://malort_shot_%s.png" % name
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
	var roulette_points := _points.filter(func(p): return p.game == "ShotRoulette")
	var bootleg_points := _points.filter(func(p): return p.game == "Bootlegging")
	var mash_points := _points.filter(func(p): return p.game == "MashTun")
	var mash_in := func(r: int) -> Array: return _mash_seen.filter(func(m): return m.round == r and m.what == "in")
	var landed: Array = _drill.get("landed", [])
	var alice_r2_truck: int = _bootleg_out.filter(func(s): return s.round == 2 and s.who == "ALICE").reduce(func(a, s): return a + s.points, 0)  # + 1 for the shove
	var checks := {
		"briefing_arrow_turns_one_page": not _arrow_pages.is_empty() and _arrow_pages.all(func(p): return p == 1),
		"both_games_all_rounds": pour_points.size() == ROUNDS and slide_points.size() == ROUNDS,
		"alice_wins_every_round": (pour_points + slide_points).all(func(p): return p.points.get(-1, 0) == 1 and p.points.get(0, 0) == 0),
		"bob_spills": "SPILLED!" in texts,
		"bob_over_the_line": "OVER!" in texts,
		"bob_never_slid": "NEVER SLID" in texts,
		"bob_held_too_long": "HELD TOO LONG" in texts,
		"alice_close": _results.filter(func(r): return r.id == -1 and r.game in ["SteadyPour", "SlideTheGlass"]).all(func(r): return "PERFECT" in r.text or "%" in r.text or "CM SHORT" in r.text),
		"drink_callouts_for_events": "spilled" in calls and "over the line" in calls and ("perfect pour" in calls or "perfect slide" in calls or "%" in texts),
		"firewater_players_ran": _arena_moved.size() == 2 and _arena_moved.values().all(func(d): return d > 2.0),
		"firewater_alice_picked_up": _arena_picked,
		"firewater_throw_hit_bob": _arena_throws.any(func(th): return th.hit == 0 and th.by == -1),
		"firewater_bob_wet_or_singed": "BOB wet" in _arena_states or "BOB singed" in _arena_states,
		"firewater_bob_burned": "BOB burning" in _arena_states,
		"firewater_drink_events": _has_event("BOB", "burned", false) and _has_event("ALICE", "kill", true) \
			and _has_event("ALICE", "last one standing", true),
		"firewater_sudden_death": _sudden.has("shown") and _sudden.has("fire") and fire_points.size() >= 2,
		"firewater_kill_ends_round": fire_points.size() >= 1 and fire_points[0].points.get(-1, 0) == 2 and fire_points[0].points.get(0, 0) == 0,
		# BOB spills or overpours every pour (the house gun) and smashes in slide round 2 (the barkeep); ALICE never.
		"pour_spiller_shot_each_round": _shots_fired.filter(func(s): return s.game == "SteadyPour" and s.who == "BOB").size() == ROUNDS,
		"slide_smasher_shot": _shots_fired.any(func(s): return s.game == "SlideTheGlass" and s.who == "BOB" and s.round == 2),
		# Slide the Glass: round 1 opens with an all-tied slide (nobody shot, again), then BOB, who
		# never slides, is shot; round 2 he smashes and is shot on the first slide.
		"slide_tie_slides_again": _slide_judged.map(func(j): return [j.round, j.throw, j.shot, j.tie]) \
			== [[1, 1, [], true], [1, 2, ["BOB"], false], [2, 1, ["BOB"], false]],
		"slide_drink_events": _event_count("SlideTheGlass", "BOB", "shot by the barkeep", false) == ROUNDS \
			and _event_count("SlideTheGlass", "ALICE", "last one standing", true) == ROUNDS \
			and _event_count("SlideTheGlass", "ALICE", "shot by the barkeep", false) == 0,
		"careful_player_never_shot": not _shots_fired.any(func(s): return s.who == "ALICE"),
		"firewater_falling_item_stuns": _push.has("stunned"),
		"firewater_push_knocks_back": float(_push.get("moved", 0.0)) > 1.0,
		"firewater_push_knocks_item_loose": _push.get("held_before", false) and _push.get("dropped", false),
		"firewater_push_kill_is_pushers": fire_points.size() == 3 and fire_points[2].points.get(-1, 0) == 2 \
			and fire_points[2].points.get(0, 0) == 0,
		# Shot Roulette: ALICE finds the water in round 1 and BOB dies of a Malort; in round 2 nobody
		# finds it, both die and the barkeep drinks the water.
		"roulette_all_rounds": roulette_points.size() == ROUNDS,
		"roulette_points": roulette_points.size() == ROUNDS and roulette_points[0].points.get(-1, 0) == 1 \
			and roulette_points[0].points.get(0, 1) == 0 and roulette_points[1].points.get(-1, 1) == 0 \
			and roulette_points[1].points.get(0, 1) == 0,
		"roulette_r1_bob_died_alice_lived": _downed.filter(func(d): return d.round == 1).map(func(d): return [d.who, d.malort]) == [["BOB", true]],
		"roulette_r2_all_died_barkeep_drank_water": _roulette_downed(2) == [["ALICE", true], ["BARKEEP", false], ["BOB", true]],
		"roulette_drink_events": _event_count("ShotRoulette", "BOB", "downed the malort", false) == ROUNDS \
			and _event_count("ShotRoulette", "ALICE", "downed the malort", false) == 1 \
			and _event_count("ShotRoulette", "ALICE", "first to lock in the water", true) == 1,
		"roulette_hands_on": _hands_on(),
		# Bootlegging: BOB is shot for moving in round 1 and shoved into the light by ALICE in round 2;
		# ALICE gets to the truck first both times with whiskey.
		"bootleg_all_rounds": bootleg_points.size() == ROUNDS,
		"bootleg_bob_shot_each_round": _bootleg_shot.filter(func(s): return s.who == "BOB").size() == ROUNDS,
		"bootleg_alice_never_shot": not _bootleg_shot.any(func(s): return s.who == "ALICE"),
		"bootleg_alice_banked_whiskey": _bootleg_out.filter(func(s): return s.who == "ALICE" and s.points >= 2).size() == ROUNDS,
		"bootleg_points": bootleg_points.size() == ROUNDS and bootleg_points[0].points.get(0, 1) == 0 \
			and bootleg_points[1].points.get(-1, 0) == alice_r2_truck + 1 and bootleg_points[1].points.get(0, 1) == 0,
		"bootleg_drink_events": _event_count("Bootlegging", "BOB", "shot by the fed", false) == ROUNDS \
			and _event_count("Bootlegging", "ALICE", "first to the truck", true) == ROUNDS \
			and _event_count("Bootlegging", "ALICE", "shoved someone into the light", true) == 1,
		# The brace drill: the first shove bounces off ALICE and sends BOB back down the alley; the
		# second (braced too early, then mashed) knocks her.
		"bootleg_brace_bounced": landed.size() >= 1 and landed[0].braced_by == "ALICE" and landed[0].hits.is_empty() \
			and float(_drill.get("bob_back_z", 0.0)) - float(landed[0].bob_z) > 0.5,
		"bootleg_brace_early_or_mashed_fails": landed.size() == 2 and landed[1].braced_by == "" \
			and landed[1].hits == ["ALICE"] and int(_drill.get("braces", 0)) == 2,
		# Mash Tun (see the header).
		"mash_all_rounds": mash_points.size() == ROUNDS,
		"mash_hop_up_and_down": _mash.get("hop_air", false) and _mash.get("hop_landed", false),
		"mash_shoved_in_twice": mash_in.call(1).map(func(m): return [m.who, m.by]) == [["BOB", "ALICE"], ["BOB", "ALICE"]],
		"mash_climbed_out": _mash_seen.filter(func(m): return m.round == 1 and m.what == "out" and m.who == "BOB").size() == 1,
		"mash_drowned_kill_is_shovers": mash_points.size() >= 1 and mash_points[0].points.get(-1, 0) == 2 \
			and mash_points[0].points.get(0, -1) == 0,
		"mash_surge_raises_mash": float(_mash.get("r2_level_after", -1.0)) >= 0.5,
		"mash_waterlogged_no_credit": not mash_in.call(2).is_empty() and mash_in.call(2).all(func(m): return m.by == ""),
		# Lives: each time in costs one, and so does running out of time (then fished out). BOB:
		# in (2 left), climbs out, in (1), time runs out (out). ALICE in round 2: waterlogged (2),
		# time runs out (1, fished out), walks off (out); BOB wins.
		"mash_lives_count_down": mash_in.call(1).map(func(m): return m.get("lives", -1)) == [2, 1] \
			and mash_in.call(2).map(func(m): return [m.who, m.get("lives", -1)]) == [["ALICE", 2], ["ALICE", 0]],
		"mash_fished_out": _mash_seen.filter(func(m): return m.what == "fished").map(func(m): return [m.round, m.who]) == [[2, "ALICE"]],
		"mash_lives_r2_winner": mash_points.size() == ROUNDS and mash_points[1].points.get(0, 0) == 1 \
			and mash_points[1].points.get(-1, -1) == 0,
		"mash_drink_events": _event_count("MashTun", "BOB", "out of lives", false) == 1 \
			and _event_count("MashTun", "ALICE", "out of lives", false) == 1 \
			and _event_count("MashTun", "ALICE", "knocked someone out", true) == 1 \
			and _event_count("MashTun", "BOB", "knocked someone out", true) == 0 \
			and _events.filter(func(e): return e.game == "MashTun" and e.reason == "last one standing").size() == ROUNDS,
	}
	if _four:  # a full lobby: only the flow
		checks = {
			"briefing_arrow_turns_one_page": not _arrow_pages.is_empty() and _arrow_pages.all(func(p): return p == 1),
			"all_rounds": pour_points.size() == ROUNDS and slide_points.size() == ROUNDS and fire_points.size() == 1 \
				and roulette_points.size() == ROUNDS and bootleg_points.size() == ROUNDS and mash_points.size() == ROUNDS,
			"every_station_has_a_result": _results.size() == 3 * ROUNDS * PLAYERS.size(),
			"points_for_everyone": _points.all(func(p): return p.points.size() == PLAYERS.size()),
			"roulette_r1_bob_dana_died": _roulette_downed(1) == [["BOB", true], ["DANA", true]],
			"roulette_r2_all_died_barkeep_drank_water": _roulette_downed(2) \
				== [["ALICE", true], ["BARKEEP", false], ["BOB", true], ["CARL", true], ["DANA", true]],
			"roulette_hands_on": _hands_on(),
			# Slide the Glass: BOB and DANA go together (never slid / smashed), then CARL (shorter):
			# ALICE outlasts all three, CARL two.
			"slide_last_one_standing": slide_points.size() == ROUNDS and slide_points.all(func(p): return p.points.get(-1, -1) == 3 \
				and p.points.get(1, -1) == 2 and p.points.get(0, -1) == 0 and p.points.get(2, -1) == 0),
			"slide_pair_then_one": _slide_judged.filter(func(j): return not j.tie).map(func(j): return [j.round, j.shot]) \
				== [[1, ["BOB", "DANA"]], [1, ["CARL"]], [2, ["BOB", "DANA"]], [2, ["CARL"]]],
			"bootleg_reckless_shot_r1": _bootleg_shot.filter(func(s): return s.round == 1).map(func(s): return s.who) in [["BOB", "DANA"], ["DANA", "BOB"]],
			"bootleg_careful_escaped_r1": _bootleg_out.filter(func(s): return s.round == 1).size() == 2,
			"bootleg_bob_shoved_r2": _bootleg_shot.any(func(s): return s.round == 2 and s.who == "BOB"),
			# Mash Tun: the crowded float takes all three under at once, with nobody credited (no
			# flicker in and out: one life each). Then they walk off till they're out; DANA wins both.
			"mash_crowd_sinks": mash_in.call(1).size() >= 3 and mash_in.call(1).slice(0, 3).map(func(m): return m.who).all(
				func(w): return w in ["ALICE", "BOB", "CARL"]) and mash_in.call(1).slice(0, 3).all(func(m): return m.by == "") \
				and int(mash_in.call(1)[2].ms) - int(mash_in.call(1)[0].ms) < 1500 \
				and mash_in.call(1).slice(0, 3).all(func(m): return m.get("lives", -1) == 2),
			"mash_dana_wins_each_round": mash_points.size() == ROUNDS and mash_points.all(func(p): return p.points.get(2, 0) == 1) \
				and _events.filter(func(e): return e.game == "MashTun" and e.reason == "last one standing").size() == ROUNDS,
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
	var reasons := "spilled x2, blank round, glass off the end, last place, session loser"
	get_parent().drinking._overlay.show_state({
		"title": "LAST CALL",
		"lines": [
			{"name": "XX_PARTYMONSTER_9000_XX", "drink": "FINISH YOUR DRINK", "drink_why": reasons, "give": "GIVE 2", "give_why": "knocked someone out x2"},
			{"name": "BOB", "drink": "DRINK 5", "drink_why": "spilled, over the line, blank round", "give": "GIVE 2", "give_why": "perfect pour"},
			{"name": "CAROLINE", "drink": "DRINK 2", "drink_why": "last place", "give": "", "give_why": ""},
			{"name": "ALICE", "drink": "", "drink_why": "", "give": "GIVE 4", "give_why": "perfect pour x2, winner"},
		],
		"give": {"giver": "ALICE", "remaining": 3, "targets": ["XX_PARTYMONSTER_9000_XX", "BOB", "CAROLINE"], "index": 1,
			"seconds": 12, "hint": "LEFT/RIGHT choose  -  READY gives a sip"},
	})
	await get_tree().create_timer(0.3).timeout
	var path := "user://malort_shot_drinks_stress.png"
	get_viewport().get_texture().get_image().save_png(path)
	_shots.append(ProjectSettings.globalize_path(path))


## Shot Roulette: [who, malort] for everyone who downed a shot in a round, by name.
func _roulette_downed(round_number: int) -> Array:
	var seen: Array = _downed.filter(func(d): return d.round == round_number).map(func(d): return [d.who, d.malort])
	seen.sort_custom(func(a, b): return a[0] < b[0])
	return seen


## Shot Roulette: the barkeep's hands stayed on the bottle and the cups, uncrossed, every round,
## and every drinker's hand reached the shot (within 6 cm).
func _hands_on() -> bool:
	return _hand_miss.size() == ROUNDS and _hand_miss.all(func(m): return float(m.miss) < 0.06 and float(m.crossed) < 0.02) \
		and not _downed.is_empty() and _downed.all(func(d): return float(d.grab) < 0.06)


## Where a rig's hand is aimed (world), or "-" when it isn't placed.
func _ik_world(rig: Node, side: String) -> String:
	if not rig._ik.has(side) or rig._ik[side].influence < 0.99:
		return "-"
	var at: Vector3 = rig.skeleton.global_transform * rig._ik[side].target
	return "(%.2f, %.2f, %.2f) short %.3f" % [at.x, at.y, at.z, rig.miss(side)]
