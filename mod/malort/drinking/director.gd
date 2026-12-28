extends Node
## Host-side drinking director. Lives at /root/Malort/Drinking on every peer so its RPCs resolve.
##
## Host flow:
##   Minigame signals (player_scored / player_scores_finalized / minigame_finished) -> per-round tallies
##   controller state "MinigameEnd" -> evaluate rules into _pending (plus session rules if it was the last one)
##   screen_score.score_screen_finished (gated) -> show callouts on all peers, wait, hide, resume the game
## Clients only ever receive _show_rpc / _hide_rpc, with the full payload, so joins/reconnects need no sync.

const Rules = preload("res://malort/drinking/rules.gd")
const Overlay = preload("res://malort/drinking/overlay.gd")

## Emitted on every peer when callouts are shown (used by the e2e test harness).
signal callouts_shown(title: String, lines: Array)

var intensity: String = "normal"

var _overlay: CanvasLayer
var _controller: Node  # Game or LocalGame
var _round_scores: Array = []  # Array[Dictionary[id -> points]] for the current minigame
var _current_round: Dictionary = {}
var _pending: Dictionary = {}
var _pending_session: bool = false


func _ready() -> void:
	_overlay = Overlay.new()
	add_child(_overlay)
	get_tree().node_added.connect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node is Game or node is LocalGame:
		node.ready.connect(_attach_controller.bind(node), CONNECT_ONE_SHOT)
	elif node is Minigame and multiplayer.is_server():
		_attach_minigame(node)


func _attach_controller(ctrl: Node) -> void:
	_controller = ctrl
	_round_scores.clear()
	_pending.clear()
	_pending_session = false
	_overlay.hide_callouts()
	if not multiplayer.is_server():
		return
	ctrl.state_machine.state_changed.connect(_on_state_changed)
	# Gate the "score screen done -> continue" step so callouts can be read.
	var score_screen = ctrl.intermission_manager.screen_score
	var resume := Callable(ctrl, "_on_score_screen_finished")
	if score_screen.score_screen_finished.is_connected(resume):
		score_screen.score_screen_finished.disconnect(resume)
		score_screen.score_screen_finished.connect(_on_score_screen_finished)
	else:
		push_warning("[Malort] could not gate score screen; callouts will not pause the game")
	print("[Malort] drinking attached to %s (intensity=%s)" % [ctrl.name, intensity])


## Each round is a fresh Minigame instance, so this runs once per round.
func _attach_minigame(mg: Node) -> void:
	_current_round = {}
	mg.player_scored.connect(_on_player_scored)
	mg.player_scores_finalized.connect(_on_player_scores_finalized)
	mg.minigame_finished.connect(_on_round_finished, CONNECT_ONE_SHOT)


func _on_player_scored(id: int, points: int) -> void:
	_current_round[id] = int(_current_round.get(id, 0)) + points


func _on_player_scores_finalized(scores: Dictionary) -> void:
	for id in scores:
		_current_round[id] = int(_current_round.get(id, 0)) + int(scores[id])


func _on_round_finished(_network_id: int) -> void:
	_round_scores.append(_current_round.duplicate())
	_current_round = {}


func _on_state_changed(state_name: StringName) -> void:
	if state_name != &"MinigameEnd" or not is_instance_valid(_controller):
		return
	var rounds := _round_scores.duplicate()
	_round_scores.clear()
	var minigame_id = _controller.session_last_minigame_identifier
	if Globals.CutsceneMinigameIdentifiers.has(minigame_id) or Globals.CutsceneGlitchedPickerMinigameIdentifiers.has(minigame_id):
		return
	var ids: Array = PlayerManager.player_presences.keys()
	_pending = Rules.evaluate_minigame(ids, rounds, _controller.game_score_by_network_id, intensity)
	_pending_session = _controller.session_minigame_list.is_empty()
	if _pending_session:
		Rules.merge(_pending, Rules.evaluate_session(ids, _controller.total_score_by_network_id, intensity))
	print("[Malort] %s ended after %d round(s); callouts=%s" % [
		Globals.MinigameIdentifier.keys()[minigame_id], rounds.size(), _pending])


func _on_score_screen_finished() -> void:
	var ctrl := _controller
	if not multiplayer.is_server() or not is_instance_valid(ctrl):
		return
	if intensity != "off" and not _pending.is_empty():
		var lines := _format_lines(_pending)
		var title := "LAST CALL" if _pending_session else "DRINKS"
		_show_rpc.rpc(title, lines)
		_pending.clear()
		await get_tree().create_timer(clampf(3.0 + 1.5 * lines.size(), 6.0, 15.0)).timeout
		_hide_rpc.rpc()
	if is_instance_valid(ctrl):
		ctrl._on_score_screen_finished()


func _format_lines(results: Dictionary) -> Array:
	var lines: Array = []
	for id in results:
		var e: Dictionary = results[id]
		var parts := PackedStringArray()
		if e.finish:
			parts.append("FINISH YOUR DRINK")  # covers any sips too
		elif e.sips > 0:
			parts.append("DRINK %d" % e.sips)
		if e.gives > 0:
			parts.append("GIVE %d" % e.gives)
		if parts.is_empty():
			continue
		lines.append({
			"text": "%s  %s  (%s)" % [_player_name(id), ", ".join(parts), ", ".join(e.reasons)],
			"big": e.finish,
		})
	return lines


func _player_name(id: int) -> String:
	var presence = PlayerManager.player_presences.get(id)
	return String(presence.network_name).to_upper() if presence else "PLAYER %d" % id


@rpc("authority", "call_local", "reliable")
func _show_rpc(title: String, lines: Array) -> void:
	_overlay.show_callouts(title, lines)
	callouts_shown.emit(title, lines)


@rpc("authority", "call_local", "reliable")
func _hide_rpc() -> void:
	_overlay.hide_callouts()
