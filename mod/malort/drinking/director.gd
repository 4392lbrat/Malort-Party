extends Node
## Drinking director. Lives at /root/Malort/Drinking on every peer so its RPCs resolve.
##
## Host flow per minigame:
##   Minigame signals -> per-round tallies; MinigameRules hooks -> record_event()
##   controller state "MinigameEnd" -> evaluate rules into _pending (+ session rules on the last one)
##   screen_score.score_screen_finished (gated): callouts -> give turns -> the tab -> resume the game
## Clients only receive full display states, so they keep no drinking state and joins need no sync.
## Exception: a client whose player is giving sends its picker input to the host (_give_input_rpc).

const Rules = preload("res://malort/drinking/rules.gd")
const Tally = preload("res://malort/drinking/tally.gd")
const MinigameRules = preload("res://malort/drinking/minigame_rules.gd")
const Overlay = preload("res://malort/drinking/overlay.gd")
const RulesPanel = preload("res://malort/drinking/rules_panel.gd")

const GIVE_SECONDS: int = 15
const TAB_SECONDS: float = 6.0

## Emitted on every peer whenever the overlay state changes (used by the e2e harness).
signal state_shown(state: Dictionary)
## Host only: a give turn started for this player id.
signal give_turn_started(giver_id: int)
## Host only: record_event() took an event (used by the hooks harness).
signal event_recorded(player_id: int, units: int, reason: String, give: bool)

var intensity: String = "normal"  # host's setting

var _overlay: Node  # overlay.gd, drawn on the intermission CRT once a session starts
var _rules_panel: CanvasLayer
var _reference_open: bool = false
var _session_intensity: String = ""  # host's setting as known on this peer ("" = no session)

var _controller: Node  # Game or LocalGame
var _round_scores: Array = []
var _current_round: Dictionary = {}
var _events: Array = []
var _minigame_rules: RefCounted  # host: MinigameRules for the minigame in progress
var _rules_minigame: int = MinigameRules.NO_MINIGAME  # host: whose rounds/events the above hold
var _pending: Dictionary = {}
var _pending_session: bool = false
var _tally: Dictionary = {}
var _keys: Dictionary = {}  # host: network id -> tab key, for the whole session
var _give: Dictionary = {}  # host: active give turn
var _my_give_turn: bool = false  # client: this peer is the active giver


func _ready() -> void:
	_overlay = Overlay.new()
	add_child(_overlay)
	_rules_panel = RulesPanel.new()
	add_child(_rules_panel)
	get_tree().node_added.connect(_on_node_added)


# --- Public API ----------------------------------------------------------------

## Minigame-specific rules call this on the host. units are scaled by intensity;
## give = the player hands the sips out instead of drinking them.
func record_event(player_id: int, units: int, reason: String, give: bool = false) -> void:
	if multiplayer.is_server():
		_events.append({"id": player_id, "units": units, "reason": reason, "give": give})
		event_recorded.emit(player_id, units, reason, give)


func tally_rows() -> Array:
	return Tally.rows(_tally)


## The briefing's DRINKING page for a minigame ("" = no page: no session yet, or drinking is off).
func briefing_text(minigame_id: int) -> String:
	if _session_intensity == "":
		return ""
	return Rules.briefing(_session_intensity, MinigameRules.texts(str(Globals.MinigameIdentifier.find_key(minigame_id))))


## F7: full rules reference (works anywhere, including the main menu).
func toggle_reference() -> void:
	_reference_open = not _reference_open
	if _reference_open:
		var level: String = _session_intensity if _session_intensity != "" else intensity
		_rules_panel.show_rules("DRINKING RULES: %s  [F7]" % level.to_upper(), Rules.describe(level))
	else:
		_rules_panel.hide_rules()


# --- Hooks -----------------------------------------------------------------------

func _on_node_added(node: Node) -> void:
	if node is Game or node is LocalGame:
		node.ready.connect(_attach_controller.bind(node), CONNECT_ONE_SHOT)
	elif node is Minigame and multiplayer.is_server():
		_attach_minigame(node)
	elif _minigame_rules:
		_minigame_rules.on_node_added(node)


func _attach_controller(ctrl: Node) -> void:
	_controller = ctrl
	_round_scores.clear()
	_events.clear()
	_minigame_rules = null
	_rules_minigame = MinigameRules.NO_MINIGAME
	_pending.clear()
	_pending_session = false
	_tally.clear()
	_keys.clear()
	_give.clear()
	_overlay.hide_state()
	_overlay.mount(_crt_viewport(ctrl))
	ctrl.tree_exited.connect(_on_controller_exited.bind(ctrl), CONNECT_ONE_SHOT)
	if not multiplayer.is_server():
		return
	_config_rpc.rpc(intensity)
	if ctrl.has_signal("player_game_ready"):  # online: tell late joiners the house rules
		ctrl.player_game_ready.connect(func(id: int) -> void: _config_rpc.rpc_id(id, intensity))
	ctrl.state_machine.state_changed.connect(_on_state_changed)
	# Gate the "score screen done -> continue" step so callouts and gives can happen.
	var score_screen = ctrl.intermission_manager.screen_score
	var resume := Callable(ctrl, "_on_score_screen_finished")
	if score_screen.score_screen_finished.is_connected(resume):
		score_screen.score_screen_finished.disconnect(resume)
		score_screen.score_screen_finished.connect(_on_score_screen_finished)
	else:
		push_warning("[Malort] could not gate score screen; drinking callouts disabled")
	print("[Malort] drinking attached to %s (intensity=%s)" % [ctrl.name, intensity])


func _on_controller_exited(ctrl: Node) -> void:
	if _controller == ctrl:
		_controller = null
		_session_intensity = ""
		_overlay.hide_state()


## Each round is a fresh Minigame instance, so this runs once per round.
func _attach_minigame(mg: Node) -> void:
	_current_round = {}
	# The controller sets round 1 and the identifier before adding a new minigame's scene.
	var round_number: int = _controller.session_current_minigame_round if is_instance_valid(_controller) else 1
	var minigame_id: int = Globals.current_minigame_identifier
	if MinigameRules.is_new_minigame(round_number, minigame_id, _rules_minigame) or _minigame_rules == null:
		_start_minigame(minigame_id)
	_minigame_rules.new_round()
	_minigame_rules.on_node_added(mg)  # main scripts can be hooked too
	mg.player_scored.connect(_on_player_scored)
	mg.player_scores_finalized.connect(_on_player_scores_finalized)
	mg.minigame_finished.connect(_on_round_finished, CONNECT_ONE_SHOT)


## One MinigameRules per minigame, across its rounds. Anything still here belongs to a
## minigame that never reached MinigameEnd (F1 jump, host skip, abort), so drop it.
func _start_minigame(minigame_id: int) -> void:
	if _minigame_rules != null or not _round_scores.is_empty() or not _events.is_empty():
		push_warning("[Malort] %s left before MinigameEnd; dropped %d round(s), %d event(s)" % [
			Globals.MinigameIdentifier.find_key(_rules_minigame), _round_scores.size(), _events.size()])
	_minigame_rules = MinigameRules.new(self)
	_rules_minigame = minigame_id
	_round_scores.clear()
	_events.clear()


func _on_player_scored(id: int, points: int) -> void:
	_current_round[id] = int(_current_round.get(id, 0)) + points


func _on_player_scores_finalized(scores: Dictionary) -> void:
	for id in scores:
		_current_round[id] = int(_current_round.get(id, 0)) + int(scores[id])


func _on_round_finished(_network_id: int) -> void:
	if _minigame_rules:
		_minigame_rules.round_finished()
	_round_scores.append(_current_round.duplicate())
	_current_round = {}


func _on_state_changed(state_name: StringName) -> void:
	if state_name != &"MinigameEnd" or not is_instance_valid(_controller):
		return
	if _minigame_rules:
		_minigame_rules.finish()
		_minigame_rules = null
	_rules_minigame = MinigameRules.NO_MINIGAME
	var rounds := _round_scores.duplicate()
	var events := _events.duplicate()
	_round_scores.clear()
	_events.clear()
	var minigame_id = _controller.session_last_minigame_identifier
	if Globals.CutsceneMinigameIdentifiers.has(minigame_id) or Globals.CutsceneGlitchedPickerMinigameIdentifiers.has(minigame_id):
		return
	var ids: Array = PlayerManager.player_presences.keys()
	_pending = Rules.evaluate_minigame(ids, rounds, _controller.game_score_by_network_id, intensity, events)
	_pending_session = _controller.session_minigame_list.is_empty()
	if _pending_session:
		Rules.merge(_pending, Rules.evaluate_session(ids, _controller.total_score_by_network_id, intensity))
	print("[Malort] %s ended after %d round(s); callouts=%s" % [
		Globals.MinigameIdentifier.keys()[minigame_id], rounds.size(), _pending])


# --- The drinking break (host) ------------------------------------------------------

func _on_score_screen_finished() -> void:
	var ctrl := _controller
	if not multiplayer.is_server() or not is_instance_valid(ctrl):
		return
	if intensity != "off" and not _pending.is_empty():
		await _run_drinking_break(_pending, "LAST CALL" if _pending_session else "DRINKS")
		_pending = {}
	if is_instance_valid(ctrl):
		ctrl._on_score_screen_finished()


func _run_drinking_break(results: Dictionary, title: String) -> void:
	var ids: Array = PlayerManager.player_presences.keys()
	# Resolve keys and names now: a player who drops during the give turns keeps their row.
	var keys: Dictionary = {}
	var names: Dictionary = {}
	for id in ids:
		keys[id] = _stable_key(id)
		names[id] = _player_name(id)
	var lines := _format_lines(results)
	_show_rpc.rpc({"title": title, "lines": lines})
	await get_tree().create_timer(clampf(3.0 + 1.2 * lines.size(), 5.0, 10.0)).timeout

	var received: Dictionary = {}
	for giver in results:
		if results[giver].gives > 0 and giver in ids and ids.size() >= 2:
			await _run_give_turn(giver, results[giver].gives, results, received, title, lines)

	var deltas := Tally.apply(_tally, results, received, keys, names)
	_show_rpc.rpc({"title": title, "lines": lines, "tally": Tally.rows(_tally, deltas)})
	await get_tree().create_timer(TAB_SECONDS).timeout
	_hide_rpc.rpc()


func _run_give_turn(giver: int, amount: int, results: Dictionary, received: Dictionary, title: String, lines: Array) -> void:
	var targets: Array = PlayerManager.player_presences.keys().filter(func(id): return id != giver)
	# Default target: whoever drinks the most this game (usually last place).
	var index := 0
	for i in targets.size():
		if results.get(targets[i], {}).get("sips", 0) > results.get(targets[index], {}).get("sips", 0):
			index = i
	_give = {
		"giver": giver, "remaining": amount, "targets": targets, "index": index,
		"deadline": Time.get_ticks_msec() + GIVE_SECONDS * 1000,
		"received": received, "title": title, "lines": lines,
	}
	give_turn_started.emit(giver)
	_broadcast_give()
	var last_seconds := -1
	while not _give.is_empty() and _give.remaining > 0:
		await get_tree().process_frame
		if _give.is_empty():
			return
		_poll_host_give_input()
		var seconds := ceili((_give.deadline - Time.get_ticks_msec()) / 1000.0)
		if not PlayerManager.player_presences.has(_give.giver):
			seconds = 0  # the giver left: don't make everyone wait out the clock
		if seconds <= 0:  # time's up: the rest go to the highlighted player
			var t: int = _give.targets[_give.index]
			received[t] = int(received.get(t, 0)) + _give.remaining
			_give.remaining = 0
		elif seconds != last_seconds:
			last_seconds = seconds
			_broadcast_give()
	_give = {}


## Host-side handling of a picker action: "left", "right" or "give".
func _give_input(action: String) -> void:
	if _give.is_empty() or _give.remaining <= 0:
		return
	var n: int = _give.targets.size()
	match action:
		"left": _give.index = (_give.index - 1 + n) % n
		"right": _give.index = (_give.index + 1) % n
		"give":
			var t: int = _give.targets[_give.index]
			_give.received[t] = int(_give.received.get(t, 0)) + 1
			_give.remaining -= 1
		_: return
	if _give.remaining > 0:
		_broadcast_give()


func _broadcast_give() -> void:
	var local := GameManager.local_game
	_show_rpc.rpc({
		"title": _give.title, "lines": _give.lines,
		"give": {
			"giver": _player_name(_give.giver), "giver_peer": -999 if local else _give.giver,
			"remaining": _give.remaining, "index": _give.index,
			"targets": _give.targets.map(func(id): return _player_name(id)),
			"seconds": maxi(0, ceili((_give.deadline - Time.get_ticks_msec()) / 1000.0)),
			"hint": "LEFT/RIGHT choose  -  %s gives a sip" % ("READY" if local else "CONFIRM"),
		},
	})


## Local play: read the giver's own device. Online: read input only if the host is the giver.
func _poll_host_give_input() -> void:
	if GameManager.local_game:
		var device: int = _give.giver
		for pair in [["left", "left"], ["right", "right"], ["local_intermission_ready", "give"]]:
			if MultiplayerInput.is_action_just_pressed(device, pair[0]):
				_give_input(pair[1])
	elif _give.giver == multiplayer.get_unique_id():
		var action := _read_online_picker_input()
		if action != "":
			_give_input(action)


func _process(_delta: float) -> void:
	if _minigame_rules:
		_minigame_rules.poll()
	if _my_give_turn:
		var action := _read_online_picker_input()
		if action != "":
			_give_input_rpc.rpc_id(1, action)


func _read_online_picker_input() -> String:
	if Input.is_action_just_pressed("left"):
		return "left"
	if Input.is_action_just_pressed("right"):
		return "right"
	if Input.is_action_just_pressed("confirm") or Input.is_action_just_pressed("ui_accept"):
		return "give"
	return ""


# --- Helpers -------------------------------------------------------------------

## The viewport the intermission draws its screens into (shown on the game's CRT monitor), or null.
func _crt_viewport(ctrl: Node) -> Viewport:
	var im = ctrl.get("intermission_manager")
	if im == null or not is_instance_valid(im.screen_briefing):
		push_warning("[Malort] no intermission viewport; drinking screen falls back to an overlay")
		return null
	var viewport: Viewport = im.screen_briefing.get_viewport()
	return viewport if viewport is SubViewport else null


## One callout per player who drinks or gives, the heaviest drinkers first. Drinking and giving
## each carry their own reasons, so the screen can put them under their own column.
func _format_lines(results: Dictionary) -> Array:
	var ids: Array = results.keys().filter(func(id): return results[id].finish or results[id].sips > 0 or results[id].gives > 0)
	ids.sort_custom(func(a, b):
		var ea: Dictionary = results[a]
		var eb: Dictionary = results[b]
		if ea.finish != eb.finish:
			return ea.finish
		if ea.sips != eb.sips:
			return ea.sips > eb.sips
		return ea.gives > eb.gives)
	var lines: Array = []
	for id in ids:
		var e: Dictionary = results[id]
		var drink: String = "FINISH YOUR DRINK" if e.finish else ("DRINK %d" % e.sips if e.sips > 0 else "")  # finishing covers any sips
		var give: String = "GIVE %d" % e.gives if e.gives > 0 else ""
		var drink_why := Rules.summarize_reasons(e.reasons)
		var give_why := Rules.summarize_reasons(e.give_reasons)
		var all_why := _join([drink_why, give_why])
		lines.append({
			"name": _player_name(id), "drink": drink, "drink_why": drink_why, "give": give, "give_why": give_why,
			"text": "%s  %s  (%s)" % [_player_name(id), _join([drink, give]), all_why],
		})
	return lines


## The non-empty parts, comma separated.
static func _join(parts: Array) -> String:
	return ", ".join(PackedStringArray(parts.filter(func(s): return s != "")))


func _player_name(id: int) -> String:
	var presence = PlayerManager.player_presences.get(id)
	return String(presence.network_name).to_upper() if presence else "PLAYER %d" % id


## The player's tab row. Network ids change on reconnect, so a reconnecting player inherits the
## key of the id the game says they're returning as (reconnect_id). Local: the device id.
func _stable_key(id: int) -> String:
	if _keys.has(id):
		return _keys[id]
	var key := "dev:%d" % id
	if not GameManager.local_game and NetworkManager.active_backend:
		var info: Dictionary = NetworkManager.active_backend.connected_players.get(id, {})
		var previous := int(info.get("reconnect_id", 0))
		if previous != 0 and _keys.has(previous):
			key = _keys[previous]
		elif info.has("id"):
			key = "net:%s" % info.id  # SteamID under Steam, the network id under ENet
	_keys[id] = key
	return key


# --- RPCs ----------------------------------------------------------------------

@rpc("authority", "call_local", "reliable")
func _config_rpc(host_intensity: String) -> void:
	_session_intensity = host_intensity
	if is_instance_valid(_controller) and _controller.is_node_ready():  # a briefing may already be up
		var briefing = _controller.intermission_manager.screen_briefing
		if briefing.has_method("add_drinking_page"):
			briefing.add_drinking_page()


@rpc("authority", "call_local", "reliable")
func _show_rpc(state: Dictionary) -> void:
	_my_give_turn = state.has("give") and state.give.giver_peer == multiplayer.get_unique_id() and not multiplayer.is_server()
	_overlay.show_state(state)
	state_shown.emit(state)


@rpc("authority", "call_local", "reliable")
func _hide_rpc() -> void:
	_my_give_turn = false
	_overlay.hide_state()


@rpc("any_peer", "call_remote", "reliable")
func _give_input_rpc(action: String) -> void:
	if multiplayer.is_server() and not _give.is_empty() and multiplayer.get_remote_sender_id() == _give.giver:
		_give_input(action)
