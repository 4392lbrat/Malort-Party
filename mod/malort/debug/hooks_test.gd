extends Node
## Test harness for the drinking hooks on the game's own minigames (inert unless launched with
## `-- --malort-hooks-test`). One local session with two fake players. It jumps to each game the
## way the F1 menu does, fires that game's events through the game's own functions (kill_rpc and
## co., so a renamed signal, property or function shows up) and checks MinigameRules recorded each
## drink or give once, for the right player. Covers pad 0 (BOB) as the one who shoves or throws,
## since the game uses 0 for "nobody" there. Writes user://malort_hooks_test.json.

const TIMEOUT_MS: int = 8 * 60 * 1000
const PLAYERS: Dictionary = {-1: "ALICE", 0: "BOB"}
const ALICE: int = -1
const BOB: int = 0
const NOBODY: int = -100
const SETTLE_S: float = 9.0  # after the minigame's _ready: loading and the countdown
const GAMES: Array[String] = [
	"SmokeBreak", "ManufactureGun", "EscalatorPit", "ChiselGauntlet", "ExplodingCollarRace",
	"TrainRace", "DiscoDodge", "GreenPea", "KnifeAtTheOffice", "DuckHunt", "DvdRoomba",
	"JunkPlatform", "SpineBreaker", "BurnRecycle", "ForkliftCertified",
]

var _director: Node
var _controller: Node
var _index: int = 0
var _running: String = ""  # the game being tested
var _events: Array = []  # recorded while _running
var _results: Dictionary = {}  # game -> {passed, checks, events}
var _log: Array = []
var _start_ms: int
var _done: bool = false


func _ready() -> void:
	_director = get_parent().drinking
	_director.event_recorded.connect(func(id: int, units: int, reason: String, give: bool) -> void:
		if _running != "":
			_events.append({"who": PLAYERS.get(id, id), "id": id, "units": units, "reason": reason, "give": give}))
	get_tree().node_added.connect(_on_node_added)
	_start_ms = Time.get_ticks_msec()
	get_tree().create_timer(TIMEOUT_MS / 1000.0).timeout.connect(func() -> void: _finish("timeout"))
	await get_tree().create_timer(12.0).timeout
	_start_session()


func _note(msg: String) -> void:
	var line := "%6.1fs %s" % [(Time.get_ticks_msec() - _start_ms) / 1000.0, msg]
	_log.append(line)
	push_warning("[Malort hooks test] " + line)


func _start_session() -> void:
	_note("starting local session")
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	GameManager.custom_game = true
	GameManager.arcade_game = false
	GameManager.custom_shuffled = false
	GameManager.local_game = true
	Globals.skipping_intro_cutscene = true
	var playlist: Array[MinigameListResource] = [MinigameListResource.create(Globals.MinigameIdentifier[GAMES[0]], 1)]
	Globals.session_playlist = playlist
	PlayerManager.player_presences.clear()
	for id in PLAYERS:
		var p := PlayerPresence.new()
		p.local = true
		p.local_main = id == ALICE
		p.device_id = id
		p.network_id = id
		p.network_name = PLAYERS[id]
		p.customization = ["", "none", "red" if id == ALICE else "blue"]
		p.set_local()
		PlayerManager.player_presences[id] = p
	get_tree().change_scene_to_file("res://scenes/local_game/local_game.tscn")


func _on_node_added(node: Node) -> void:
	if node is LocalGame:
		_controller = node
	elif node is Minigame and not node.has_signal("malort_event") and not _done:
		var key: String = Globals.MinigameIdentifier.find_key(Globals.current_minigame_identifier)
		_note("minigame added: %s (want %s)" % [key, GAMES[_index] if _index < GAMES.size() else "-"])
		if _index < GAMES.size() and key == GAMES[_index] and _running == "":
			_running = key
			node.ready.connect(_on_minigame_ready.bind(node), CONNECT_ONE_SHOT)


## The session's first briefing waits for everyone to ready up.
func _process(_delta: float) -> void:
	if not is_instance_valid(_controller) or _controller.get("intermission_manager") == null:
		return
	var briefing = _controller.intermission_manager.screen_briefing
	if briefing and briefing.brief_controls_container.visible and not briefing.all_ready:
		for id in PLAYERS:
			briefing.set_ready_rpc(id, true)


## Games signal readiness differently, so give every one the same settle time after _ready.
func _on_minigame_ready(mg: Node) -> void:
	await get_tree().create_timer(SETTLE_S).timeout
	_note("%s: firing events" % _running)
	_events.clear()
	var checks := {}
	var expected: Array = await Callable(self, "_fire_" + _running).call(mg, checks)
	for e in expected:  # [id, reason, give, units]
		var n := _events.filter(func(ev): return ev.id == e[0] and ev.reason == e[1] and ev.give == e[2] and ev.units == e[3]).size()
		checks["%s %s '%s' x%d once" % [PLAYERS.get(e[0], e[0]), "gives" if e[2] else "drinks", e[1], e[3]]] = n == 1
	var passed := not checks.is_empty() and checks.values().all(func(v): return v)
	_results[_running] = {"passed": passed, "checks": checks, "events": _events.duplicate()}
	_note("%s %s %s" % [_running, "PASS" if passed else "FAIL", checks])
	_running = ""
	_index += 1
	if _index >= GAMES.size():
		_finish("completed")
		return
	_controller.load_minigame(Globals.MinigameIdentifier[GAMES[_index]], false, 1)


# --- Finding things -------------------------------------------------------------------------

func _pid(node) -> int:
	if node == null or not is_instance_valid(node):
		return NOBODY
	var presence = node.get("player_presence")
	return presence.network_id if presence else NOBODY


func _nodes(cls: String) -> Array:
	var found := []
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var s: Script = n.get_script()
		if s and String(s.get_global_name()) == cls:
			found.append(n)
		stack.append_array(n.get_children())
	return found


## The `cls` node of player `id`, noting a check when it's missing.
func _player(cls: String, id: int, checks: Dictionary) -> Node:
	for n in _nodes(cls):
		if _pid(n) == id:
			return n
	checks["found %s for %s" % [cls, PLAYERS[id]]] = false
	return null


## Properties the hooks read with get(): a rename would make them silently read null.
func _has(node: Node, props: Array, checks: Dictionary) -> void:
	for p in props:
		checks["%s has '%s'" % [node.get_script().get_global_name(), p]] = p in node


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


# --- One per game: fire its events, return what MinigameRules must record ------------------------
# Each returns [[id, reason, give, units], ...].

func _fire_SmokeBreak(_mg: Node, checks: Dictionary) -> Array:
	var alice := _player("SmokeBreakPlayer", ALICE, checks)
	var bob := _player("SmokeBreakPlayer", BOB, checks)
	if not alice or not bob:
		return []
	var anims := _nodes("SmokeBreakPlayer_Anim").filter(func(a): return a.get("player") == alice)
	checks["found ALICE's SmokeBreakPlayer_Anim"] = anims.size() == 1
	if anims.size() == 1:
		_has(anims[0], ["anim_player", "player"], checks)
	alice.choke_started.emit()  # the anim handler starts a coughing animation
	bob.eliminate_rpc()
	bob.eliminate_rpc()  # a second report of the same shot still counts once
	await _wait(1.0)
	return [[ALICE, "coughing fit", false, 1], [BOB, "shot by the trolley", false, 1]]


func _fire_ManufactureGun(_mg: Node, checks: Dictionary) -> Array:
	var bob := _player("ManufactureGunPlayer", BOB, checks)
	if not bob:
		return []
	bob.kill_rpc(ALICE)
	await _wait(3.6)  # dead() comes after the death animation
	return [[BOB, "shot dead", false, 1], [ALICE, "kill", true, 1]]


func _fire_EscalatorPit(_mg: Node, checks: Dictionary) -> Array:
	var alice := _player("EscalatorPitPlayer", ALICE, checks)
	var bob := _player("EscalatorPitPlayer", BOB, checks)
	if not alice or not bob:
		return []
	alice.finish_rpc()
	bob.active = true
	bob.kill_rpc()
	await _wait(0.6)
	return [[ALICE, "first to the top", true, 1], [BOB, "shredded", false, 1]]


func _fire_ChiselGauntlet(_mg: Node, checks: Dictionary) -> Array:
	var handlers := _nodes("ChiselGauntletShotgunHandler")
	checks["found ChiselGauntletShotgunHandler"] = not handlers.is_empty()
	if handlers.is_empty():
		return []
	handlers[0].verifiy_player_rpc(true, BOB)
	await _wait(0.6)
	return [[BOB, "failed inspection", false, 1]]


func _fire_ExplodingCollarRace(_mg: Node, checks: Dictionary) -> Array:
	var alice := _player("ExplodingCollarRacePlayer", ALICE, checks)
	var bob := _player("ExplodingCollarRacePlayer", BOB, checks)
	if not alice or not bob:
		return []
	alice.finished_rpc()
	bob.kill_rpc()
	await _wait(0.6)
	return [[ALICE, "first to finish", true, 1], [BOB, "blown up", false, 1]]


func _fire_TrainRace(_mg: Node, checks: Dictionary) -> Array:
	var bob := _player("TrainRacePlayer", BOB, checks)
	if not bob:
		return []
	bob.kill_rpc()
	await _wait(0.6)
	return [[BOB, "hit by the train", false, 1]]


func _fire_DiscoDodge(_mg: Node, checks: Dictionary) -> Array:
	var alice := _player("DiscoDodgePlayer", ALICE, checks)
	var bob := _player("DiscoDodgePlayer", BOB, checks)
	if not alice or not bob:
		return []
	bob.active = true
	bob.fall_rpc()
	alice.active = true
	alice.fall_rpc()  # falls too, but isn't first
	await _wait(0.6)
	return [[BOB, "fell", false, 1], [BOB, "first to fall", false, 1], [ALICE, "fell", false, 1]]


func _fire_GreenPea(_mg: Node, checks: Dictionary) -> Array:
	var alice := _player("GreenPeaPlayer", ALICE, checks)
	var bob := _player("GreenPeaPlayer", BOB, checks)
	if not alice or not bob:
		return []
	_has(alice, ["is_dead", "is_finished"], checks)
	bob.execute_rpc()
	await _wait(0.3)
	_director._minigame_rules.round_finished()  # ALICE is alive with food left: plate not finished
	return [[BOB, "caught eating", false, 1], [ALICE, "plate not finished", false, 1]]


func _fire_KnifeAtTheOffice(_mg: Node, checks: Dictionary) -> Array:
	var bob := _player("KnifeAtTheOfficePlayer", BOB, checks)
	if not bob:
		return []
	bob.infected_rpc(ALICE)
	await _wait(0.6)
	return [[BOB, "infected", false, 1], [ALICE, "infection", true, 1]]


func _fire_DuckHunt(_mg: Node, checks: Dictionary) -> Array:
	var ducks := _nodes("DuckHuntDuckPlayer")
	var hunters := _nodes("DuckHuntHunterPlayer")
	checks["one duck and one hunter"] = ducks.size() == 1 and hunters.size() == 1
	if ducks.size() != 1 or hunters.size() != 1:
		return []
	var duck: Node = ducks[0]
	var d := _pid(duck)
	var h := _pid(hunters[0])
	var expected := []
	if int(duck.health) > 1:
		duck.shot_rpc(1)
		expected.append([d, "hit by the hunter", false, 1])
	duck.set_finished_rpc()
	duck.shot_rpc(999)
	await _wait(0.6)
	expected.append_array([[d, "escaped", true, 1], [d, "shot dead", false, 2], [h, "kill", true, 1]])
	return expected


func _fire_DvdRoomba(_mg: Node, checks: Dictionary) -> Array:
	var alice := _player("DvdRoombaPlayer", ALICE, checks)
	var bob := _player("DvdRoombaPlayer", BOB, checks)
	if not alice or not bob:
		return []
	_has(alice, ["shoved", "ach_shoved_by_network_id"], checks)
	# BOB (pad 0) shoves ALICE into a disc: the game itself drops a shover id of 0.
	alice.shoved_rpc(alice.global_position, bob.global_position, alice.global_position - bob.global_position, bob.get_path(), BOB)
	alice.kill_rpc()
	await _wait(0.6)
	return [[ALICE, "sliced", false, 1], [BOB, "shoved someone in", true, 1]]


func _fire_JunkPlatform(_mg: Node, checks: Dictionary) -> Array:
	var alice := _player("JunkPlatformPlayer", ALICE, checks)
	if not alice:
		return []
	_has(alice, ["is_hit"], checks)
	# BOB (pad 0) throws junk that knocks ALICE off: the game uses 0 for "nobody" too.
	alice.hit_by_junk_rpc(alice.global_position + Vector3(0.5, 0.0, 0.0), true, BOB)
	alice.active = true
	alice.fall_rpc()
	await _wait(2.2)  # emit_died comes when the fall animation ends
	return [[BOB, "knocked someone off", true, 1], [ALICE, "fell or crushed", false, 1]]


func _fire_SpineBreaker(_mg: Node, checks: Dictionary) -> Array:
	var bob := _player("SpineBreakerPlayer", BOB, checks)
	var devices := _nodes("SpineBreakerDevice")
	checks["found SpineBreakerDevice"] = not devices.is_empty()
	if not bob or devices.is_empty():
		return []
	var device: Node = devices[0]
	_has(device, ["is_attached", "attached_to"], checks)
	device.attached_to = bob  # what the device's Attached state does before set_is_attached_rpc
	device.set_is_attached_rpc(true)
	await _wait(0.3)
	bob.break_spine_rpc()
	await _wait(1.6)
	return [[BOB, "grabbed", false, 1], [BOB, "spine broken", false, 1]]


func _fire_BurnRecycle(mg: Node, checks: Dictionary) -> Array:
	var bob := _player("BurnRecyclePlayer", BOB, checks)
	if not bob:
		return []
	_has(bob, ["ach_invalid_inputs"], checks)
	_has(mg, ["dead_players"], checks)
	bob.ach_invalid_inputs += 3  # what burn_rpc/recycle_rpc do for each wrong sort
	mg.dead_players.append(ALICE)  # what the main script does when it eliminates someone
	await _wait(0.3)
	_director._minigame_rules.finish()  # wrong sorts are counted across rounds, paid at the end
	return [[ALICE, "eliminated", false, 1], [BOB, "3 wrong sorts", false, 1]]


func _fire_ForkliftCertified(mg: Node, checks: Dictionary) -> Array:
	_has(mg, ["dead_players"], checks)
	mg.dead_players.append(BOB)
	await _wait(0.3)
	return [[BOB, "eliminated", false, 1]]


# --- Report ----------------------------------------------------------------------------------

func _finish(outcome: String) -> void:
	if _done:
		return
	_done = true
	var passed := outcome == "completed" and _results.size() == GAMES.size() \
		and _results.values().all(func(r): return r.passed)
	var failed := GAMES.filter(func(g): return not _results.has(g) or not _results[g].passed)
	_note("DONE %s passed=%s failed=%s" % [outcome, passed, failed])
	var f := FileAccess.open("user://malort_hooks_test.json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"outcome": outcome, "passed": passed, "failed": failed,
		"games": _results, "log": _log}, "  "))
	f.close()
	get_tree().quit.call_deferred()
