extends "res://malort/minigames/shared/bar_minigame.gd"
## STEADY POUR: hold to pour, let go to stop. One pour per round. Each round names a fill (say 72%)
## and there's no line on the glass: closest to it without going over wins. Over it at all (drip
## included) and the house deals with you; over the brim it spills too. The tap speeds up the longer
## you hold, and keeps dripping for a moment after you let go (the drip is the same for everyone in a
## round, but unannounced). A head of foam rides on the beer while it pours and settles after; only
## the beer counts. The house: a flap in the tap column opens, a little revolver swings out on an arm,
## turns on the bartender and shoots them (every peer, from the result, like the rest of the show).

const SPACING := 0.8
const COUNTER_Y := 1.0
const GLASS_H := Props.PINT_H
const TAP_Y := COUNTER_Y + GLASS_H + 0.3  # top of the tap column
const PERFECT := 0.015  # within 1.5% of the glass under the line
const SPILL_AT := 1.0
const AUTO_STOP := 1.15  # holding past this ends the pour anyway
const DRIP_SECONDS := 0.8
const FOAM_BUILD := 0.15  # the head is fully up once the glass is this full
const FOAM_REST := 0.012  # metres of head left once it settles
const FOAM_SETTLE_S := 1.6
const GUN_Y := COUNTER_Y + 0.3  # where the house gun comes out of the tap column
const GUN_ARM := 0.18
const GUN_LENGTH := 0.3

const SND_POUR := AUDIO + "pour_loop.ogg"
const SND_DRIP := AUDIO + "drip.ogg"
const SND_SPLASH := [AUDIO + "splash_1.ogg", AUDIO + "splash_2.ogg", AUDIO + "splash_3.ogg"]
const SND_TAP_ON := "res://minigames/burn_recycle/audio/pull lever1.ogg"
const SND_TAP_OFF := "res://minigames/burn_recycle/audio/pull lever2.ogg"

var _held: Dictionary = {}  # controlling peer: id -> seconds held (absent = not started)
var _level: Dictionary = {}  # id -> beer on screen (0 = empty, 1.0 = brim), not counting foam
var _foam: Dictionary = {}  # id -> metres of head on the beer
var _liquid: Dictionary = {}  # id -> Node3D at the glass's base: Beer, Foam, Bubbles
var _shown: Dictionary = {}  # id -> [surface, foam] the meshes were last built for
var _stream: Dictionary = {}  # id -> MeshInstance3D, visible while pouring
var _puddle: Dictionary = {}
var _handle: Dictionary = {}
var _grip: Dictionary = {}  # id -> the top of the tap handle, where the bartender's hand goes
var _pouring: Dictionary = {}  # id -> the tap is open (on screen)
var _spilled: Dictionary = {}  # id -> the splash has played
var _pour_sound: Dictionary = {}  # id -> the looping pour while the tap is open
var _liquid_mat: StandardMaterial3D
var _house_gun: Dictionary = {}  # id -> {flap, swing, gun}: folded away until a spill


func _ready() -> void:
	play_seconds = 12.0
	results_seconds = 4.5  # going over at the last moment still gets the house gun
	super._ready()


func build_scene() -> void:
	var width := maxf(player_ids.size(), 2) * SPACING + 0.8
	var d: Node = dressing
	# The room: a tiled floor; brick, then stained plaster, with pipes along the wall.
	d.slab(self, Vector3(16, 0.1, 10), Vector3(0, -0.05, 0), "tiles")
	d.slab(self, Vector3(16, 2.0, 0.2), Vector3(0, 1.0, -1.8), "brick")
	d.slab(self, Vector3(16, 3.0, 0.2), Vector3(0, 3.5, -1.8), "plaster")
	d.slab(self, Vector3(16, 0.08, 0.06), Vector3(0, 2.0, -1.68), "dark_steel")  # trim
	d.pipe(self, Vector3(-8, 2.55, -1.6), Vector3(8, 2.55, -1.6), 0.06)
	d.pipe(self, Vector3(-8, 2.72, -1.62), Vector3(8, 2.72, -1.62), 0.035)
	# The back bar, a neon sign either side of it (the top of the screen is the HUD's).
	d.back_bar(self, width + 0.4, Vector3(0, 0, -1.48), 2.1, 7)
	d.neon(self, "Malört", Vector3(-width / 2.0 - 0.85, 1.85, -1.64), Color(1.0, 0.2, 0.32), 0.2)
	d.neon(self, "OPEN", Vector3(width / 2.0 + 0.85, 1.65, -1.66), Color(0.25, 0.85, 1.0), 0.16)
	# Clutter beyond the ends of the bar.
	var side := width / 2.0 + 0.55
	d.game_prop("radiator", self, Vector3(-side - 0.35, 0, -1.55), 0.75, 90.0)
	d.game_prop("no_smoking", self, Vector3(-side - 0.35, 1.05, -1.69), 0.45)
	d.game_prop("fire_alarm", self, Vector3(side + 0.3, 1.0, -1.68), 0.14)
	d.keg(self, Vector3(side + 0.25, 0, -1.25))
	d.keg(self, Vector3(side + 0.75, 0, -1.3))
	d.keg(self, Vector3(side + 0.4, 0.63, -1.28))
	d.game_prop("crate", self, Vector3(-side - 0.5, 0, -0.9), 0.45, 15.0)
	# The counter, served from behind, and a lamp over each station.
	d.counter(self, Vector3(width, COUNTER_Y, 0.7), Vector3.ZERO)
	for i in player_ids.size():
		d.pendant_lamp(self, Vector3((i - (player_ids.size() - 1) / 2.0) * SPACING + 0.12, 3.0, 0.35), 0.62, 0.8, 2.2)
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
	_liquid_mat = props.beer_material()
	set_info("ONE POUR EACH")


func build_station(index: int, id: int, presence) -> void:
	var root := Node3D.new()
	root.name = "Station%d" % id
	root.position = Vector3((index - (player_ids.size() - 1) / 2.0) * SPACING, 0, 0)
	stations.add_child(root)
	bartender(root, id, presence, Vector3(0, 0, -0.5))  # close enough to reach the tap
	# The tap: a column beside the glass (clear of the bartender's face), its spout over the glass.
	var chrome: Material = dressing.surface("steel", Color(1.2, 1.2, 1.25))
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
	_build_house_gun(root, id, chrome)
	# The glass and what's in it (meshes rebuilt as it fills, in _show_level).
	var glass_base := Vector3(0, COUNTER_Y, 0.02)
	props.pint_glass(root).position = glass_base
	var pivot := Node3D.new()
	pivot.position = glass_base
	root.add_child(pivot)
	_mesh(pivot, null, Vector3.ZERO, _liquid_mat).name = "Beer"
	_mesh(pivot, null, Vector3.ZERO, props.foam_material()).name = "Foam"
	var bubbles: CPUParticles3D = props.bubbles(pivot)
	bubbles.name = "Bubbles"
	bubbles.position.y = Props.GLASS_BASE + 0.012
	bubbles.emitting = false
	_liquid[id] = pivot
	_foam[id] = 0.0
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


## The house gun, folded away in the tap column: a flap on the column's front (hinged at its top),
## and behind it an arm that swings out toward the glass side with a little revolver on the end.
func _build_house_gun(root: Node3D, id: int, steel: Material) -> void:
	var flap := Node3D.new()
	flap.position = Vector3(-0.2, GUN_Y + 0.045, 0.057)
	root.add_child(flap)
	box(flap, Vector3(0.05, 0.08, 0.006), Vector3(0, -0.04, 0.003), dressing.surface("dark_steel"))
	var arm := Node3D.new()
	arm.position = Vector3(-0.2, GUN_Y, 0.04)
	arm.rotation.y = 0.45  # it comes out angled toward the glass, so the shot clears the column
	root.add_child(arm)
	var swing := Node3D.new()  # rotation.x 0: folded down inside the column; -PI/2: out in front
	swing.visible = false
	swing.scale = Vector3.ONE * 0.01
	arm.add_child(swing)
	box(swing, Vector3(0.018, GUN_ARM, 0.018), Vector3(0, -GUN_ARM / 2.0, 0), steel)
	var mount := Node3D.new()
	mount.position = Vector3(0, -GUN_ARM, 0)
	mount.rotation.x = -PI / 2.0  # the barrel (-Z) along the arm, pointing out
	swing.add_child(mount)
	var gun := game_gun("revolver", mount, GUN_LENGTH)
	_house_gun[id] = {"flap": flap, "swing": swing, "gun": gun}


## Every peer: the spill is in, so the house gun comes out and shoots this player's bartender.
func _execute(id: int) -> void:
	var hg: Dictionary = _house_gun.get(id, {})
	var rig: Node = rigs.get(id)
	if hg.is_empty() or not is_instance_valid(rig) or is_shot(id):
		return
	var swing: Node3D = hg.swing
	var gun: Node3D = hg.gun
	sfx(SND_SERVO, swing, -2.0)
	rig.hands_up()
	var open := create_tween()
	open.tween_property(hg.flap, "rotation:x", -1.9, 0.15).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	open.tween_callback(func() -> void: swing.visible = true)
	open.tween_property(swing, "scale", Vector3.ONE, 0.12)
	open.parallel().tween_property(swing, "rotation:x", -PI / 2.0, 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	open.tween_callback(func() -> void:  # swivel onto the player's head
		sfx(SND_SERVO, swing, -6.0, 1.3)
		var from := gun.global_basis.get_rotation_quaternion()
		var to := Basis.looking_at(rig.bone_position("head") - gun.global_position, Vector3.UP).get_rotation_quaternion()
		create_tween().tween_method(func(t: float) -> void:
			if is_instance_valid(gun):
				gun.global_basis = Basis(from.slerp(to, t)), 0.0, 1.0, 0.35).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT))
	open.tween_interval(0.6)
	open.tween_callback(func() -> void:
		fire_gun(gun)
		shoot_dead(id, gun.get_node("Muzzle").global_position)
		# Blood on the bar top where they stood, clear of the spill puddle, where the camera sees it.
		var bar_top: Vector3 = (_liquid[id] as Node3D).global_position + Vector3(0.3, 0.05, -0.12)
		blood_decal(bar_top, Vector3.DOWN, Vector3(0.5, 0.3, 0.5), POOL.pick_random()))


## target: the fill to aim for, a whole percent; flow: starting speed (glass per second); ramp: how
## fast it speeds up while held; drip: how much more lands after letting go; foam: the head while
## pouring, as a share of the glass. Faster each round.
func make_round_params(round_number: int, _total_rounds: int) -> Dictionary:
	return {
		"target": randi_range(50, 90) / 100.0,
		"flow": randf_range(0.15, 0.2) * (1.0 + 0.2 * (round_number - 1)),
		"ramp": randf_range(0.5, 1.0),
		"drip": randf_range(0.03, 0.08),
		"foam": randf_range(0.06, 0.12),
	}


func on_round_params() -> void:
	set_info("UP TO %d%%  -  NOT A DROP OVER  -  FOAM DOESN'T COUNT" % roundi(float(params.target) * 100.0))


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
	return judge_pour(final, float(params.target))


## A final fill (drip included) against the round's line: under it, closer is better; over it at
## all is a bust (over the brim, a spill).
static func judge_pour(final: float, target: float) -> Dictionary:
	var error: float = absf(final - target)
	var spilled := final > SPILL_AT
	var bust := final > target
	var text := "%.1f%%" % (final * 100.0)
	if spilled:
		text = "SPILLED!"
	elif bust:
		text = "OVER! %.1f%%" % (final * 100.0)
	elif error < PERFECT:
		text = "PERFECT!"
	return {"level": final, "error": error, "bust": bust, "spilled": spilled, "text": text}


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
	if result.bust:
		get_tree().create_timer(DRIP_SECONDS).timeout.connect(_execute.bind(id))
		return
	var reaction := OK_REACTION
	if result.error < PERFECT:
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
		return [[1, "spilled" if result.get("spilled", false) else "over the line", false]]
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
		# The head settles into a thin collar.
		create_tween().tween_method(_set_foam.bind(id), float(_foam[id]), minf(_foam[id], FOAM_REST), FOAM_SETTLE_S) \
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
		rig.release("R", 0.3)
		sfx(SND_TAP_OFF, _handle[id], -10.0)
		stop_sound(_pour_sound.get(id), 0.12)
		_pour_sound.erase(id)


func _show_level(id: int) -> void:
	if not _liquid.has(id):
		return
	var level: float = _level[id]
	if _pouring.get(id, false):  # the head builds as it pours (and settles when it stops: _set_pouring)
		_foam[id] = float(params.get("foam", 0.08)) * GLASS_H * smoothstep(0.0, FOAM_BUILD, level)
	_build_contents(id)
	var spill := maxf(level - SPILL_AT, 0.0)
	if spill > 0.0 and not _spilled.has(id):
		_spilled[id] = true
		sfx(SND_SPLASH, _liquid[id], -2.0)
	if _pour_sound.has(id):  # a filling glass rings higher
		_pour_sound[id].pitch_scale = 0.85 + 0.35 * clampf(level, 0.0, 1.0)
	_puddle[id].scale = Vector3.ONE * minf(0.1 + spill * 1.2, 0.3) if spill > 0.0 else Vector3(0.001, 1, 0.001)
	_puddle[id].scale.y = 1.0
	# The stream runs from the spout down to the top of the head.
	var top := TAP_Y - 0.12
	var bottom := COUNTER_Y + _surface(level) + float(_foam[id])
	_stream[id].scale.y = maxf(top - bottom, 0.01)
	_stream[id].position = Vector3(0, (top + bottom) / 2.0, 0.02)


## Height of the beer's surface above the bottom of the glass, for a fill level (0 = empty, 1 = brim).
static func _surface(level: float) -> float:
	return Props.GLASS_BASE + clampf(level, 0.0, SPILL_AT) * (GLASS_H - Props.GLASS_BASE)


func _set_foam(foam: float, id: int) -> void:
	if _pouring.get(id, false):
		return  # poured again (can't happen in one round, but don't fight the pour)
	_foam[id] = foam
	_build_contents(id)


## Rebuild the beer, its head and the bubbles for the current level and foam.
func _build_contents(id: int) -> void:
	var pivot: Node3D = _liquid.get(id)
	if pivot == null:
		return
	var surface := _surface(_level[id])
	var foam: float = _foam[id]
	var shown: Array = _shown.get(id, [-1.0, -1.0])
	if absf(shown[0] - surface) < 0.0005 and absf(shown[1] - foam) < 0.0005:
		return
	_shown[id] = [surface, foam]
	var beer: MeshInstance3D = pivot.get_node("Beer")
	var head: MeshInstance3D = pivot.get_node("Foam")
	var depth := surface - Props.GLASS_BASE
	beer.visible = depth > 0.002
	head.visible = beer.visible and foam > 0.002
	if beer.visible:
		beer.mesh = Props.pint_fill(Props.GLASS_BASE, surface)
	if head.visible:
		head.mesh = Props.pint_fill(surface, surface + foam * 0.7, foam * 0.3)
	Props.set_bubbles(pivot.get_node("Bubbles") as CPUParticles3D, depth - 0.03)
