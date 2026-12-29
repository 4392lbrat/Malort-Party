extends "res://malort/minigames/shared/malort_minigame.gd"
## Shared base for Malort's bar minigames (Steady Pour, Slide the Glass): one station per player
## behind a bar, one button, one attempt per round, ranked by how close each player gets.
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
const BLOOD := ["res://textures/decals/blood decals/blood1.png", "res://textures/decals/blood decals/blood5.png",
	"res://textures/decals/blood decals/blood9.png", "res://textures/decals/blood decals/blood11.png"]
const POOL := ["res://textures/decals/blood decals/blood_splat_01.png", "res://textures/decals/blood decals/blood_splat_02.png"]

## The game's own guns, from its models (see set_dressing.game_part): kind -> [model, part, the turn
## that puts the barrel along -Z with the top up, muzzle (holder space, per metre of length), sound].
const GUNS := {
	"revolver": ["res://minigames/smoke_break/models/smoke break trolley gun1/smoke break trolley gun1.glb",
		"revolver", Basis(Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, -1, 0)), Vector3(0, 0.12, -0.5),
		"res://audio/unique/smoke_break_trolley_gunshot.ogg"],
	"firearm": ["res://minigames/manufacture_gun/models/manufacture gun firearm final1/manufacture gun firearm final1.glb",
		"gun parent", Basis(Vector3.UP, PI), Vector3(0, 0.02, -0.5), "res://audio/sfx/manufacture_gun_shoot.ogg"],
}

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
	if multiplayer.is_server() and playing and not round_over and _results.size() >= player_ids.size():
		_end_round()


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


## One of GUNS, `length` metres long, barrel along the holder's -Z. Its "Muzzle" child marks the
## barrel's end. Hidden-safe: if the game's model is gone, the holder is an empty node.
func game_gun(kind: String, parent: Node, length: float) -> Node3D:
	var spec: Array = GUNS[kind]
	var gun: Node3D = dressing.game_part(spec[0], spec[1], parent, length, spec[2])
	if gun == null:
		gun = Node3D.new()
		parent.add_child(gun)
	gun.set_meta("kind", kind)
	var muzzle := Node3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = (spec[3] as Vector3) * length
	gun.add_child(muzzle)
	return gun


## Every peer: `gun` (from game_gun) fires: a flash and a light at the muzzle, smoke, a kick, the bang.
func fire_gun(gun: Node3D) -> void:
	var muzzle: Node3D = gun.get_node("Muzzle")
	var flash := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(0.22, 0.22)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_texture = _flash_texture()
	mat.albedo_color = Color(1.0, 0.8, 0.4)
	quad.material = mat
	flash.mesh = quad
	muzzle.add_child(flash)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.7, 0.35)
	light.light_energy = 8.0
	light.omni_range = 4.0
	muzzle.add_child(light)
	var fade := create_tween()
	fade.tween_property(light, "light_energy", 0.0, 0.12)
	fade.parallel().tween_property(flash, "scale", Vector3.ONE * 1.6, 0.06)
	fade.tween_callback(flash.queue_free)
	fade.tween_callback(light.queue_free)
	props.smoke_puff(muzzle, 14)
	var back: Vector3 = gun.basis.z.normalized() * 0.04  # the kick, back along the barrel
	var rest := gun.position
	var kick := create_tween()
	kick.tween_property(gun, "position", rest + back, 0.04)
	kick.tween_property(gun, "position", rest, 0.2).set_trans(Tween.TRANS_SINE)
	sfx(GUNS[gun.get_meta("kind", "revolver")][4], muzzle, 2.0)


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


## Every peer: blood at `at`, painted along `dir` onto whatever is within `size` (Godot decals
## project along their local -Y). A random spatter unless `texture` is given.
func blood_decal(at: Vector3, dir: Vector3, size: Vector3, texture: String = "") -> Decal:
	if texture == "":
		texture = BLOOD.pick_random()
	var decal := Decal.new()
	decal.texture_albedo = load(texture)
	decal.size = size
	decal.modulate = Color(0.75, 0.05, 0.04)
	decal.cull_mask = 1
	decal.upper_fade = 0.05  # the default fades most of it out away from the centre
	decal.lower_fade = 0.05
	add_child(decal)
	var y := -dir.normalized()
	var x := y.cross(Vector3.UP if absf(y.y) < 0.9 else Vector3.FORWARD).normalized()
	decal.global_transform = Transform3D(Basis(x, y, x.cross(y)).rotated(y, randf() * TAU), at)
	return decal


func _blood_spray(at: Vector3, dir: Vector3) -> void:
	var fx := CPUParticles3D.new()
	var drop := QuadMesh.new()
	drop.size = Vector2(0.035, 0.035)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.55, 0.02, 0.02)
	drop.material = mat
	fx.mesh = drop
	fx.amount = 40
	fx.lifetime = 0.8
	fx.one_shot = true
	fx.explosiveness = 0.95
	fx.direction = dir
	fx.spread = 28.0
	fx.initial_velocity_min = 1.5
	fx.initial_velocity_max = 4.0
	fx.gravity = Vector3(0, -9.8, 0)
	fx.scale_amount_min = 0.6
	fx.scale_amount_max = 1.6
	add_child(fx)
	fx.global_position = at
	fx.emitting = true
	get_tree().create_timer(1.5).timeout.connect(fx.queue_free)


static var _flash_tex: Texture2D


## A soft star for the muzzle flash (made once).
static func _flash_texture() -> Texture2D:
	if _flash_tex == null:
		var g := Gradient.new()
		g.colors = PackedColorArray([Color(1, 1, 0.9, 1), Color(1, 0.6, 0.2, 0.6), Color(1, 0.4, 0.1, 0)])
		g.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
		var tex := GradientTexture2D.new()
		tex.gradient = g
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(0.5, 0.0)
		tex.width = 64
		tex.height = 64
		_flash_tex = tex
	return _flash_tex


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
	_end_round()


func _receive(id: int, raw: Dictionary, sender: int) -> void:
	if round_over or _results.has(id) or not id in player_ids:
		return
	if not GameManager.local_game and sender != id:
		return  # online, players only submit for themselves
	var result := evaluate_result(id, raw)
	_results[id] = result
	_show_result_rpc.rpc(id, result)
	if _results.size() >= player_ids.size():
		_end_round()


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
	finish_round(Ranking.score(_results))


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
