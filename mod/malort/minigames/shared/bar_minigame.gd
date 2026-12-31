extends "res://malort/minigames/shared/malort_minigame.gd"
## Shared base for Malort's bar minigames (Steady Pour, Slide the Glass): one station per player
## behind a bar, one button, one attempt per round, ranked by how close each player gets. A game
## can take several attempts a round from fewer and fewer players instead: in_play(), on_all_in().
## The round flow, world helpers and drinking signal come from malort_minigame.gd.
##
## During Play the peer that controls a player (all of them in local play, your own online)
## simulates it in update_player(), streams a live value to the others (unreliable) and submit()s
## the attempt. The host evaluates each attempt, shows it everywhere (_show_result_rpc), and when
## everyone is in (or time is up) scores the round with Ranking and finishes it.

const Ranking = preload("res://malort/minigames/shared/ranking.gd")
const LIVE_INTERVAL_MS := 50
const TIME_UP_GRACE := 2.0

const SND_DING := "res://audio/sfx/airplane ding.ogg"
const SND_BUZZ := "res://minigames/burn_recycle/audio/error.ogg"
const SND_APPLAUSE := "res://malort/audio/applause.ogg"
const SND_CROWD := "res://malort/audio/bar_crowd_loop.ogg"
const SND_SERVO := ["res://audio/unique/intermission/intermission servo1.ogg",
	"res://audio/unique/intermission/intermission servo2.ogg", "res://audio/unique/intermission/intermission servo3.ogg"]
const SND_DEATH := ["res://audio/unique/dvd roomba/dvd roomba player death1.ogg",
	"res://audio/unique/dvd roomba/dvd roomba player death2.ogg"]
const SND_BODY_FALL := "res://audio/sfx/manufacture_gun_corpse_falling_over.ogg"
const KEEP_LOOK := {"customization": ["tophat", "sunglasses", "red"]}  # read like a player's presence

## Every peer: a bartender was just shot (for tests).
signal bartender_shot(id: int)

## Reactions (react()).
const PERFECT_REACTION := "perfect"
const BUST_REACTION := "bust"
const MISS_REACTION := "miss"  # never played, or far off
const OK_REACTION := "ok"

var stations: Node3D
var rigs: Dictionary = {}  # id -> the bartender's rig.gd

## Test harness: id -> bool overrides the button (see debug/minigame_test.gd).
var debug_inputs: Dictionary = {}

var _station_labels: Dictionary = {}  # id -> Label3D
var _done: Dictionary = {}  # id -> true once that player's attempt is over (every peer)
var _results: Dictionary = {}  # host: id -> evaluated result
var _last_button: Dictionary = {}
var _last_stream_ms: Dictionary = {}
var _shot: Dictionary = {}  # id -> true once their bartender has been shot (every peer)


func build_world() -> void:
	ambience_sound = SND_CROWD
	build_scene()
	stations = Node3D.new()
	stations.name = "Stations"
	add_child(stations)
	for i in player_ids.size():
		build_station(i, player_ids[i], PlayerManager.player_presences[player_ids[i]])


func on_player_left(network_id: int) -> void:
	var node := stations.get_node_or_null("Station%d" % network_id) if stations else null
	if node:
		node.queue_free()
	if multiplayer.is_server() and playing and not round_over and _all_in():
		on_all_in()


# --- Virtuals for subclasses -----------------------------------------------------------------

func build_scene() -> void:
	pass


func build_station(_index: int, _id: int, _presence) -> void:
	pass


## Controlling peer, every frame until the player's attempt is submitted.
func update_player(_id: int, _pressed: bool, _delta: float) -> void:
	pass


## Other peers: a live value streamed by the controlling peer.
func on_live_value(_id: int, _value) -> void:
	pass


## Controlling peer, when time runs out before the player finished. Returns the raw attempt.
func force_finish(_id: int) -> Dictionary:
	return {}


## Host: turn a raw attempt into a result with at least "error" (lower is better), "bust" and "text".
func evaluate_result(_id: int, _raw: Dictionary) -> Dictionary:
	return {"error": INF, "bust": true, "text": "?"}


## Every peer: show a result (animate, set the station text...).
func on_result(_id: int, _result: Dictionary) -> void:
	pass


## Host: drinking events for a result, as [units, reason, give] arrays.
func result_events(_id: int, _result: Dictionary) -> Array:
	return []


## Host: the round's points from every result. Default: how many players you beat (Ranking).
func score_round(results: Dictionary) -> Dictionary:
	return Ranking.score(results)


## Host: the players still taking attempts. Default everyone; a game that knocks players out
## (Slide the Glass) narrows it.
func in_play() -> Array:
	return player_ids


## Host, once every player in play has a result (or time is up). Default: score and end the round.
## A game with several attempts a round starts the next one instead (and must ignore repeat calls).
func on_all_in() -> void:
	_end_round()


# --- Helpers for subclasses ----------------------------------------------------------------

## Controlling peer: share a live value with the other peers (throttled, unreliable).
func stream(id: int, value, force: bool = false) -> void:
	if GameManager.local_game:
		return
	var now := Time.get_ticks_msec()
	if force or now - int(_last_stream_ms.get(id, 0)) >= LIVE_INTERVAL_MS:
		_last_stream_ms[id] = now
		_live_rpc.rpc(id, value)


## Controlling peer: the player's attempt is over.
func submit(id: int, raw: Dictionary) -> void:
	if _done.has(id):
		return
	_done[id] = true
	if multiplayer.is_server():
		_receive(id, raw, id if not GameManager.local_game else 1)
	else:
		_result_rpc.rpc_id(1, id, raw)


func is_done(id: int) -> bool:
	return _done.has(id)


## The player's character behind the bar. Its rig goes in rigs[id].
func bartender(parent: Node, id: int, presence, pos: Vector3, yaw_degrees: float = 0.0) -> Node3D:
	var model := character(parent, presence, pos, yaw_degrees)
	rigs[id] = rig_of(model)
	return model


## The head barkeep (top hat, shades), shaded dark: every suit colour is a player's, so he never
## reads as one of them. Not in rigs.
func head_barkeep(parent: Node, pos: Vector3, yaw_degrees: float = 0.0) -> Node3D:
	var keep := character(parent, KEEP_LOOK, pos, yaw_degrees)
	keep.name = "HeadBarkeep"
	var mesh: GeometryInstance3D = keep.get_node_or_null("Armature/Skeleton3D/character mesh")
	if mesh:
		mesh.material_overlay = material(Color(0.03, 0.025, 0.03), 0.6)
	return keep


## Every peer: the bartender reacts to how the attempt went (a *_REACTION), after `delay` seconds.
func react(id: int, reaction: String, delay: float = 0.0) -> void:
	if delay > 0.0:
		get_tree().create_timer(delay).timeout.connect(react.bind(id, reaction, 0.0))
		return
	var rig: Node = rigs.get(id)
	if not is_instance_valid(rig):
		return
	match reaction:
		PERFECT_REACTION:
			rig.cheer()
			sfx(SND_DING, null, -4.0)
			sfx(SND_APPLAUSE, null, -8.0)
		BUST_REACTION:
			rig.facepalm()
		MISS_REACTION:
			rig.shake_head()
			sfx(SND_BUZZ, null, -10.0)
		_:
			rig.shake_head(0.6, 12.0)


## Every peer: this player's bartender is shot from `from` (world space): they drop for good, blood
## sprays away from the shot and spatters what's behind them, and a pool spreads where they fall.
func shoot_dead(id: int, from: Vector3) -> void:
	var rig: Node = rigs.get(id)
	if not is_instance_valid(rig) or _shot.has(id):
		return
	_shot[id] = true
	var head: Vector3 = rig.bone_position("head")
	var dir := (head - from)
	dir = dir.normalized() if dir.length() > 0.01 else Vector3.BACK
	rig.die_shot()
	_blood_spray(head, dir)
	blood_decal(head + dir * 1.0, dir, Vector3(1.0, 2.4, 1.0))
	var floor_at: Vector3 = rig.model.global_position + Vector3(dir.x, 0.0, dir.z).normalized() * 0.55
	get_tree().create_timer(0.7).timeout.connect(func() -> void:
		var pool := blood_decal(floor_at + Vector3.UP * 0.3, Vector3.DOWN, Vector3(0.3, 1.2, 0.3), POOL.pick_random())
		create_tween().tween_property(pool, "size", Vector3(1.3, 1.2, 1.3), 2.5).set_ease(Tween.EASE_OUT))
	sfx(SND_DEATH, rig.model, -3.0)
	get_tree().create_timer(0.45).timeout.connect(sfx.bind(SND_BODY_FALL, rig.model, -4.0, 1.0))
	bartender_shot.emit(id)


func is_shot(id: int) -> bool:
	return _shot.has(id)


## A per-station text (name, then result) floating at pos.
func station_label(parent: Node, id: int, presence, pos: Vector3) -> Label3D:
	var l := label(parent, String(presence.network_name).to_upper() if presence else "?", pos, 0.003, suit_color(presence))
	_station_labels[id] = l
	return l


func set_station_text(id: int, text: String) -> void:
	var l: Label3D = _station_labels.get(id)
	if l:
		l.text = "%s\n%s" % [player_name(id), text]


# --- Internals -------------------------------------------------------------------------------

func update_play(delta: float) -> void:
	for id in player_ids:
		if not _done.has(id) and controls(id):
			update_player(id, _button(id), delta)


## The player's button, holding its last state while paused or unfocused (so that isn't a release).
func _button(id: int) -> bool:
	if debug_inputs.has(id):
		return debug_inputs[id]
	var presence = PlayerManager.player_presences.get(id)
	if input_blocked(presence):
		return _last_button.get(id, false)
	var pressed := DynamicInput.is_action_pressed(presence.device_id, "action_1")
	_last_button[id] = pressed
	return pressed


func on_time_up() -> void:
	_time_up_rpc.rpc()
	await get_tree().create_timer(TIME_UP_GRACE).timeout
	if round_over:
		return
	for id in in_play():  # never heard from (gone, or stuck)
		if not _results.has(id):
			_results[id] = {"error": INF, "bust": true, "text": "TOO SLOW"}
			_show_result_rpc.rpc(id, _results[id])
	on_all_in()


func _all_in() -> bool:
	return in_play().all(func(id): return _results.has(id))


func _receive(id: int, raw: Dictionary, sender: int) -> void:
	if round_over or _results.has(id) or not id in in_play():
		return
	if not GameManager.local_game and sender != id:
		return  # online, players only submit for themselves
	var result := evaluate_result(id, raw)
	_results[id] = result
	_show_result_rpc.rpc(id, result)
	if _all_in():
		on_all_in()


func _end_round() -> void:
	if round_over:
		return
	for id in player_ids:
		if not _results.has(id):
			_results[id] = {"error": INF, "bust": true, "text": "TOO SLOW"}
			_show_result_rpc.rpc(id, _results[id])
	for id in _results:
		for ev in result_events(id, _results[id]):
			malort_event.emit(id, ev[0], ev[1], ev[2])
	finish_round(score_round(_results))


func on_points(points: Dictionary) -> void:
	for id in points:
		var l: Label3D = _station_labels.get(id)
		if l:
			l.text += "\n+%d" % points[id]


# --- RPCs ------------------------------------------------------------------------------------

@rpc("any_peer", "call_remote", "unreliable_ordered")
func _live_rpc(id: int, value) -> void:
	if multiplayer.get_remote_sender_id() == id and not _done.has(id):
		on_live_value(id, value)


@rpc("any_peer", "call_remote", "reliable")
func _result_rpc(id: int, raw: Dictionary) -> void:
	if multiplayer.is_server():
		_receive(id, raw, multiplayer.get_remote_sender_id())


@rpc("authority", "call_local", "reliable")
func _show_result_rpc(id: int, result: Dictionary) -> void:
	_done[id] = true
	set_station_text(id, result.get("text", ""))
	on_result(id, result)


@rpc("authority", "call_local", "reliable")
func _time_up_rpc() -> void:
	for id in player_ids:
		if not _done.has(id) and controls(id):
			submit(id, force_finish(id))
	playing = false
