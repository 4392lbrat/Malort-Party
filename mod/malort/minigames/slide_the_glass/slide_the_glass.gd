extends "res://malort/minigames/shared/bar_minigame.gd"
## SLIDE THE GLASS: hold to run the power meter (it swings up and down), let go to slide your
## glass down your stretch of bar. Stop closest to the far edge; over it and the glass smashes.
## Each round the bar is wet (slides farther), dry, or sticky (shorter), and the meter is faster.

const LANE_GAP := 1.15
const LANE_LENGTH := 5.0
const COUNTER_Y := 1.0
const START_X := -LANE_LENGTH / 2.0 + 0.35
const EDGE_X := LANE_LENGTH / 2.0
const REACH := EDGE_X - START_X
const PERFECT := 0.05  # metres from the edge
const GLASS_H := 0.26
const SURFACES := [
	{"slick": 0.88, "text": "STICKY BAR  -  GLASSES STOP SHORT"},
	{"slick": 1.0, "text": "DRY BAR"},
	{"slick": 1.12, "text": "WET BAR  -  GLASSES SLIDE FARTHER"},
]

var _charge: Dictionary = {}  # controlling peer: id -> seconds held (absent = not started)
var _power: Dictionary = {}  # id -> meter value on screen
var _glass: Dictionary = {}  # id -> Node3D
var _meter: Dictionary = {}  # id -> Node3D pivot scaled by power
var _lane_z: Dictionary = {}


func _ready() -> void:
	play_seconds = 12.0
	results_seconds = 4.5
	super._ready()


func build_scene() -> void:
	box(self, Vector3(16, 0.1, 12), Vector3(0, -0.05, 0), material(Color(0.12, 0.1, 0.09)))
	box(self, Vector3(16, 5, 0.2), Vector3(0, 2.5, -(player_ids.size() * LANE_GAP) / 2.0 - 1.2), material(Color(0.16, 0.12, 0.1)))
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60, 30, 0)
	sun.light_energy = 0.7
	sun.light_color = Color(1.0, 0.85, 0.7)
	sun.shadow_enabled = true
	add_child(sun)
	var depth := maxf(player_ids.size(), 2) * LANE_GAP
	var camera := Camera3D.new()
	camera.fov = 50
	add_child(camera)
	camera.look_at_from_position(Vector3(-0.35, 3.4 + depth * 0.45, 2.2 + depth * 0.75), Vector3(-0.35, COUNTER_Y, 0.0))
	camera.make_current()


func build_station(index: int, id: int, presence) -> void:
	var z := (index - (player_ids.size() - 1) / 2.0) * LANE_GAP
	_lane_z[id] = z
	var root := Node3D.new()
	root.name = "Station%d" % id
	root.position = Vector3(0, 0, z)
	stations.add_child(root)
	var color := suit_color(presence)
	box(root, Vector3(LANE_LENGTH, COUNTER_Y - 0.06, 0.62), Vector3(0, (COUNTER_Y - 0.06) / 2.0, 0), material(Color(0.32, 0.18, 0.09)))
	box(root, Vector3(LANE_LENGTH, 0.06, 0.7), Vector3(0, COUNTER_Y - 0.03, 0), material(Color(0.22, 0.12, 0.06)))
	box(root, Vector3(0.04, 0.005, 0.7), Vector3(EDGE_X - 0.02, COUNTER_Y + 0.003, 0), material(Color(1.0, 0.15, 0.1), 1.0, 1.5))
	for f in [0.25, 0.5, 0.75]:  # faint distance marks
		box(root, Vector3(0.02, 0.004, 0.5), Vector3(START_X + REACH * f, COUNTER_Y + 0.002, 0), material(Color(0.5, 0.4, 0.3)))
	character(root, presence, Vector3(START_X - 0.6, 0, 0), 90.0)
	var glass := Node3D.new()
	glass.position = Vector3(START_X, COUNTER_Y, 0)
	root.add_child(glass)
	cylinder(glass, 0.075, GLASS_H, Vector3(0, GLASS_H / 2.0, 0), material(Color(0.85, 0.95, 1.0), 0.3), 0.09)
	cylinder(glass, 0.068, GLASS_H * 0.7, Vector3(0, GLASS_H * 0.35 + 0.005, 0), material(Color(0.86, 0.8, 0.38), 0.9, 0.15), 0.08)
	_glass[id] = glass
	# Power meter: a frame by the start, filled in the player's colour.
	var meter_base := Vector3(START_X - 0.25, COUNTER_Y, 0.22)
	box(root, Vector3(0.12, 0.82, 0.03), meter_base + Vector3(0, 0.41, -0.02), material(Color(0.35, 0.33, 0.3)))
	var pivot := Node3D.new()
	pivot.position = meter_base + Vector3(0, 0.01, 0)
	root.add_child(pivot)
	box(pivot, Vector3(0.09, 1.0, 0.03), Vector3(0, 0.5, 0), material(color, 1.0, 0.8))
	pivot.scale.y = 0.001
	_meter[id] = pivot
	var omni := OmniLight3D.new()
	omni.position = Vector3(0, COUNTER_Y + 1.6, 0.3)
	omni.light_color = Color(1.0, 0.8, 0.55)
	omni.light_energy = 0.6
	omni.omni_range = 4.0
	root.add_child(omni)
	station_label(root, id, presence, Vector3(START_X - 0.6, 2.15, 0))
	_power[id] = 0.0


## slick: distance multiplier for the bar surface; speed: meter swings per second.
func make_round_params(round_number: int, _total_rounds: int) -> Dictionary:
	var surface: Dictionary = SURFACES.pick_random()
	return {"slick": surface.slick, "surface": surface.text, "speed": 0.7 + 0.25 * (round_number - 1)}


func on_round_params() -> void:
	set_info(params.surface)


func update_player(id: int, pressed: bool, delta: float) -> void:
	if not _charge.has(id):
		if pressed:
			_charge[id] = 0.0
		return
	if pressed:
		_charge[id] += delta
		_power[id] = pingpong(_charge[id] * params.speed * 2.0, 1.0)
		_show_meter(id)
		stream(id, _power[id])
	else:
		submit(id, {"power": _power[id]})


func on_live_value(id: int, value) -> void:
	_power[id] = float(value)
	_show_meter(id)


func force_finish(id: int) -> Dictionary:
	return {"power": _power[id] if _charge.has(id) else -1.0}


## Full power overshoots on every surface, so the sweet spot is somewhere up the meter.
static func slide_distance(power: float, slick: float) -> float:
	return REACH * slick * (0.2 + 0.95 * power)


func evaluate_result(_id: int, raw: Dictionary) -> Dictionary:
	var power := float(raw.get("power", -1.0))
	if power < 0.0:
		return {"error": INF, "bust": true, "text": "NEVER SLID", "distance": 0.0}
	power = clampf(power, 0.0, 1.0)
	var distance: float = slide_distance(power, float(params.slick))
	var bust := distance > REACH
	var error := maxf(REACH - distance, 0.0)
	var text := "SMASHED!" if bust else ("PERFECT!" if error < PERFECT else "%d CM SHORT" % roundi(error * 100.0))
	return {"error": error, "bust": bust, "text": text, "distance": distance}


func on_result(id: int, result: Dictionary) -> void:
	if not _glass.has(id):
		return
	var glass: Node3D = _glass[id]
	var distance: float = result.get("distance", 0.0)
	if distance <= 0.0:
		return
	var tween := create_tween()
	var travel := minf(distance, REACH + 0.12)  # a glass past the edge tips off just beyond it
	tween.tween_property(glass, "position:x", START_X + travel, 0.6 + 0.45 * sqrt(travel)) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if result.bust:
		tween.tween_property(glass, "rotation_degrees:z", -100.0, 0.25)
		tween.parallel().tween_property(glass, "position:y", 0.05, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tween.tween_property(glass, "scale", Vector3(1.6, 0.05, 1.6), 0.08)


func result_events(_id: int, result: Dictionary) -> Array:
	if result.bust and result.get("distance", 0.0) > 0.0:
		return [[1, "glass fell off", false]]
	if not result.bust and result.error < PERFECT:
		return [[1, "perfect slide", true]]
	return []


func _show_meter(id: int) -> void:
	if _meter.has(id):
		_meter[id].scale.y = maxf(_power[id] * 0.8, 0.001)
