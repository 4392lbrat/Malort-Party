extends "res://malort/minigames/shared/bar_minigame.gd"
## SLIDE THE GLASS: hold to wind up, let go to swing and slide your glass down your stretch of bar.
## Get it as far as you can; over the far edge and the glass smashes. There's no meter: the bartender
## pulls their arm back further the longer you hold (power climbs slowly, then quickly), starts
## shaking near full power, and if you hold at full power for STRAIN_S they let fly anyway (full power
## always goes over).
##
## Last one standing. A round is several slides ("throws"). After each, the head barkeep (past the
## far end of the bar) shoots whoever slid it shortest; a smashed or never-slid glass counts as no
## distance at all, so if anyone smashes, every smasher is shot. If that would be everyone left,
## nobody is and they slide again (after MAX_TIES of those in a row, everyone left survives). Each
## throw the bar is wet (slides farther), dry, or sticky (shorter), and the wind-up is quicker.
## Points: one for each player shot before you. Drinks: shot (2, drink), last one standing (2,
## give), a perfect slide (1, give).
##
## The controlling peer streams [power, strain] (strain: 0-1 of STRAIN_S at full power); every peer
## poses its copy of the bartender from that, and swings when the host shows the result. The host
## judges each throw (_verdict_rpc: the barkeep's shots) and starts the next (_throw_rpc).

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
const SND_RACK := "res://audio/sfx/manufacture_gun_reload.ogg"
const KEEP_GUN_LENGTH := 0.75
const VERDICT_DELAY := 2.4  # after the last result, for the glasses to stop
const KEEP_SHOT_S := 1.3  # the barkeep's turn, aim and shot, per player
const NEXT_THROW_DELAY := 1.2  # after the last shot
const MAX_TIES := 3

## Every peer: a throw was judged (shot: who the barkeep shoots; tie: everyone left tied, slide again).
signal judged(throw: int, shot: Array, tie: bool)

var throw_number := 0  # every peer: this round's slide, from 1
var _in: Array = []  # host: still standing
var _out_before: Dictionary = {}  # host: id -> how many were out already when they were shot
var _judged := 0  # host: the last throw judged
var _ties := 0  # host: throws in a row where everyone tied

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
var _keep: Node3D  # the head barkeep
var _keep_rig: Node
var _keep_gun: Node3D
var _keep_queue: Array = []  # ids waiting to be shot
var _keep_busy: bool = false


func _ready() -> void:
	play_seconds = 12.0  # a throw
	results_seconds = 4.0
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
	_build_keep(back)


## The head barkeep: past the far end of the bar, watching the lanes, his gun held low in both hands.
func _build_keep(back: float) -> void:
	_keep = head_barkeep(self, Vector3(EDGE_X + 1.05, 0, back + 1.0), -90.0)
	_keep_rig = rig_of(_keep)
	_keep_gun = game_gun("firearm", self, KEEP_GUN_LENGTH)
	for grip in [["GripR", Vector3(0.0, -0.1, 0.16)], ["GripL", Vector3(0.0, -0.06, -0.14)]]:
		var g := Node3D.new()
		g.name = grip[0]
		g.position = grip[1]
		_keep_gun.add_child(g)
	_keep_gun.global_transform = _keep_hold(false, Vector3.ZERO)
	_keep_rig.reach("R", _keep_gun.get_node("GripR"), 0.01)
	_keep_rig.reach("L", _keep_gun.get_node("GripL"), 0.01)


## Where the barkeep holds his gun: low across him, or up at the shoulder aimed at `target`.
func _keep_hold(aiming: bool, target: Vector3) -> Transform3D:
	var fwd := -_keep.global_basis.z.normalized()  # the character faces its -Z (character() turns it)
	var right := fwd.cross(Vector3.UP).normalized()
	if not aiming:
		var at := _keep.global_position + fwd * 0.32 + right * 0.05 + Vector3.UP * 0.95
		return Transform3D(Basis.looking_at(fwd * 1.0 + Vector3.DOWN * 0.7 - right * 0.4), at)
	var at := _keep.global_position + fwd * 0.42 + right * 0.1 + Vector3.UP * 1.38
	return Transform3D(Basis.looking_at(target - at), at)


## Every peer: this player broke their glass. The barkeep gets to them in turn.
func _call_keep(id: int) -> void:
	if not is_instance_valid(_keep) or id in _keep_queue or is_shot(id):
		return
	_keep_queue.append(id)
	if not _keep_busy:
		_keep_next()


func _keep_next() -> void:
	while not _keep_queue.is_empty() and (is_shot(_keep_queue[0]) or not is_instance_valid(rigs.get(_keep_queue[0]))):
		_keep_queue.pop_front()
	if _keep_queue.is_empty():
		_keep_busy = false
		get_tree().create_timer(1.2).timeout.connect(_keep_lower)
		return
	_keep_busy = true
	var id: int = _keep_queue.pop_front()
	var victim: Node = rigs[id]
	victim.hands_up()
	sfx(SND_RACK, _keep_gun, 0.0)
	var to: Vector3 = victim.model.global_position - _keep.global_position
	var yaw_from := _keep.rotation.y
	var yaw_to := atan2(-to.x, -to.z)
	var from_xf := _keep_gun.global_transform
	var turn := create_tween()
	turn.tween_method(func(t: float) -> void:
		if not is_instance_valid(_keep):
			return
		_keep.rotation.y = lerp_angle(yaw_from, yaw_to, t)
		var aim := _keep_hold(true, victim.bone_position("head"))
		_keep_gun.global_transform = from_xf.interpolate_with(aim, t), 0.0, 1.0, 0.4) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	turn.tween_interval(0.3)
	turn.tween_callback(func() -> void:
		fire_gun(_keep_gun)
		shoot_dead(id, _keep_gun.get_node("Muzzle").global_position))
	turn.tween_interval(0.55)
	turn.tween_callback(_keep_next)


## Back to watching, gun low, once nobody's left to shoot.
func _keep_lower() -> void:
	if _keep_busy or not is_instance_valid(_keep_gun):
		return
	var from_xf := _keep_gun.global_transform
	create_tween().tween_method(func(t: float) -> void:
		if not _keep_busy and is_instance_valid(_keep_gun):
			_keep_gun.global_transform = from_xf.interpolate_with(_keep_hold(false, Vector3.ZERO), t), 0.0, 1.0, 0.5)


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
	# Beside them at the lane's height, not overhead: above their heads, a full lobby's labels
	# pile onto the lane behind.
	var tag := station_label(root, id, presence, Vector3(START_X - 0.95, COUNTER_Y + 0.3, 0))
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tag.pixel_size = 0.0036
	_power[id] = 0.0
	_strain[id] = 0.0


func make_round_params(_round_number: int, _total_rounds: int) -> Dictionary:
	_in = player_ids.duplicate()
	return _throw_params(1)


## Host: a throw's params. slick: distance multiplier for the bar surface; charge_s: seconds of
## holding to reach full power; in: who's still standing.
func _throw_params(n: int) -> Dictionary:
	var surface: Dictionary = SURFACES.pick_random()
	return {"throw": n, "slick": surface.slick, "surface": surface.text, "in": _in.duplicate(),
		"charge_s": maxf(0.9, 1.6 - 0.2 * (n - 1))}


func on_round_params() -> void:
	throw_number = int(params.throw)
	_show_throw_info()


func _show_throw_info() -> void:
	var left: int = params.get("in", player_ids).size()
	set_info(params.surface if left == player_ids.size() else "%d LEFT  -  %s" % [left, params.surface])


func in_play() -> Array:
	return _in


func on_player_left(id: int) -> void:
	_in.erase(id)
	super.on_player_left(id)


## Host: everyone still standing has slid. Shoot the shortest (or have them all go again), then the
## next throw, or the end of the round.
func on_all_in() -> void:
	if round_over or _judged == throw_number:
		return
	_judged = throw_number
	var distance := {}
	for id in _in:
		var r: Dictionary = _results.get(id, {})
		distance[id] = 0.0 if r.get("bust", true) else float(r.get("distance", 0.0))
		if not r.get("bust", true) and float(r.get("error", INF)) < PERFECT:
			malort_event.emit(id, 1, "perfect slide", true)
	var shot: Array = []
	var tie := false
	if _in.size() >= 2:
		var low: float = distance.values().min()
		shot = _in.filter(func(id): return float(distance[id]) <= low + 0.0001)
		tie = shot.size() == _in.size()
	_ties = _ties + 1 if tie else 0
	if tie:
		shot = []
	await get_tree().create_timer(VERDICT_DELAY).timeout
	if round_over or not is_inside_tree():
		return
	shot = shot.filter(func(id): return id in _in)  # not anyone who left meanwhile
	for id in shot:
		_out_before[id] = player_ids.size() - _in.size()
		malort_event.emit(id, 2, "shot by the barkeep", false)
	for id in shot:
		_in.erase(id)
	_verdict_rpc.rpc(throw_number, shot, tie)
	await get_tree().create_timer(KEEP_SHOT_S * shot.size() + NEXT_THROW_DELAY).timeout
	if round_over or not is_inside_tree():
		return
	if _in.size() <= 1 or _ties >= MAX_TIES:
		_finish_elimination()
	else:
		_throw_rpc.rpc(_throw_params(throw_number + 1))


## Host: one left (or a run of ties): one point for each player shot before you.
func _finish_elimination() -> void:
	var out := player_ids.size() - _in.size()
	var points := {}
	for id in player_ids:
		points[id] = out if id in _in else int(_out_before.get(id, 0))
	if _in.size() == 1 and player_ids.size() >= 2:
		malort_event.emit(_in[0], 2, "last one standing", true)
	finish_round(points)


## Every peer: the barkeep shoots the shortest, one after another (or everyone tied: again).
@rpc("authority", "call_local", "reliable")
func _verdict_rpc(n: int, shot: Array, tie: bool) -> void:
	for id in shot:
		var l: Label3D = _station_labels.get(id)
		if l:
			l.text += "\nSHORTEST"
		_call_keep(id)
	if tie:
		set_info("ALL TIED  -  SLIDE AGAIN")
	judged.emit(n, shot, tie)


## Every peer: the next throw. Everyone still standing gets a fresh glass and slides again.
@rpc("authority", "call_local", "reliable")
func _throw_rpc(p: Dictionary) -> void:
	params = p
	throw_number = int(p.throw)
	var standing: Array = p.get("in", [])
	_results.clear()
	for id in player_ids:
		if not id in standing:
			_done[id] = true
			continue
		_done.erase(id)
		_charge.erase(id)
		_full_s.erase(id)
		_target.erase(id)
		_winding.erase(id)
		_carry.erase(id)
		stop_sound(_charging.get(id))
		_charging.erase(id)
		_power[id] = 0.0
		_strain[id] = 0.0
		var glass: Node3D = _glass.get(id)
		if is_instance_valid(glass):
			glass.position = GLASS_REST
			glass.rotation = Vector3.ZERO
			glass.scale = Vector3.ONE
		set_station_text(id, "")
	_show_throw_info()
	playing = true
	_time_up = false
	_deadline_ms = Time.get_ticks_msec() + int(play_seconds * 1000.0)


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


## Drinks come from each throw's verdict (on_all_in), not from single results.
func result_events(_id: int, _result: Dictionary) -> Array:
	return []
