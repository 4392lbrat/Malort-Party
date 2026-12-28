extends "res://malort/minigames/shared/bar_minigame.gd"
## SLIDE THE GLASS: hold to wind up, let go to swing and slide your glass down your stretch of bar.
## Stop closest to the far edge; over it and the glass smashes. There's no meter: the bartender pulls
## their arm back further the longer you hold (power climbs slowly, then quickly), starts shaking near
## full power, and if you hold at full power for STRAIN_S they let fly anyway (full power always goes
## over). Each round the bar is wet (slides farther), dry, or sticky (shorter), and the wind-up is quicker.
##
## The controlling peer streams [power, strain] (strain: 0-1 of STRAIN_S at full power); every peer
## poses its copy of the bartender from that, and swings when the host shows the result.

const LANE_GAP := 1.15
const LANE_LENGTH := 5.0
const COUNTER_Y := 1.0
const START_X := -LANE_LENGTH / 2.0 + 0.35
const EDGE_X := LANE_LENGTH / 2.0
const REACH := EDGE_X - START_X
const PERFECT := 0.05  # metres from the edge
const GLASS_H := 0.24  # a beer mug, its handle toward the bartender
const GLASS_R := 0.085
const GLASS_REST := Vector3(START_X, COUNTER_Y, 0)  # station space
const SURFACES := [
	{"slick": 0.88, "text": "STICKY BAR  -  GLASSES STOP SHORT"},
	{"slick": 1.0, "text": "DRY BAR"},
	{"slick": 1.12, "text": "WET BAR  -  GLASSES SLIDE FARTHER"},
]

const CHARGE_CURVE := 1.3  # power = (held / charge_s) ^ this: a slow start, a quick finish
const SHAKE_FROM := 0.8  # power where the arm starts to shake
const STRAIN_S := 0.6  # seconds at full power before they let go by themselves
const SWING_S := 0.12  # from the wind-up to the glass
const POSE_IN_S := 0.2  # easing into the stance when they start
## The stance (skeleton space: +X forward, +Y up, +Z the right side). At no power the hand is on the
## glass and the body leans over the bar; at full power the hand is back by the hip, the body leans
## back and the chest turns the right shoulder away.
const WINDUP_HAND := Vector3(-0.95, 1.35, 0.95)
const LEAN_START := 25.0  # degrees forward
const LEAN_FULL := -12.0
const TWIST_FULL := -30.0
const SHAKE_HAND := 0.02  # metres of hand tremble at full shake
const SHAKE_DEGREES := 3.0

const SND_CHARGE := AUDIO + "charge_loop.ogg"
const SND_SCRAPE := AUDIO + "scrape.ogg"
const SND_GRAB := [AUDIO + "glass_clink_1.ogg", AUDIO + "glass_clink_2.ogg"]
const SND_STOP := [AUDIO + "glass_down_1.ogg", AUDIO + "glass_down_2.ogg", AUDIO + "glass_down_3.ogg"]
const SND_SMASH := [AUDIO + "glass_smash_1.ogg", AUDIO + "glass_smash_2.ogg", AUDIO + "glass_smash_3.ogg"]
const SND_SWING := "res://minigames/junk_platform/audio/junk platform throw debris.ogg"

var _charge: Dictionary = {}  # controlling peer: id -> seconds held (absent = not started)
var _full_s: Dictionary = {}  # controlling peer: id -> seconds held at full power
var _power: Dictionary = {}  # id -> wind-up power on screen (0-1)
var _strain: Dictionary = {}  # id -> strain on screen (0-1)
var _target: Dictionary = {}  # other peers: id -> the last streamed [power, strain], eased toward
var _winding: Dictionary = {}  # id -> seconds since they started winding up, while the stance is live
var _charging: Dictionary = {}  # id -> the charge hum (stays set once started, so it can't restart)
var _glass: Dictionary = {}  # id -> Node3D
var _grip: Dictionary = {}  # id -> behind the glass, where the hand starts and swings back to
var _hand: Dictionary = {}  # id -> where the bartender's right hand is (the IK target)
var _carry: Dictionary = {}  # id -> true while the glass is in hand (off the bar)
var _lane_z: Dictionary = {}


func _ready() -> void:
	play_seconds = 12.0
	results_seconds = 4.5
	super._ready()


func build_scene() -> void:
	var d: Node = dressing
	var back := -(player_ids.size() * LANE_GAP) / 2.0 - 1.2  # the back wall
	var front := (player_ids.size() * LANE_GAP) / 2.0 + 3.0
	# The room: concrete floor, brick walls with plaster above, pipes along the back.
	d.slab(self, Vector3(16, 0.1, front - back + 2.0), Vector3(-0.35, -0.05, (front + back) / 2.0), "concrete")
	d.slab(self, Vector3(16, 2.2, 0.2), Vector3(-0.35, 1.1, back - 0.1), "brick")
	d.slab(self, Vector3(16, 3.0, 0.2), Vector3(-0.35, 3.7, back - 0.1), "plaster")
	d.slab(self, Vector3(16, 0.08, 0.06), Vector3(-0.35, 2.2, back + 0.02), "dark_steel")
	for x in [-6.6, 5.9]:
		d.slab(self, Vector3(0.2, 3.0, front - back), Vector3(x, 1.5, (front + back) / 2.0), "brick")
	d.pipe(self, Vector3(-6.5, 2.6, back + 0.12), Vector3(5.8, 2.6, back + 0.12), 0.07)
	d.pipe(self, Vector3(-6.5, 2.78, back + 0.1), Vector3(5.8, 2.78, back + 0.1), 0.04)
	d.pipe(self, Vector3(5.65, 0.0, back + 0.15), Vector3(5.65, 3.2, back + 0.15), 0.06)
	# The back bar, its neon, and clutter at either end.
	d.back_bar(self, 6.0, Vector3(-0.6, 0, back + 0.28), 2.1, 11)
	d.neon(self, "Malört", Vector3(3.6, 1.95, back + 0.04), Color(1.0, 0.2, 0.32), 0.26)
	d.neon(self, "COLD BEER", Vector3(3.6, 1.5, back + 0.04), Color(0.25, 0.85, 1.0), 0.13)
	d.game_prop("door", self, Vector3(-4.6, 0, back + 0.02), 2.05)
	d.game_prop("radiator", self, Vector3(-5.9, 0, back + 0.25), 0.8, 90.0)
	d.game_prop("no_smoking", self, Vector3(-3.4, 1.3, back + 0.02), 0.45)
	d.game_prop("fire_alarm", self, Vector3(-3.4, 1.0, back + 0.02), 0.14)
	# Where glasses go over the edge: hazard paint, crates and kegs.
	d.hazard(self, Vector3(0.25, 0.01, front - back - 1.0), Vector3(EDGE_X + 0.35, 0.005, (front + back) / 2.0))
	d.game_prop("crate", self, Vector3(4.4, 0, back + 0.9), 0.5, 10.0)
	d.game_prop("crate", self, Vector3(4.5, 0.5, back + 0.95), 0.5, -12.0)
	d.game_prop("pallet", self, Vector3(5.6, 0, 0.6), 1.3, 90.0)
	d.keg(self, Vector3(4.2, 0, 0.3))
	d.keg(self, Vector3(4.65, 0, 0.75))
	d.keg(self, Vector3(4.1, 0, 1.4), true)
	d.game_prop("box", self, Vector3(-5.4, 0, 1.0), 0.4, 25.0)
	d.game_prop("box", self, Vector3(-5.5, 0.4, 1.05), 0.3, -10.0)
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
	dressing.counter(root, Vector3(LANE_LENGTH, COUNTER_Y, 0.62), Vector3.ZERO)
	var x := START_X + 0.75
	while x < EDGE_X - 0.3:  # stools along the customers' side
		dressing.stool(root, Vector3(x, 0, 0.58))
		x += 0.95
	var pool := OmniLight3D.new()  # a warm pool of light on each lane
	pool.position = Vector3(0, COUNTER_Y + 1.3, 0.1)
	pool.light_color = Color(1.0, 0.75, 0.45)
	pool.light_energy = 0.7
	pool.omni_range = 3.2
	root.add_child(pool)
	box(root, Vector3(0.04, 0.005, 0.7), Vector3(EDGE_X - 0.02, COUNTER_Y + 0.003, 0), material(Color(1.0, 0.15, 0.1), 1.0, 1.5))
	for f in [0.25, 0.5, 0.75]:  # faint distance marks
		box(root, Vector3(0.02, 0.004, 0.5), Vector3(START_X + REACH * f, COUNTER_Y + 0.002, 0), material(Color(0.5, 0.4, 0.3)))
	bartender(root, id, presence, Vector3(START_X - 0.45, 0, -0.12), 90.0)  # close enough to reach the glass
	var glass := Node3D.new()
	glass.position = GLASS_REST
	root.add_child(glass)
	var grip := Node3D.new()
	grip.position = Vector3(-GLASS_R - 0.05, GLASS_H * 0.5, 0)  # on the mug's handle
	glass.add_child(grip)
	_grip[id] = grip
	props.mug(glass, GLASS_H, GLASS_R, 0.75, material(Color(0.86, 0.8, 0.38), 0.9, 0.15))
	_glass[id] = glass
	var hand := Node3D.new()
	hand.name = "Hand"
	root.add_child(hand)
	_hand[id] = hand
	var omni := OmniLight3D.new()
	omni.position = Vector3(0, COUNTER_Y + 1.6, 0.3)
	omni.light_color = Color(1.0, 0.8, 0.55)
	omni.light_energy = 0.6
	omni.omni_range = 4.0
	root.add_child(omni)
	station_label(root, id, presence, Vector3(START_X - 0.6, 2.15, 0))
	_power[id] = 0.0
	_strain[id] = 0.0


## slick: distance multiplier for the bar surface; charge_s: seconds of holding to reach full power.
func make_round_params(round_number: int, _total_rounds: int) -> Dictionary:
	var surface: Dictionary = SURFACES.pick_random()
	return {"slick": surface.slick, "surface": surface.text, "charge_s": maxf(0.9, 1.6 - 0.25 * (round_number - 1))}


func on_round_params() -> void:
	set_info(params.surface)


static func charge_power(held_s: float, charge_s: float) -> float:
	return minf(pow(held_s / charge_s, CHARGE_CURVE), 1.0)


func update_player(id: int, pressed: bool, delta: float) -> void:
	if not _charge.has(id):
		if pressed:
			_charge[id] = 0.0
			_full_s[id] = 0.0
			_start_charge(id)
		return
	if not pressed:
		submit(id, {"power": _power[id]})
		return
	_charge[id] += delta
	_power[id] = charge_power(_charge[id], float(params.charge_s))
	if _power[id] >= 1.0:
		_full_s[id] += delta
	_strain[id] = clampf(_full_s[id] / STRAIN_S, 0.0, 1.0)
	stream(id, [_power[id], _strain[id]])
	if _full_s[id] >= STRAIN_S:
		submit(id, {"power": 1.0, "held_too_long": true})


func on_live_value(id: int, value) -> void:
	if not _charging.has(id):
		_start_charge(id)
	if value is Array and value.size() == 2:
		_target[id] = value


## Every peer, when a player starts winding up: hand on the glass, the hum, the stance from now on.
func _start_charge(id: int) -> void:
	if _charging.has(id) or not _glass.has(id):
		return
	_charging[id] = sfx_loop(SND_CHARGE, _glass[id], -14.0, 0.6)
	sfx(SND_GRAB, _glass[id], -6.0)
	_hand[id].global_position = _grip[id].global_position
	rigs[id].reach("R", _hand[id], POSE_IN_S)
	_winding[id] = 0.0


func update_play(delta: float) -> void:
	super.update_play(delta)
	for id in _winding.keys():
		_pose(id, delta)


func _process(delta: float) -> void:
	super._process(delta)
	for id in _carry.keys():  # every frame, not just during play: a swing at time-up carries it too
		_carry_glass(id)


## Every peer, every frame while winding up: hand, lean, twist and shake from power and strain.
func _pose(id: int, delta: float) -> void:
	var rig: Node = rigs.get(id)
	if not is_instance_valid(rig):
		return
	if _target.has(id):  # someone else's: ease toward what they last streamed
		var k := 1.0 - exp(-delta * 18.0)
		_power[id] = lerpf(_power[id], float(_target[id][0]), k)
		_strain[id] = lerpf(_strain[id], float(_target[id][1]), k)
	_winding[id] += delta
	var p: float = _power[id]
	var wind := smoothstep(0.0, 1.0, p)
	var stance := minf(_winding[id] / POSE_IN_S, 1.0)
	var shake: float = (smoothstep(SHAKE_FROM, 1.0, p) * (1.0 + 1.5 * _strain[id])) if not is_done(id) else 0.0
	var tremble: Vector3 = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * SHAKE_HAND * shake
	var windup_at: Vector3 = rig.skeleton.global_transform * WINDUP_HAND
	_hand[id].global_position = _grip[id].global_position.lerp(windup_at, wind) + tremble
	var lean := lerpf(LEAN_START, LEAN_FULL, wind) * stance
	var jolt: float = SHAKE_DEGREES * shake
	rig.pose("spine", Vector3(0, 0, -lean * 0.6))
	rig.pose("chest", Vector3(randf_range(-jolt, jolt), TWIST_FULL * wind * stance, -lean * 0.4))
	rig.pose("head", Vector3(randf_range(-jolt, jolt), 0, randf_range(-jolt, jolt)))
	var hum = _charging.get(id)
	if is_instance_valid(hum):
		hum.pitch_scale = 0.6 + 1.2 * p + randf_range(-0.04, 0.04) * shake
		hum.volume_db = -14.0 + 5.0 * minf(shake, 1.0)
	if stance >= 1.0:  # the hand is on the handle now: pick the glass up
		_carry[id] = true


## Every peer, every frame the glass is in hand: its handle on the hand's IK target (where the IK puts
## the hand; the hand bone's attachment doesn't see the IK), never sunk into the bar.
func _carry_glass(id: int) -> void:
	var glass: Node3D = _glass.get(id)
	if not is_instance_valid(glass) or not is_instance_valid(_hand.get(id)):
		_carry.erase(id)
		return
	var at: Vector3 = glass.get_parent().to_local(_hand[id].global_position) - _grip[id].position
	if at.x > -LANE_LENGTH / 2.0 - GLASS_R:  # still over the counter
		at.y = maxf(at.y, COUNTER_Y)
	glass.position = at


## Let go of the glass on the bar where the swing brought it, ready to slide.
func _put_down(id: int) -> void:
	_carry.erase(id)
	var glass: Node3D = _glass.get(id)
	if is_instance_valid(glass):
		glass.position = Vector3(glass.position.x, COUNTER_Y, 0.0)


func force_finish(id: int) -> Dictionary:
	return {"power": _power[id] if _charge.has(id) else -1.0}


## Full power overshoots on every surface, so the sweet spot is somewhere in the wind-up.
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
	if raw.get("held_too_long", false):
		text = "HELD TOO LONG!"
	return {"error": error, "bust": bust, "text": text, "distance": distance}


func on_result(id: int, result: Dictionary) -> void:
	if not _glass.has(id):
		return
	var glass: Node3D = _glass[id]
	var rig: Node = rigs[id]
	_winding.erase(id)
	stop_sound(_charging.get(id))
	_charging[id] = null  # stays set: a late live value mustn't restart the charge
	var distance: float = result.get("distance", 0.0)
	if distance <= 0.0:
		if _carry.has(id):
			_carry.erase(id)
			create_tween().tween_property(glass, "position", GLASS_REST, 0.4)
		_straighten(rig, 0.4)
		react(id, MISS_REACTION)
		return
	# The swing: the hand whips forward from the wind-up into the glass and follows through, the
	# chest turns back past square, then they let go and straighten up.
	var grip_at: Vector3 = glass.get_parent().to_global(GLASS_REST + _grip[id].position)  # back on the bar
	var swing := create_tween()
	swing.tween_property(_hand[id], "global_position", grip_at, SWING_S).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	swing.tween_property(_hand[id], "global_position", grip_at + Vector3(0.35, 0.05, 0), 0.15).set_ease(Tween.EASE_OUT)
	swing.tween_callback(_straighten.bind(rig, 0.5))
	rig.nudge("chest", Vector3(0, 15, -4), SWING_S)
	rig.nudge("spine", Vector3(0, 0, -12), SWING_S)
	rig.nudge("head", Vector3.ZERO, SWING_S)
	sfx(SND_SWING, glass, -8.0)
	# The slide, once the hand has brought the glass back down onto the bar.
	var tween := create_tween()
	tween.tween_interval(SWING_S)
	tween.tween_callback(_put_down.bind(id))
	tween.tween_callback(sfx.bind(SND_GRAB, glass, -2.0, 1.0))
	var travel := minf(distance, REACH + 0.12)  # a glass past the edge tips off just beyond it
	var slide_s := 0.6 + 0.45 * sqrt(travel)
	tween.tween_callback(_scrape.bind(glass, slide_s))
	tween.tween_property(glass, "position:x", START_X + travel, slide_s) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if result.bust:
		tween.tween_property(glass, "rotation_degrees:z", -100.0, 0.25)
		tween.parallel().tween_property(glass, "position:y", 0.05, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tween.tween_callback(sfx.bind(SND_SMASH, glass, 0.0, 1.0))
		tween.tween_property(glass, "scale", Vector3(1.6, 0.05, 1.6), 0.08)
		react(id, BUST_REACTION, SWING_S + slide_s + 0.4)
		return
	tween.tween_callback(sfx.bind(SND_STOP, glass, -4.0, 1.0))
	react(id, PERFECT_REACTION if result.error < PERFECT else OK_REACTION, SWING_S + slide_s)


## The glass scraping along the bar, fading as it slows.
func _scrape(glass: Node3D, slide_s: float) -> void:
	var scrape := sfx(SND_SCRAPE, glass, -4.0, float(params.get("slick", 1.0)))
	var fade := scrape.create_tween()
	fade.tween_property(scrape, "volume_db", -24.0, slide_s).set_ease(Tween.EASE_IN)
	fade.tween_callback(stop_sound.bind(scrape, 0.1))


## Let go of the glass and stand up straight.
func _straighten(rig: Node, seconds: float) -> void:
	if not is_instance_valid(rig):
		return
	rig.release("R", seconds)
	for bone in ["spine", "chest", "head"]:
		rig.nudge(bone, Vector3.ZERO, seconds)


func result_events(_id: int, result: Dictionary) -> Array:
	if result.bust and result.get("distance", 0.0) > 0.0:
		return [[1, "glass fell off", false]]
	if not result.bust and result.error < PERFECT:
		return [[1, "perfect slide", true]]
	return []
