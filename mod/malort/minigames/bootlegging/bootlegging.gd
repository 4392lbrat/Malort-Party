extends "res://malort/minigames/shared/arena_minigame.gd"
## BOOTLEGGING: a Prohibition run up a long back alley to the getaway truck, grabbing whiskey on the
## way. Up on a tower at the far end a revenue agent with a searchlight plays stop and go:
##   - SNEAK: his back is turned. Run, and walk over bottles to pick them up. Every bottle you carry
##     slows you a little (BOTTLE_SLOW each, down to MIN_SPEED).
##   - A warning sound and a flickering light: he's turning round. From round 2 he sometimes doesn't.
##   - FREEZE: the light is on. Anyone who moves (GRACE_MS after it comes on) is shot dead and their
##     bottles smash. Being shoved counts as moving: the shove's kill is the pusher's (+1).
##   - Shove (action_1): you draw back for SHOVE_WINDUP_MS, rooted, then shove whoever is just in
##     front of you then.
##   - Brace (action_2): plant your feet for BRACE_MS (BRACE_COOLDOWN_MS between braces). A shove that
##     lands on you while you're braced bounces off: the shover is knocked back instead, and if that
##     gets them shot the kill is yours (+1).
##   - Reach the truck to bank what you carry: 1 point a bottle, +1 for the first one there.
##   - At dawn (time up) anyone still in the alley is caught and scores nothing.
##
## The host decides everything: the phases (_phase_rpc), pickups (_pickup_rpc), shoves and braces
## (_push_request_rpc -> _windup_rpc, then _push_rpc when it lands; _brace_request_rpc -> _brace_rpc;
## whoever is knocked has it applied by their own peer), who moved under the light (from each
## player's synced position) and who got to the truck (_escape_rpc).

## Every peer: the agent shot this player (for tests).
signal shot_by_fed(id: int)
## Every peer: this player reached the truck with this many points (for tests).
signal escaped(id: int, points: int)
## Every peer: the agent's phase changed (SNEAK, WARN, FREEZE).
signal phase_changed(phase: int)
## Every peer: this player started a shove (it lands SHOVE_WINDUP_MS later).
signal shove_started(id: int)
## Every peer: this player braced.
signal braced(id: int)
## Every peer: a shove landed. hits: who was knocked; braced_by: who it bounced off (NOBODY: no one).
signal shove_landed(pusher: int, hits: Array, braced_by: int)

enum { SNEAK, WARN, FREEZE }

const HALF_W := 5.0  # the alley, wall to wall
const START_Z := 3.0
const FINISH_Z := -38.0  # cross it to reach the truck
const TRUCK_Z := -40.6
const TOWER_Z := -46.0
const PLATFORM_Y := 3.2
const LANE := 2.5  # crates and kegs only stand outside |x| < LANE

const PICKUP_RADIUS := 0.75
const BOTTLE_SLOW := 0.06
const MIN_SPEED := 0.55
const GRACE_MS := 350  # after the light comes on, before moving counts
const MOVE_LIMIT := 0.15  # metres from where you stood when the light came on (+ GRACE_MS): shot
const PUSH_RANGE := 1.3
const PUSH_CONE := 0.35  # dot product: about 70 degrees either side of the way you face
const PUSH_SPEED := 6.0
const PUSH_COOLDOWN_MS := 700
const PUSH_CREDIT_MS := 1500
const SHOVE_WINDUP_MS := 350  # the tell: time to see a shove coming and brace
const BRACE_MS := 250  # a brace only holds this long: it must start in the last BRACE_MS of the wind-up
const BRACE_COOLDOWN_MS := 1200  # from the start of one brace to the next, worked or not
const END_DELAY_S := 1.6  # after the last player is out, before the round ends

const CAMERA_OFFSET := Vector3(0, 11.5, 8.5)
const CAMERA_LOOK := Vector3(0, 0, -3.0)
const FLOOR_SCALE := 1.7  # bottles lying about are drawn big so they read from the high camera
const HELD_POSITION := Vector3(0, 0.9, 0)  # in the right hand, hanging by the neck (as in Firewater)
const HELD_ROTATION := Vector3(PI, 0, 0)
const FED_LOOK := {"customization": ["drill_sgt_hat", "sunglasses", "blue"]}  # read like a presence

const SND_WARN := "res://audio/sfx/escalator_pit_fail_alert.ogg"
const SND_LIGHT_ON := ["res://audio/unique/kato/kato_breaker switch new1.ogg", "res://audio/unique/kato/kato_breaker switch new2.ogg"]
const SND_LIGHT_OFF := "res://audio/sfx/flashlight_off.ogg"
const SND_HUM := "res://audio/unique/kato/kato_light hum loop.ogg"
const SND_PICKUP := [AUDIO + "bottle_pickup_1.ogg", AUDIO + "bottle_pickup_2.ogg"]
const SND_SMASH := [AUDIO + "glass_smash_1.ogg", AUDIO + "glass_smash_2.ogg", AUDIO + "glass_smash_3.ogg"]
const SND_PUSH := "res://audio/unique/disco dodge/dd shove.ogg"
const SND_BRACE := "res://audio/unique/disco dodge/footstep_dirt_02.ogg"
const SND_BOUNCE := "res://audio/unique/disco dodge/dd fall impact2.ogg"
const SND_ENGINE := "res://minigames/forklift_certified/audio/forklift certified engine.ogg"
const WHISKEY := Color(0.85, 0.5, 0.15)

var phase: int = SNEAK  # every peer
var carried: Dictionary = {}  # every peer: id -> bottles in hand
var bottles: Dictionary = {}  # every peer: bottle index -> Node3D, while it lies in the alley
var escaped_ids: Dictionary = {}  # every peer: id -> points banked

var _phase_end_ms: int = 0  # host
var _fake := false  # host: this warning is a bluff
var _watch_from_ms: int = 0  # host: moving counts from here
var _refs: Dictionary = {}  # host: id -> where they stood (Vector2) while the light is on
var _pushed_by: Dictionary = {}  # host: id -> [who knocked them, until ms, kill cause]
var _last_push_ms: Dictionary = {}  # host
var _last_brace_ms: Dictionary = {}  # host: id -> when their latest brace started
var _windups: Array = []  # host: shoves on their way: [pusher, from, facing, lands at ms]
var _rooted_until: Dictionary = {}  # controlling peer: id -> ms; no moving while winding up or braced
var _my_push_ms: Dictionary = {}  # controlling peer: the cooldowns, kept here too so a rejected
var _my_brace_ms: Dictionary = {}  # press doesn't root you
var _dawn := false  # host: time is up
var _ending := false  # host: the round is about to end
var _fed: Node3D  # the agent's turntable: he, his gun and his searchlight turn together
var _fed_model: Node3D
var _fed_rig: Node
var _gun: Node3D
var _lens: MeshInstance3D  # the searchlight's glass, glaring while it's on
var _wash: DirectionalLight3D
var _hum: Node
var _held: Dictionary = {}  # every peer: id -> the bottle node in their hand
var _cam_z: float = START_Z
var _turn: Tween  # the agent turning round


func _ready() -> void:
	play_seconds = 60.0
	results_seconds = 5.0
	ambience_sound = "res://audio/unique/kato/kato_light hum loop.ogg"
	ambience_db = -30.0
	super._ready()


# --- The alley ---------------------------------------------------------------------------------

func build_arena() -> void:
	var d: Node = dressing
	var length := START_Z - TOWER_Z + 6.0
	var mid_z := (START_Z + TOWER_Z) / 2.0
	solid_box(world, Vector3(HALF_W * 2.0 + 1.0, 0.2, length), Vector3(0, -0.1, mid_z), d.surface("concrete", Color(0.55, 0.53, 0.52)))
	for side in [-1.0, 1.0]:  # brick walls either side, a pipe along the top
		var x: float = side * (HALF_W + 0.3)
		blocker(world, Vector3(0.6, 3.0, length), Vector3(x, 1.5, mid_z))
		d.slab(world, Vector3(0.6, 2.6, length), Vector3(x, 1.3, mid_z), "brick")
		d.pipe(world, Vector3(x - side * 0.35, 2.4, START_Z + 2.0), Vector3(x - side * 0.35, 2.4, TOWER_Z - 2.0), 0.06, 2.0)
	blocker(world, Vector3(HALF_W * 2.0, 3.0, 0.6), Vector3(0, 1.5, START_Z + 1.6))  # behind the start
	d.slab(world, Vector3(HALF_W * 2.0, 2.6, 0.6), Vector3(0, 1.3, START_Z + 1.6), "brick")
	d.hazard(world, Vector3(HALF_W * 2.0, 0.02, 0.4), Vector3(0, 0.01, FINISH_Z))
	_clutter()
	_truck()
	_tower()
	_lights()
	add_camera(Vector3(0, 0, START_Z) + CAMERA_OFFSET, Vector3(0, 0, START_Z) + CAMERA_LOOK, 50.0)
	set_info("SNEAK UP TO THE TRUCK")


func spawn_points(count: int) -> Array:
	var out: Array = []
	for i in maxi(count, 1):
		out.append(Vector3((i - (count - 1) / 2.0) * 1.6, 0, START_Z - 0.4))
	return out


## Crates, kegs and bins along the walls (never in the middle lane). The same on every peer.
func _clutter() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var z := START_Z - 5.0
	while z > FINISH_Z + 3.0:
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var x := side * rng.randf_range(LANE + 0.6, HALF_W - 0.6)
		var kind := rng.randi_range(0, 2)
		if kind == 0:
			blocker(world, Vector3(0.9, 1.0, 0.9), Vector3(x, 0.5, z))
			dressing.game_prop("crate", world, Vector3(x, 0, z), 0.9, rng.randf_range(-20, 20))
			if rng.randf() < 0.5:
				dressing.game_prop("crate", world, Vector3(x, 0.9, z), 0.7, rng.randf_range(-30, 30))
		elif kind == 1:
			blocker(world, Vector3(0.8, 1.0, 0.8), Vector3(x, 0.5, z))
			dressing.keg(world, Vector3(x, 0, z))
		else:
			blocker(world, Vector3(1.2, 0.8, 0.8), Vector3(x, 0.4, z))
			dressing.game_prop("pallet", world, Vector3(x, 0, z), 0.25, 90.0)
			dressing.game_prop("box", world, Vector3(x, 0.25, z), 0.5, rng.randf_range(-20, 20))
		z -= rng.randf_range(3.0, 5.5)


## Host: a bottle may lie here (clear of the clutter, which stays outside the lane).
func _clear_spot(x: float, z: float) -> bool:
	return absf(x) < LANE or absf(x) > HALF_W - 0.4


## The getaway truck, side-on across the top of the alley, crates on its bed.
func _truck() -> void:
	var t := Node3D.new()
	t.name = "Truck"
	t.position = Vector3(0, 0, TRUCK_Z)
	world.add_child(t)
	blocker(world, Vector3(5.2, 1.6, 2.0), Vector3(0, 0.8, TRUCK_Z))
	var paint := material(Color(0.12, 0.2, 0.14))
	paint.roughness = 0.5
	paint.metallic = 0.0  # a metallic sheen bands into rings under the posterize filter
	var dark := material(Color(0.05, 0.05, 0.05))
	box(t, Vector3(4.6, 0.25, 1.9), Vector3(-0.3, 0.75, 0), dressing.surface("dark_steel"))  # chassis
	box(t, Vector3(3.0, 0.08, 1.9), Vector3(-0.9, 0.9, 0), dressing.surface("dark_planks"))  # bed
	for z in [-0.92, 0.92]:  # bed sides
		box(t, Vector3(3.0, 0.4, 0.06), Vector3(-0.9, 1.1, z), dressing.surface("dark_planks"))
	box(t, Vector3(0.06, 0.4, 1.9), Vector3(-2.4, 1.1, 0), dressing.surface("dark_planks"))
	box(t, Vector3(1.2, 1.2, 1.8), Vector3(1.2, 1.45, 0), paint)  # cab
	box(t, Vector3(0.05, 0.45, 1.5), Vector3(1.81, 1.7, 0), material(Color(0.25, 0.32, 0.38), 0.6, 0.15))  # windscreen
	box(t, Vector3(0.9, 0.7, 1.4), Vector3(2.2, 1.15, 0), paint)  # bonnet
	box(t, Vector3(0.08, 0.6, 1.2), Vector3(2.66, 1.15, 0), dressing.surface("steel"))  # grille
	for x in [-1.6, 1.8]:
		for z in [-0.95, 0.95]:
			var wheel := cylinder(t, 0.42, 0.28, Vector3(x, 0.42, z), dark)
			wheel.rotation.x = PI / 2.0
	for i in 3:  # cargo
		dressing.game_prop("crate", t, Vector3(-2.0 + i * 0.55, 0.95, -0.45), 0.5, 10.0 * i)
	var lamp := OmniLight3D.new()  # a lantern hung off the cab
	lamp.position = Vector3(0.4, 2.3, 1.2)
	lamp.light_color = Color(1.0, 0.7, 0.35)
	lamp.light_energy = 2.5
	lamp.omni_range = 6.0
	t.add_child(lamp)
	cylinder(t, 0.07, 0.16, Vector3(0.4, 2.2, 1.0), material(Color(1.0, 0.75, 0.4), 1.0, 3.0))


## Where this escaped player stands on the truck's bed.
func _bed_spot(index: int) -> Vector3:
	return Vector3(-2.05 + (index % 4) * 0.8, 0.94, TRUCK_Z + (0.6 if index % 2 == 0 else 0.05))  # staggered: names apart


## The revenue agent's tower behind the truck: legs, a platform, the agent, his gun and searchlight.
func _tower() -> void:
	var steel: Material = dressing.surface("rust")
	for x in [-1.0, 1.0]:
		for z in [-1.0, 1.0]:
			box(world, Vector3(0.18, PLATFORM_Y, 0.18), Vector3(x, PLATFORM_Y / 2.0, TOWER_Z + z), steel)
	box(world, Vector3(2.6, 0.15, 2.6), Vector3(0, PLATFORM_Y, TOWER_Z), dressing.surface("dark_planks"))
	for z in [-1.25, 1.25]:  # railings
		box(world, Vector3(2.6, 0.06, 0.06), Vector3(0, PLATFORM_Y + 0.9, TOWER_Z + z), steel)
	_fed = Node3D.new()
	_fed.name = "Fed"
	_fed.position = Vector3(0, PLATFORM_Y + 0.08, TOWER_Z)
	_fed.rotation.y = PI  # back turned to the alley
	add_child(_fed)
	_fed_model = character(_fed, FED_LOOK, Vector3.ZERO, 0.0)  # faces the turntable's +Z
	var mesh: GeometryInstance3D = _fed_model.get_node_or_null("Armature/Skeleton3D/character mesh")
	if mesh:
		mesh.material_overlay = material(Color(0.02, 0.03, 0.05), 0.55)
	_fed_rig = rig_of(_fed_model)
	_gun = game_gun("firearm", _fed, 0.75)
	_gun.transform = _gun_low()
	for grip in [["GripR", Vector3(0.0, -0.1, 0.16)], ["GripL", Vector3(0.0, -0.06, -0.14)]]:
		var g := Node3D.new()
		g.name = grip[0]
		g.position = grip[1]
		_gun.add_child(g)
	_fed_rig.reach("R", _gun.get_node("GripR"), 0.01)
	_fed_rig.reach("L", _gun.get_node("GripL"), 0.01)
	# The searchlight on a post beside him: a lamp whose glass glares while it's on, and the light.
	var lamp := Node3D.new()
	lamp.position = Vector3(0.75, 1.6, 0.0)
	_fed.add_child(lamp)
	box(_fed, Vector3(0.08, 1.6, 0.08), Vector3(0.75, 0.8, 0), steel)
	var head := cylinder(lamp, 0.22, 0.4, Vector3.ZERO, dressing.surface("dark_steel"), 0.26)
	head.rotation.x = PI / 2.0
	_lens = cylinder(lamp, 0.21, 0.03, Vector3(0, 0, 0.2), material(Color(0.9, 0.95, 1.0), 1.0, 6.0))  # lit: glares
	_lens.rotation.x = PI / 2.0
	_lens.visible = false


## The agent's gun, low across him (in his turntable's frame: he faces +Z, his right is -X).
func _gun_low() -> Transform3D:
	return Transform3D(Basis.looking_at(Vector3(0.4, -0.7, 1.0)), Vector3(-0.05, 0.95, 0.32))


## The agent's gun up at his shoulder, aimed at `target` (global).
func _gun_aimed(target: Vector3) -> Transform3D:
	var fwd := _fed.global_basis.z
	var right := fwd.cross(Vector3.UP).normalized()
	var at := _fed.global_position + fwd * 0.42 + right * 0.1 + Vector3.UP * 1.38
	return Transform3D(Basis.looking_at(target - at), at)


func _lights() -> void:
	var moon := DirectionalLight3D.new()  # a dim blue night
	moon.rotation_degrees = Vector3(-65, 30, 0)
	moon.light_color = Color(0.8, 0.8, 0.85)  # near grey: the posterize filter bands tinted greys
	moon.light_energy = 1.5
	add_child(moon)
	var z := START_Z - 3.0
	var side := 1.0
	while z > TOWER_Z:  # a lamp over a back door every few metres, alternating walls
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(side * (HALF_W - 0.4), 2.6, z)
		lamp.light_color = Color(1.0, 0.72, 0.42)
		lamp.light_energy = 3.2
		lamp.omni_range = 9.0
		add_child(lamp)
		cylinder(world, 0.06, 0.14, lamp.position + Vector3(0, 0.12, 0), material(Color(1.0, 0.75, 0.4), 1.0, 3.0))
		dressing.game_prop("door", world, Vector3(side * (HALF_W - 0.02), 0, z), 2.0, -90.0 * side)
		z -= 7.5
		side = -side
	# The searchlight: while it's on the whole alley is washed from the tower, evenly (a soft spot
	# would band under the game's posterize filter), with long shadows toward us.
	_wash = DirectionalLight3D.new()
	_wash.light_color = Color(1.0, 0.97, 0.9)
	_wash.light_energy = 0.0
	_wash.shadow_enabled = true
	_wash.directional_shadow_max_distance = 60.0
	add_child(_wash)
	_wash.basis = Basis.looking_at(Vector3(0, -0.45, 1.0))


# --- Round ---------------------------------------------------------------------------------------

## Host: where the bottles lie, and how the agent plays (quicker and trickier every round).
func make_round_params(round_index: int, _total_rounds: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var want := 10 + 3 * player_ids.size()
	var spots: Array = []
	var tries := 0
	while spots.size() < want and tries < 2000:
		tries += 1
		var x := rng.randf_range(-HALF_W + 0.7, HALF_W - 0.7)
		var z := rng.randf_range(FINISH_Z + 2.0, START_Z - 3.0)
		if not _clear_spot(x, z):
			continue
		if spots.any(func(s): return Vector2(s[0], s[1]).distance_to(Vector2(x, z)) < 1.6):
			continue
		spots.append([snappedf(x, 0.01), snappedf(z, 0.01)])
	var r := maxi(round_index, 1)
	return {"bottles": spots, "sneak": [maxf(1.6, 2.6 - 0.4 * (r - 1)), maxf(3.2, 4.8 - 0.5 * (r - 1))],
		"warn": maxf(0.6, 0.95 - 0.15 * (r - 1)), "freeze": [1.8, 3.2], "bluff": 0.0 if r == 1 else 0.25}


func on_round_params() -> void:
	super.on_round_params()
	_windups.clear()
	_rooted_until.clear()
	for env in find_children("*", "WorldEnvironment", false, false):  # brighter than a bar: it's outdoors
		env.environment.ambient_light_color = Color(0.5, 0.48, 0.46)
		env.environment.ambient_light_energy = 1.2
	var list: Array = params.get("bottles", [])
	for i in list.size():
		var node := Node3D.new()
		node.name = "Whiskey%d" % i
		add_child(node)
		node.position = Vector3(float(list[i][0]), 0.0, float(list[i][1]))
		var bottle: Node3D = props.liquor_bottle(node, 0)
		bottle.scale = Vector3.ONE * FLOOR_SCALE
		var ring := cylinder(node, 0.38, 0.01, Vector3(0, 0.01, 0), material(WHISKEY, 0.35, 1.2))
		ring.name = "Ring"
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.rotation.y = i * 1.7
		bottles[i] = node
	for id in player_ids:
		carried[id] = 0


func on_play_started() -> void:
	super.on_play_started()
	if multiplayer.is_server():
		_set_phase(SNEAK, randf_range(3.0, 4.0))


func speed_factor(id: int) -> float:
	if escaped_ids.has(id) or Time.get_ticks_msec() < int(_rooted_until.get(id, 0)):
		return 0.0
	return maxf(MIN_SPEED, 1.0 - BOTTLE_SLOW * int(carried.get(id, 0)))


## The host ends the round itself: when everyone is out (shot or on the truck) or at dawn.
func last_one_standing_wins() -> bool:
	return false


func update_play(delta: float) -> void:
	_read_buttons()
	_follow_camera(delta)
	for i in bottles:
		bottles[i].rotate_y(delta * 1.2)
	if phase == WARN and _wash:  # the light sputters as he turns
		var lit := (Time.get_ticks_msec() / 90) % 3 == 0
		_wash.light_energy = 0.35 if lit else 0.0
		_lens.visible = lit
	if not multiplayer.is_server() or round_over or _dawn:
		return
	_host_phase()
	_host_shoves()
	_host_pickups()
	_host_watch()
	_host_escapes()
	if alive_ids().is_empty() and not _ending:
		_ending = true
		get_tree().create_timer(END_DELAY_S).timeout.connect(_finish)


## Host, at dawn: everyone still in the alley is caught (nothing banked).
func on_time_up() -> void:
	if round_over or _ending:
		return
	_dawn = true
	_ending = true
	var caught: Array = alive_ids()
	for id in caught:
		malort_event.emit(id, 1, "caught at dawn", false)
	_caught_rpc.rpc(caught)
	get_tree().create_timer(END_DELAY_S + 0.4).timeout.connect(_finish)


func _finish() -> void:
	if not round_over:
		finish_round(_scores.duplicate())


func on_killed(id: int, killer_id: int, cause: String) -> void:
	malort_event.emit(id, 2, "shot by the fed", false)
	if killer_id != NOBODY and killer_id != id:
		var reason := "bounced someone into the light" if cause == "bounced" else "shoved someone into the light"
		malort_event.emit(killer_id, 1, reason, true)


# --- Host ----------------------------------------------------------------------------------------

func _host_phase() -> void:
	var now := Time.get_ticks_msec()
	if now < _phase_end_ms:
		return
	match phase:
		SNEAK:
			_fake = randf() < float(params.get("bluff", 0.0))
			_set_phase(WARN, float(params.get("warn", 0.9)))
		WARN:
			if _fake:
				_set_phase(SNEAK, _range("sneak"))
			else:
				_set_phase(FREEZE, _range("freeze"))
		FREEZE:
			_set_phase(SNEAK, _range("sneak"))


func _range(key: String) -> float:
	var r: Array = params.get(key, [2.0, 3.0])
	return randf_range(float(r[0]), float(r[1]))


func _set_phase(p: int, seconds: float) -> void:
	var now := Time.get_ticks_msec()
	_phase_end_ms = now + int(seconds * 1000.0)
	if p == FREEZE:
		_watch_from_ms = now + GRACE_MS
		_refs.clear()
	_phase_rpc.rpc(p)


func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)


## Host: anyone who moves under the light is shot.
func _host_watch() -> void:
	var now := Time.get_ticks_msec()
	if phase != FREEZE or now < _watch_from_ms:
		return
	for id in alive_ids():
		if escaped_ids.has(id):
			continue
		var at: Vector2 = _flat(players[id].net_position)
		if not _refs.has(id):
			_refs[id] = at  # where they stand once the grace is over: any creep from here counts
		elif at.distance_to(_refs[id]) > MOVE_LIMIT:
			_gun_down(id)


func _gun_down(id: int) -> void:
	var pushed: Array = _pushed_by.get(id, [])
	var killer: int = NOBODY
	var cause := "shot"
	if not pushed.is_empty() and Time.get_ticks_msec() < int(pushed[1]):
		killer = pushed[0]  # knocked into the light: the pusher's (or the bracer's) kill
		cause = pushed[2]
	_shoot_rpc.rpc(id)
	kill(id, killer, cause)


func _host_pickups() -> void:
	for id in alive_ids():
		if escaped_ids.has(id):
			continue
		var at: Vector2 = _flat(players[id].net_position)
		for i in bottles.keys():
			if _flat(bottles[i].position).distance_to(at) < PICKUP_RADIUS:
				_pickup_rpc.rpc(i, id)


func _host_escapes() -> void:
	for id in alive_ids():
		if escaped_ids.has(id) or players[id].net_position.z > FINISH_Z:
			continue
		var first := escaped_ids.is_empty()
		var points: int = int(carried.get(id, 0)) + (1 if first else 0)
		_scores[id] = int(_scores.get(id, 0)) + points
		_alive.erase(id)
		if first:
			malort_event.emit(id, 1, "first to the truck", true)
		_escape_rpc.rpc(id, points)


## Controlling peer: the buttons, for the players this peer controls. Pressing roots you at once
## (the host's copy of the cooldown decides whether it counts).
func _read_buttons() -> void:
	var now := Time.get_ticks_msec()
	for id in players:
		if not controls(id):
			continue
		var shove := action_pressed(id)  # read every frame, for the edge detection
		var brace := button_pressed(id, "brace", "action_2")
		if not is_alive(id) or escaped_ids.has(id) or _dawn:
			continue
		if shove and now - int(_my_push_ms.get(id, -PUSH_COOLDOWN_MS)) >= PUSH_COOLDOWN_MS:
			_my_push_ms[id] = now
			_rooted_until[id] = maxi(int(_rooted_until.get(id, 0)), now + SHOVE_WINDUP_MS)
			var p: Node3D = players[id]
			_push_request_rpc.rpc_id(1, id, p.position, p.net_facing)
		if brace and now - int(_my_brace_ms.get(id, -BRACE_COOLDOWN_MS)) >= BRACE_COOLDOWN_MS:
			_my_brace_ms[id] = now
			_rooted_until[id] = maxi(int(_rooted_until.get(id, 0)), now + BRACE_MS)
			_brace_request_rpc.rpc_id(1, id)


## Online, only a player's own peer presses their buttons.
func _sender_ok(player_id: int) -> bool:
	var sender := multiplayer.get_remote_sender_id()
	return GameManager.local_game or sender == player_id or sender == 0


## Controlling peer -> host: start a shove from here, this way. It lands SHOVE_WINDUP_MS later.
@rpc("any_peer", "call_local", "reliable")
func _push_request_rpc(player_id: int, from: Vector3, facing: float) -> void:
	if not multiplayer.is_server() or round_over or not playing or _dawn or not _sender_ok(player_id):
		return
	if not is_alive(player_id) or escaped_ids.has(player_id):
		return
	var now := Time.get_ticks_msec()
	if now - int(_last_push_ms.get(player_id, -PUSH_COOLDOWN_MS)) < PUSH_COOLDOWN_MS:
		return
	_last_push_ms[player_id] = now
	_windups.append([player_id, from, facing, now + SHOVE_WINDUP_MS])
	_windup_rpc.rpc(player_id)


## Controlling peer -> host: brace now.
@rpc("any_peer", "call_local", "reliable")
func _brace_request_rpc(player_id: int) -> void:
	if not multiplayer.is_server() or round_over or not playing or _dawn or not _sender_ok(player_id):
		return
	if not is_alive(player_id) or escaped_ids.has(player_id):
		return
	var now := Time.get_ticks_msec()
	if now - int(_last_brace_ms.get(player_id, -BRACE_COOLDOWN_MS)) < BRACE_COOLDOWN_MS:
		return
	_last_brace_ms[player_id] = now
	_brace_rpc.rpc(player_id)


func _is_braced(id: int, now: int) -> bool:
	return _last_brace_ms.has(id) and now - int(_last_brace_ms[id]) <= BRACE_MS


## Host: land the shoves whose wind-up is over, on whoever is in front of the shover now. One that
## lands on someone braced bounces: the shover is knocked back instead (and the bracer gets the
## credit if that puts them in the light). Anyone else in front still goes flying.
func _host_shoves() -> void:
	var now := Time.get_ticks_msec()
	while not _windups.is_empty() and now >= int(_windups[0][3]):
		var w: Array = _windups.pop_front()
		var pusher: int = w[0]
		if not is_alive(pusher) or escaped_ids.has(pusher):
			continue
		var from: Vector3 = w[1]
		var ours: Vector3 = players[pusher].net_position
		if _flat(from).distance_to(_flat(ours)) > 1.5:
			from = ours
		var ahead := Vector2(sin(float(w[2])), cos(float(w[2])))
		var hits := {}  # victim id -> the way they're shoved
		var braced_by: int = NOBODY
		var nearest := INF
		for id in alive_ids():
			if id == pusher or escaped_ids.has(id):
				continue
			var to := _flat(players[id].net_position) - _flat(from)
			if to.length() > PUSH_RANGE or (to.length() > 0.25 and to.normalized().dot(ahead) < PUSH_CONE):
				continue
			if _is_braced(id, now):
				if to.length() < nearest:
					nearest = to.length()
					braced_by = id
				continue
			var dir := to.normalized() if to.length() > 0.25 else ahead
			hits[id] = Vector3(dir.x, 0.0, dir.y)
			_pushed_by[id] = [pusher, now + PUSH_CREDIT_MS, "shot"]
		var back := Vector3.ZERO
		if braced_by != NOBODY:
			back = -Vector3(ahead.x, 0.0, ahead.y)
			_pushed_by[pusher] = [braced_by, now + PUSH_CREDIT_MS, "bounced"]
		_push_rpc.rpc(pusher, hits, braced_by, back)


# --- Every peer ----------------------------------------------------------------------------------

@rpc("authority", "call_local", "reliable")
func _phase_rpc(p: int) -> void:
	phase = p
	phase_changed.emit(p)
	if not is_instance_valid(_fed):
		return
	if _turn:
		_turn.kill()
	_turn = create_tween()
	var turn := _turn
	match p:
		SNEAK:
			set_info("SNEAK")
			_info_color(Color(0.75, 0.9, 0.75))
			if _lens.visible or _wash.light_energy > 0.0:
				sfx(SND_LIGHT_OFF, null, -2.0)
			_light(false)
			turn.tween_property(_fed, "rotation:y", PI, 0.6).set_trans(Tween.TRANS_SINE)
		WARN:
			set_info("HE'S TURNING...")
			_info_color(Color(1.0, 0.8, 0.3))
			sfx(SND_WARN, null, -4.0)
			turn.tween_property(_fed, "rotation:y", PI * 0.45, float(params.get("warn", 0.9)) * 0.9).set_trans(Tween.TRANS_SINE)
		FREEZE:
			set_info("FREEZE!")
			_info_color(Color(1.0, 0.3, 0.25))
			sfx(SND_LIGHT_ON, null, 0.0)
			_light(true)
			turn.tween_property(_fed, "rotation:y", 0.0, 0.15)


func _info_color(c: Color) -> void:
	_info_label.add_theme_color_override("font_color", c)


func _light(on: bool) -> void:
	_lens.visible = on
	create_tween().tween_property(_wash, "light_energy", 1.4 if on else 0.0, 0.08)
	if on and _hum == null:
		_hum = sfx_loop(SND_HUM, null, -14.0)
	elif not on and _hum != null:
		stop_sound(_hum)
		_hum = null


## Every peer: the camera follows the pack up the alley (online: your own player while you run).
func _follow_camera(delta: float) -> void:
	var zs: Array = []
	for id in players:
		if is_alive(id) and not escaped_ids.has(id) and (GameManager.local_game or controls(id)):
			zs.append(players[id].position.z)
	if zs.is_empty():
		for id in players:
			if is_alive(id) and not escaped_ids.has(id):
				zs.append(players[id].position.z)
	if not zs.is_empty():
		var sum := 0.0
		for z in zs:
			sum += z
		_cam_z = clampf(sum / zs.size(), FINISH_Z - 3.0, START_Z)
	var at := Vector3(0, 0, lerpf(camera.position.z - CAMERA_OFFSET.z, _cam_z, clampf(delta * 3.0, 0.0, 1.0)))
	camera.look_at_from_position(at + CAMERA_OFFSET, at + CAMERA_LOOK)


@rpc("authority", "call_local", "reliable")
func _pickup_rpc(index: int, id: int) -> void:
	var node: Node3D = bottles.get(index)
	var p: Node3D = players.get(id)
	if node == null or p == null:
		return
	bottles.erase(index)
	node.queue_free()
	carried[id] = int(carried.get(id, 0)) + 1
	sfx(SND_PICKUP, p, -4.0)
	if not _held.has(id):
		var held := Node3D.new()
		p.rig.hand("R").add_child(held)
		held.position = HELD_POSITION
		held.rotation = HELD_ROTATION
		held.scale = Vector3.ONE / CHARACTER_SCALE  # the hand is scaled with the character
		props.liquor_bottle(held, 0)
		_held[id] = held
	p.set_status("x%d" % carried[id])


## Every peer: a shove is coming (the tell to brace against).
@rpc("authority", "call_local", "reliable")
func _windup_rpc(pusher: int) -> void:
	var p: Node3D = players.get(pusher)
	if p and p.alive:
		p.rig.shove_windup()
	shove_started.emit(pusher)


@rpc("authority", "call_local", "reliable")
func _brace_rpc(id: int) -> void:
	var p: Node3D = players.get(id)
	if p and p.alive:
		p.rig.brace(BRACE_MS / 1000.0 + 0.15)
		sfx(SND_BRACE, p, -2.0)
	braced.emit(id)


## Every peer: a shove lands. hits: id -> the way they go flying. braced_by: the one it bounced off
## (NOBODY: none), and back: the way the shover goes then.
@rpc("authority", "call_local", "reliable")
func _push_rpc(pusher: int, hits: Dictionary, braced_by: int, back: Vector3) -> void:
	var p: Node3D = players.get(pusher)
	if p and p.alive:
		p.rig.shove()
		sfx(SND_PUSH, p, -2.0 if hits.is_empty() else 2.0, 1.15 if hits.is_empty() else 1.0)
	for id in hits:
		var victim: Node3D = players.get(id)
		if victim == null or not victim.alive:
			continue
		victim.rig.stagger()
		if victim.is_multiplayer_authority():
			victim.knock(hits[id] * PUSH_SPEED)
	if braced_by != NOBODY and p and p.alive:
		sfx(SND_BOUNCE, p, 0.0)
		p.rig.release("", 0.15)  # out of the shove
		p.rig.stagger(0.7)
		if p.is_multiplayer_authority():
			p.knock(back * PUSH_SPEED)
		_flash_status(braced_by, "BRACED!")
	shove_landed.emit(pusher, hits.keys(), braced_by)


## Every peer: show this over a player for a moment, then their bottle count again.
func _flash_status(id: int, text: String) -> void:
	var p: Node3D = players.get(id)
	if p == null:
		return
	p.set_status(text)
	get_tree().create_timer(0.9).timeout.connect(func() -> void:
		if is_instance_valid(p) and p.alive and not escaped_ids.has(id):
			var n := int(carried.get(id, 0))
			p.set_status("x%d" % n if n > 0 else ""))


## Every peer: the agent swings round on this player and opens up.
@rpc("authority", "call_local", "reliable")
func _shoot_rpc(id: int) -> void:
	var p: Node3D = players.get(id)
	if p == null or not is_instance_valid(_fed):
		return
	if _turn:
		_turn.kill()
	var to: Vector3 = p.global_position - _fed.global_position
	_fed.rotation.y = atan2(to.x, to.z)
	var chest: Vector3 = p.global_position + Vector3.UP * 0.6
	_gun.global_transform = _gun_aimed(chest)
	for i in 3:  # a short burst
		get_tree().create_timer(i * 0.09).timeout.connect(func() -> void:
			if is_instance_valid(_gun):
				fire_gun(_gun))
	get_tree().create_timer(0.7).timeout.connect(func() -> void:
		if is_instance_valid(_gun):
			_gun.transform = _gun_low())
	var dir: Vector3 = (chest - _gun.global_position).normalized()
	_blood_spray(chest, dir)
	blood_decal(chest + dir * 0.8, dir, Vector3(1.0, 2.0, 1.0))
	shot_by_fed.emit(id)


## Every peer, after someone died: their whiskey smashes where they fall.
func on_death_shown(id: int, _cause: String) -> void:
	var p: Node3D = players.get(id)
	if p == null:
		return
	var floor_at: Vector3 = p.global_position + Vector3.UP * 0.3
	get_tree().create_timer(0.6).timeout.connect(func() -> void:
		var pool := blood_decal(floor_at, Vector3.DOWN, Vector3(0.3, 1.2, 0.3), POOL.pick_random())
		create_tween().tween_property(pool, "size", Vector3(1.3, 1.2, 1.3), 2.5).set_ease(Tween.EASE_OUT))
	if int(carried.get(id, 0)) > 0:
		sfx(SND_SMASH, p, 0.0)
		var spill := blood_decal(floor_at, Vector3.DOWN, Vector3(1.4, 1.2, 1.4), POOL.pick_random())
		spill.modulate = WHISKEY
		if _held.has(id):
			_held[id].queue_free()
			_held.erase(id)
	carried[id] = 0
	p.set_status("")


## Every peer: this player made it to the truck and climbs on the back.
@rpc("authority", "call_local", "reliable")
func _escape_rpc(id: int, points: int) -> void:
	var p: Node3D = players.get(id)
	if p == null:
		return
	var index := escaped_ids.size()
	escaped_ids[id] = points
	p.active = false
	p.set_physics_process(false)
	p.rig.set_base("standing idle")
	var hop := create_tween()
	hop.tween_property(p, "position", _bed_spot(index), 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	hop.tween_callback(p.rig.cheer)
	p.pivot.rotation.y = 0.0  # facing back down the alley
	p.set_status("x%d SAFE" % int(carried.get(id, 0)))
	sfx(SND_ENGINE, p, -10.0)
	escaped.emit(id, points)


## Every peer: dawn caught these players in the alley.
@rpc("authority", "call_local", "reliable")
func _caught_rpc(ids: Array) -> void:
	phase = FREEZE  # the light stays on (no warning flicker)
	set_info("DAWN - CAUGHT")
	_info_color(Color(1.0, 0.85, 0.6))
	if is_instance_valid(_wash):
		_light(true)
	for id in ids:
		var p: Node3D = players.get(id)
		if p:
			p.active = false
			p.rig.hands_up()
			p.set_status("CAUGHT")
