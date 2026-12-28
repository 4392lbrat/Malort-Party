extends "res://malort/minigames/shared/bar_minigame.gd"
## STEADY POUR: hold to pour, let go to stop. One pour per round. Closest to the line wins;
## over the brim is a spill. The tap speeds up the longer you hold, and keeps dripping for a
## moment after you let go (the drip is the same for everyone in a round, but unannounced).

const SPACING := 0.8
const COUNTER_Y := 1.0
const GLASS_H := 0.42
const GLASS_R := 0.085
const TAP_Y := COUNTER_Y + GLASS_H + 0.3  # top of the tap column
const PERFECT := 0.015  # within 1.5% of the glass
const SPILL_AT := 1.0
const AUTO_STOP := 1.15  # holding past this ends the pour anyway
const DRIP_SECONDS := 0.8

const SND_POUR := AUDIO + "pour_loop.ogg"
const SND_DRIP := AUDIO + "drip.ogg"
const SND_SPLASH := [AUDIO + "splash_1.ogg", AUDIO + "splash_2.ogg", AUDIO + "splash_3.ogg"]
const SND_TAP_ON := "res://minigames/burn_recycle/audio/pull lever1.ogg"
const SND_TAP_OFF := "res://minigames/burn_recycle/audio/pull lever2.ogg"

var _held: Dictionary = {}  # controlling peer: id -> seconds held (absent = not started)
var _level: Dictionary = {}  # id -> fill level on screen (1.0 = brim)
var _liquid: Dictionary = {}  # id -> Node3D pivot scaled to the level
var _stream: Dictionary = {}  # id -> MeshInstance3D, visible while pouring
var _puddle: Dictionary = {}
var _ring: Dictionary = {}
var _handle: Dictionary = {}
var _grip: Dictionary = {}  # id -> the top of the tap handle, where the bartender's hand goes
var _pouring: Dictionary = {}  # id -> the tap is open (on screen)
var _spilled: Dictionary = {}  # id -> the splash has played
var _pour_sound: Dictionary = {}  # id -> the looping pour while the tap is open
var _liquid_mat: StandardMaterial3D


func _ready() -> void:
	play_seconds = 12.0
	super._ready()


func build_scene() -> void:
	var wood := material(Color(0.32, 0.18, 0.09))
	var dark_wood := material(Color(0.2, 0.11, 0.05))
	var width := maxf(player_ids.size(), 2) * SPACING + 0.8
	box(self, Vector3(width, COUNTER_Y - 0.06, 0.7), Vector3(0, (COUNTER_Y - 0.06) / 2.0, 0), wood)
	box(self, Vector3(width + 0.1, 0.06, 0.8), Vector3(0, COUNTER_Y - 0.03, 0), dark_wood)
	box(self, Vector3(12, 0.1, 8), Vector3(0, -0.05, 0), material(Color(0.12, 0.1, 0.09)))
	box(self, Vector3(12, 5, 0.2), Vector3(0, 2.5, -1.6), material(Color(0.16, 0.12, 0.1)))
	# Back bar: shelves of bottles.
	for row in 2:
		var y := 1.35 + row * 0.55
		box(self, Vector3(width + 0.4, 0.04, 0.3), Vector3(0, y, -1.4), dark_wood)
		for i in int((width + 0.2) / 0.22):
			var hue := randf()
			cylinder(self, 0.045, 0.3 + randf() * 0.1, Vector3(-width / 2.0 + 0.15 + i * 0.22, y + 0.17, -1.4),
				material(Color.from_hsv(hue, 0.6, 0.5), 0.85))
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 20, 0)
	sun.light_energy = 0.5
	sun.light_color = Color(1.0, 0.85, 0.7)
	sun.shadow_enabled = true
	add_child(sun)
	var camera := Camera3D.new()
	camera.fov = 40
	add_child(camera)
	camera.look_at_from_position(Vector3(0, 1.8, 1.9 + width * 0.3), Vector3(0, 1.3, -0.3))
	camera.make_current()
	_liquid_mat = material(Color(0.86, 0.8, 0.38), 0.9, 0.15)
	set_info("ONE POUR EACH  -  STOP AT THE RED LINE")


func build_station(index: int, id: int, presence) -> void:
	var root := Node3D.new()
	root.name = "Station%d" % id
	root.position = Vector3((index - (player_ids.size() - 1) / 2.0) * SPACING, 0, 0)
	stations.add_child(root)
	bartender(root, id, presence, Vector3(0, 0, -0.5))  # close enough to reach the tap
	# The tap: a column beside the glass (clear of the bartender's face), its spout over the glass.
	var chrome := material(Color(0.55, 0.57, 0.62))
	box(root, Vector3(0.07, TAP_Y - COUNTER_Y, 0.07), Vector3(-0.2, (TAP_Y + COUNTER_Y) / 2.0, 0.02), chrome)
	box(root, Vector3(0.24, 0.05, 0.05), Vector3(-0.09, TAP_Y - 0.04, 0.02), chrome)
	cylinder(root, 0.02, 0.06, Vector3(0, TAP_Y - 0.09, 0.02), chrome)
	var handle_pivot := Node3D.new()
	handle_pivot.position = Vector3(-0.2, TAP_Y, 0.02)
	root.add_child(handle_pivot)
	box(handle_pivot, Vector3(0.035, 0.16, 0.035), Vector3(0, 0.08, 0), material(suit_color(presence)))
	_handle[id] = handle_pivot
	var grip := Node3D.new()
	grip.position = Vector3(0, 0.14, 0)
	handle_pivot.add_child(grip)
	_grip[id] = grip
	# The glass, its contents and the line.
	var glass_base := Vector3(0, COUNTER_Y, 0.02)
	cylinder(root, GLASS_R * 0.85, GLASS_H, glass_base + Vector3(0, GLASS_H / 2.0, 0), material(Color(0.85, 0.95, 1.0), 0.22), GLASS_R)
	var pivot := Node3D.new()
	pivot.position = glass_base + Vector3(0, 0.005, 0)
	root.add_child(pivot)
	cylinder(pivot, GLASS_R * 0.8, 1.0, Vector3(0, 0.5, 0), _liquid_mat, GLASS_R * 0.95)
	pivot.scale.y = 0.001
	_liquid[id] = pivot
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = GLASS_R * 0.98
	torus.outer_radius = GLASS_R * 1.12
	ring.mesh = torus
	ring.material_override = material(Color(1.0, 0.15, 0.1), 1.0, 1.5)
	ring.position = glass_base + Vector3(0, GLASS_H * 0.75, 0)
	root.add_child(ring)
	_ring[id] = ring
	var stream_mesh := cylinder(root, 0.008, 1.0, Vector3.ZERO, _liquid_mat)
	stream_mesh.visible = false
	_stream[id] = stream_mesh
	var puddle := cylinder(root, 1.0, 0.004, glass_base + Vector3(0, 0.003, 0), _liquid_mat)
	puddle.scale = Vector3(0.001, 1, 0.001)
	_puddle[id] = puddle
	var omni := OmniLight3D.new()
	omni.position = Vector3(0, COUNTER_Y + 1.0, 0.3)
	omni.light_color = Color(1.0, 0.8, 0.55)
	omni.light_energy = 0.9
	omni.omni_range = 1.6
	root.add_child(omni)
	station_label(root, id, presence, Vector3(0, COUNTER_Y - 0.22, 0.4))
	_level[id] = 0.0


## target: line height; flow: starting speed (glass per second); ramp: how fast it speeds up
## while held; drip: how much more lands after letting go. Faster each round.
func make_round_params(round_number: int, _total_rounds: int) -> Dictionary:
	return {
		"target": randf_range(0.55, 0.9),
		"flow": randf_range(0.15, 0.2) * (1.0 + 0.2 * (round_number - 1)),
		"ramp": randf_range(0.5, 1.0),
		"drip": randf_range(0.03, 0.08),
	}


func on_round_params() -> void:
	for id in _ring:
		_ring[id].position.y = COUNTER_Y + GLASS_H * params.target


func update_player(id: int, pressed: bool, delta: float) -> void:
	if not _held.has(id):
		if pressed:
			_held[id] = 0.0
			_set_pouring(id, true)
		return
	if pressed and _level[id] < AUTO_STOP:
		_held[id] += delta
		_level[id] += params.flow * (1.0 + params.ramp * _held[id]) * delta
		_show_level(id)
		stream(id, [_level[id], true])
	else:
		_set_pouring(id, false)
		stream(id, [_level[id], false], true)
		submit(id, {"level": _level[id]})


func on_live_value(id: int, value) -> void:
	_level[id] = float(value[0])
	_show_level(id)
	_set_pouring(id, bool(value[1]))


func force_finish(id: int) -> Dictionary:
	return {"level": _level.get(id, 0.0)}


func evaluate_result(_id: int, raw: Dictionary) -> Dictionary:
	var poured := clampf(float(raw.get("level", 0.0)), 0.0, AUTO_STOP)
	var final: float = poured + (float(params.drip) if poured > 0.0 else 0.0)
	var error: float = absf(final - float(params.target))
	var bust := final > SPILL_AT
	var text := "SPILLED!" if bust else ("PERFECT!" if error < PERFECT else "%+.1f%%" % ((final - params.target) * 100.0))
	return {"level": final, "error": error, "bust": bust, "text": text}


func on_result(id: int, result: Dictionary) -> void:
	if not _level.has(id):
		return
	if not result.has("level"):  # never submitted (TOO SLOW)
		_set_pouring(id, false)
		react(id, MISS_REACTION)
		return
	# The drip: the tap trickles on while the level settles at its final height.
	var start: float = _level[id]
	_set_pouring(id, false)
	_stream[id].visible = result.level > start
	if result.level > start:
		sfx(SND_DRIP, _liquid[id], -6.0)
	var tween := create_tween()
	tween.tween_method(_set_level.bind(id), start, float(result.level), DRIP_SECONDS)
	tween.tween_callback(_stop_stream.bind(id))
	var reaction := OK_REACTION
	if result.bust:
		reaction = BUST_REACTION
	elif result.error < PERFECT:
		reaction = PERFECT_REACTION
	elif float(result.level) <= 0.0:
		reaction = MISS_REACTION
	react(id, reaction, DRIP_SECONDS)


func _set_level(level: float, id: int) -> void:
	_level[id] = level
	_show_level(id)


func _stop_stream(id: int) -> void:
	_stream[id].visible = false


func result_events(_id: int, result: Dictionary) -> Array:
	if result.bust and result.has("level"):
		return [[1, "spilled", false]]
	if not result.bust and result.error < PERFECT:
		return [[1, "perfect pour", true]]
	return []


func _set_pouring(id: int, on: bool) -> void:
	if _handle.has(id):
		_handle[id].rotation_degrees.x = -35.0 if on else 0.0  # pulled toward the bartender
	if _stream.has(id):
		_stream[id].visible = on
		_show_level(id)
	if on == _pouring.get(id, false) or not _handle.has(id):
		return
	_pouring[id] = on
	var rig: Node = rigs.get(id)
	if on:
		rig.reach("R", _grip[id], 0.12)
		sfx(SND_TAP_ON, _handle[id], -8.0)
		_pour_sound[id] = sfx_loop(SND_POUR, _liquid[id], -4.0)
	else:
		rig.release("R", 0.3)
		sfx(SND_TAP_OFF, _handle[id], -10.0)
		stop_sound(_pour_sound.get(id), 0.12)
		_pour_sound.erase(id)


func _show_level(id: int) -> void:
	if not _liquid.has(id):
		return
	var level: float = _level[id]
	_liquid[id].scale.y = maxf(minf(level, SPILL_AT) * GLASS_H, 0.001)
	var spill := maxf(level - SPILL_AT, 0.0)
	if spill > 0.0 and not _spilled.has(id):
		_spilled[id] = true
		sfx(SND_SPLASH, _liquid[id], -2.0)
	if _pour_sound.has(id):  # a filling glass rings higher
		_pour_sound[id].pitch_scale = 0.85 + 0.35 * clampf(level, 0.0, 1.0)
	_puddle[id].scale = Vector3.ONE * minf(0.1 + spill * 1.2, 0.3) if spill > 0.0 else Vector3(0.001, 1, 0.001)
	_puddle[id].scale.y = 1.0
	# The stream runs from the spout down to the liquid surface.
	var top := TAP_Y - 0.12
	var bottom := COUNTER_Y + minf(level, SPILL_AT) * GLASS_H
	_stream[id].scale.y = maxf(top - bottom, 0.01)
	_stream[id].position = Vector3(0, (top + bottom) / 2.0, 0.02)
