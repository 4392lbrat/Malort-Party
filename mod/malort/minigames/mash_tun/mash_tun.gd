extends "res://malort/minigames/shared/arena_minigame.gd"
## MASH TUN: down in a fermenting vat at the distillery. The crew stands on floats (casks, tubs,
## crates and rafts: KINDS) on the mash, while the foreman up on the rim works the fill valves.
## Last one standing.
##   - Run, hop (action_2) and shove (action_1): a short wind-up (SHOVE_WINDUP_MS), then whoever is
##     just in front of you goes flying. No brace.
##   - The floats drift round the vat in two rings that turn opposite ways (each float keeps facing
##     the middle) and breathe in and out a little. A float dips under each player on it and tips
##     toward them (looks only: a slide toward the low side tipped lone players at the rim off);
##     CROWD or more on one sinks it under them for a moment (SINK_S).
##   - Surges (SURGE_AT): a klaxon, the valves open, the mash rises a step (LEVELS, the first RISES
##     surges) and the floats drift faster. Each surge waterlogs a float or two, which go down for
##     good, until FINAL_FLOATS are left. The ledges on the vat wall go under one by one; the
##     agitator hub in the middle can only be reached from the mash once the mash is high enough.
##   - LIVES each (pips over your head). Going into the mash costs one. You flounder slowly, chest
##     deep: hop next to a float, ledge or the hub (one no more than CLIMB_HIGH above the mash) to
##     climb out. Still in after DROWN_S (climbing stops the clock) costs another, and the foreman
##     fishes you out onto the nearest float. Out of lives, you drown: the kill is whoever shoved
##     you in (+1). A shove also knocks a climber back in.
##   - No time limit: the round ends with one left (MAX_PLAY_S is only a safety net; then everyone
##     left survives, +1).
##   - Points (arena): +1 a kill, +1 the last one standing.
##   - Drinks: out of lives (2, drink); knocked someone out (1, give); last one standing (1, give).
##
## Online: every peer moves the floats itself (their rings are fixed; the host's params say which
## floats waterlog at each surge) from the time since play started, so they cost no traffic. Each
## player's own peer moves them and judges their footing (arena_player.gd: GROUND, AIR, SWIM, CLIMB,
## synced). The host
## decides shoves (_push_request_rpc -> _windup_rpc, then _push_rpc), crowd sinkings (_sink_rpc),
## lives (_lives_rpc), fishing out (_fished_rpc: the player's own peer moves them) and drownings
## (from the synced states).

## Every peer: a shove landed. hits: who was knocked.
signal shove_landed(pusher: int, hits: Array)
## Every peer: a surge began (0 = the first).
signal surged(index: int)
## Host: this player went into the mash (by: who shoved them, NOBODY: nobody).
signal went_in(id: int, by: int)
## Host: this player climbed back out.
signal climbed_out(id: int)
## Host: this player ran out of time in the mash and the foreman fished them out.
signal fished_out(id: int)

const VAT_R := 5.8  # inside the staves
const WALL_TOP := 3.4
const VAT_FLOOR := -4.0
const CASK_H := 1.2  # a float's body, mostly under the mash
const CASK_FLOAT := 0.35  # a float's top above the mash
## What floats: round or not, and the top's half size (along the ring, out from the middle). The
## outer ring stays clear of the ledges (VAT_R - LEDGE_SIZE.z) and the inner ring of the hub.
const KINDS := {
	"cask": {"round": true, "half": Vector2(0.68, 0.68)},
	"tub": {"round": true, "half": Vector2(0.8, 0.8)},  # a cut-down barrel with a lid
	"crate": {"round": false, "half": Vector2(0.65, 0.65)},
	"raft": {"round": false, "half": Vector2(1.0, 0.55)},  # a deck lashed on two barrels
}
const INNER_KINDS := ["tub", "crate", "cask", "crate", "cask"]
const OUTER_KINDS := ["raft", "cask", "crate", "tub", "cask", "raft", "crate", "cask"]
const RINGS := [[1.95, 0.1, 0.13], [3.9, 0.1, -0.09]]  # radius, breathing in and out, turn (rad/s)
const BREATHE := 0.45  # rad/s
const FINAL_FLOATS := 2  # left after the last surge
const STIR := 0.35  # each surge turns the rings this much faster again
const DIP := 0.06  # a cask sinks this much under each player on it
const TIP_DEG := 9.0  # a cask tips this far toward its players (all on the rim)
const CROWD := 3
const CROWD_MS := 300  # this long crowded before it goes under
const SINK_S := 2.4
const SINK_DEPTH := 1.0
const HUB_R := 0.7
const HUB_TOP := 2.9
const LEDGES := [[150.0, 0.5], [210.0, 1.6]]  # angle round the vat (0 = toward the camera), top
const LEDGE_SIZE := Vector3(2.6, 0.0, 0.9)  # along the wall, -, out from it
const LEVELS := [0.0, 0.55, 1.1, 1.65, 2.2, 2.6]  # the mash after each rise
const SURGE_AT := [8.0, 22.0, 36.0, 50.0, 64.0, 78.0, 92.0]  # seconds into play
const RISES := 5  # the first surges raise the mash; the later ones only sink a float each
const WARN_S := 1.8  # the klaxon, before the valves open
const RISE_S := 3.0
const LOG_WARN_S := 2.5  # a waterlogged cask bubbles this long, then goes down
const LOG_SINK_S := 2.0
const CLIMB_HIGH := 0.9
const CLIMB_REACH := 0.75
const DROWN_S := 3.0  # in the mash this long: another life gone
const LIVES := 3
const MAX_PLAY_S := 300.0
const FISH_GRACE_MS := 2000  # after fishing someone out, until their own peer has moved them

const PUSH_RANGE := 1.4
const PUSH_CONE := 0.35
const PUSH_SPEED := 6.5
const PUSH_COOLDOWN_MS := 700
const PUSH_CREDIT_MS := 1500  # a shove gets the credit if you're in the mash within this
const SHOVE_WINDUP_MS := 300

const MASH := Color(0.62, 0.48, 0.22)
const FOREMAN_LOOK := {"customization": ["hard_hat", "reading_glasses", "yellow"]}  # read like a presence
const SND_KLAXON := "res://minigames/junk_platform/audio/junk platform indicator alarm.ogg"
const SND_SPLASH := [AUDIO + "splash_1.ogg", AUDIO + "splash_2.ogg", AUDIO + "splash_3.ogg"]
const SND_POUR := AUDIO + "pour_loop.ogg"
const SND_PUSH := "res://audio/unique/disco dodge/dd shove.ogg"
const SND_CLIMB := "res://audio/unique/disco dodge/footstep_dirt_02.ogg"
const SND_LAND := "res://audio/unique/disco dodge/dd fall impact2.ogg"
const SND_HUM := "res://audio/unique/chisel gauntlet/machine ambience.ogg"

var casks: Array = []  # every peer: AnimatableBody3D per float, any kind (its origin is the top's centre)
var kinds: Array = []  # every peer: each float's kind (KINDS)
var level := 0.0  # every peer: the mash's top now
var surges_done := 0  # every peer

var _t0_ms := -1  # every peer: when play started here
var _phases: Array = []  # every peer: per float [ring, angle, breathing phase, bob phase]
var _inner := 0  # every peer: how many floats in the inner ring (the first ones)
var _sunk_at: Dictionary = {}  # every peer: cask -> when (play seconds) the crowd sank it
var _gone: Dictionary = {}  # every peer: cask -> sunk for good
var _mash: MeshInstance3D
var _mash_mat: StandardMaterial3D
var _ledges: Array = []  # StaticBody3D per ledge (origin: its top's centre)
var _hub: StaticBody3D
var _foreman: Node3D
var _foreman_rig: Node
var _wheel: Node3D
var _spout: MeshInstance3D
var _spout_sound: Node
var _in_since: Dictionary = {}  # every peer: id -> when (ms) they went in, for the countdown

var _pushed_by: Dictionary = {}  # host: id -> [pusher, until ms]
var _dunked_by: Dictionary = {}  # host: id -> who put them in the mash (while they're in)
var _under_ms: Dictionary = {}  # host: id -> ms spent floundering this time (climbing stops the clock)
var _fishing: Dictionary = {}  # host: id -> when (ms) they were fished out (FISH_GRACE_MS)
var lives: Dictionary = {}  # every peer: id -> lives left (the host's word)
var _pips: Dictionary = {}  # every peer: id -> the pips over their head
var _crowded_since: Dictionary = {}  # host: cask -> ms
var _windups: Array = []  # host: [pusher, from, facing, lands at ms]
var _last_push_ms: Dictionary = {}  # host
var _my_push_ms: Dictionary = {}  # controlling peer
var _rooted_until: Dictionary = {}  # controlling peer: no running while winding up
var _last_host_ms := 0


func _ready() -> void:
	play_seconds = MAX_PLAY_S  # a safety net: the round ends with one left
	results_seconds = 5.0
	ambience_sound = SND_HUM
	ambience_db = -24.0
	super._ready()


# --- The vat ---------------------------------------------------------------------------------------

func has_height() -> bool:
	return true


func liquid_level() -> float:
	return level


func build_arena() -> void:
	var d: Node = dressing
	var floor_body := blocker(world, Vector3(VAT_R * 2.5, 0.4, VAT_R * 2.5), Vector3(0, VAT_FLOOR - 0.2, 0))
	floor_body.name = "VatFloor"
	_build_wall()
	# The room around the vat (seen past the rim): a floor flush with the rim, with a hole for it.
	var hole := VAT_R + 0.35
	for side in [-1.0, 1.0]:
		d.slab(world, Vector3(30, 0.2, 15.0 - hole), Vector3(0, WALL_TOP - 0.1, side * (hole + (15.0 - hole) / 2.0)),
			"concrete", Color(0.45, 0.43, 0.42))
		d.slab(world, Vector3(15.0 - hole, 0.2, hole * 2.0), Vector3(side * (hole + (15.0 - hole) / 2.0), WALL_TOP - 0.1, 0),
			"concrete", Color(0.45, 0.43, 0.42))
	d.slab(world, Vector3(30, 9, 0.4), Vector3(0, WALL_TOP + 2.0, -VAT_R - 3.2), "corrugated")
	d.pipe(world, Vector3(-9, WALL_TOP + 3.0, -VAT_R - 2.9), Vector3(9, WALL_TOP + 3.0, -VAT_R - 2.9), 0.09)
	_build_mash()
	_build_hub()
	for l in LEDGES:
		_ledges.append(_build_ledge(deg_to_rad(float(l[0])), float(l[1])))
	_build_foreman()
	var count := clampi(player_ids.size() + 8, 10, 13)
	_inner = 4 if count < 12 else 5
	for i in count:
		var kind: String = INNER_KINDS[i] if i < _inner else OUTER_KINDS[i - _inner]
		kinds.append(kind)
		casks.append(_build_float(i, kind))
	_lay_out_casks()
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-62, 25, 0)
	sun.light_energy = 0.75
	sun.light_color = Color(1.0, 0.9, 0.78)
	sun.shadow_enabled = true
	world.add_child(sun)
	d.pendant_lamp(world, Vector3(0, WALL_TOP + 4.2, 0), 0.8, 3.0, 9.0)
	var fill := OmniLight3D.new()  # the staves shade the sun: light the inside of the vat
	fill.position = Vector3(0, WALL_TOP + 1.0, 1.0)
	fill.omni_range = 11.0
	fill.light_energy = 2.6
	fill.light_color = Color(1.0, 0.86, 0.66)
	world.add_child(fill)
	add_camera(Vector3(0, 14.5, 6.4), Vector3(0, 0.2, 0.2), 50.0)  # steep: the near rim hides nobody
	set_info("STAY OUT OF THE MASH")


## The staves: a ring of planks with steel hoops, solid from the vat floor to the rim.
func _build_wall() -> void:
	var d: Node = dressing
	var n := 32
	var h := WALL_TOP - VAT_FLOOR
	for i in n:
		var a := TAU * i / n
		var at := Vector3(sin(a), 0, cos(a))
		var w := TAU * (VAT_R + 0.2) / n + 0.04
		var body := blocker(world, Vector3(w, h, 0.4), at * (VAT_R + 0.2) + Vector3.UP * (VAT_FLOOR + h / 2.0))
		body.rotation.y = a
		var stave: MeshInstance3D = d.slab(world, Vector3(w, h, 0.18), at * (VAT_R + 0.09) + Vector3.UP * (VAT_FLOOR + h / 2.0),
			"dark_planks", Color(0.85, 0.7, 0.55) if i % 2 == 0 else Color(0.75, 0.62, 0.5))
		stave.rotation.y = a
	for y in [WALL_TOP - 0.25, 1.2, -1.0]:  # hoops
		var hoop := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = VAT_R - 0.02
		torus.outer_radius = VAT_R + 0.08
		torus.rings = 48
		hoop.mesh = torus
		hoop.material_override = d.surface("dark_steel")
		hoop.position = Vector3(0, y, 0)
		hoop.scale = Vector3(1, 1.6, 1)
		world.add_child(hoop)


func _build_mash() -> void:
	_mash_mat = StandardMaterial3D.new()
	_mash_mat.albedo_color = MASH
	_mash_mat.roughness = 0.35
	_mash_mat.metallic_specular = 0.6
	var noise := FastNoiseLite.new()
	noise.frequency = 0.03
	var normal := NoiseTexture2D.new()
	normal.noise = noise
	normal.seamless = true
	normal.as_normal_map = true
	normal.bump_strength = 6.0
	_mash_mat.normal_enabled = true
	_mash_mat.normal_texture = normal
	_mash_mat.normal_scale = 0.6
	_mash_mat.uv1_scale = Vector3(3, 3, 3)
	var albedo := NoiseTexture2D.new()  # clumps of grain
	var grain := FastNoiseLite.new()
	grain.frequency = 0.08
	albedo.noise = grain
	albedo.seamless = true
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.75, 0.68, 0.6))
	ramp.set_color(1, Color(1.05, 1.0, 0.92))
	albedo.color_ramp = ramp
	_mash_mat.albedo_texture = albedo
	var disc := CylinderMesh.new()
	disc.top_radius = VAT_R + 0.05
	disc.bottom_radius = VAT_R + 0.05
	disc.height = 0.04
	disc.radial_segments = 48
	_mash = MeshInstance3D.new()
	_mash.name = "Mash"
	_mash.mesh = disc
	_mash.material_override = _mash_mat
	world.add_child(_mash)


## The agitator: a steel shaft up the middle with a round platform on top.
func _build_hub() -> void:
	_hub = StaticBody3D.new()
	_hub.name = "Hub"
	_hub.collision_layer = LAYER_WORLD
	_hub.collision_mask = 0
	_hub.position = Vector3(0, HUB_TOP, 0)
	world.add_child(_hub)
	var h := HUB_TOP - VAT_FLOOR
	var shape := CylinderShape3D.new()
	shape.radius = HUB_R
	shape.height = 0.15
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position.y = -0.075
	_hub.add_child(col)
	var post := CylinderShape3D.new()
	post.radius = 0.22
	post.height = h
	var pcol := CollisionShape3D.new()
	pcol.shape = post
	pcol.position.y = -h / 2.0
	_hub.add_child(pcol)
	cylinder(_hub, HUB_R, 0.15, Vector3(0, -0.075, 0), dressing.surface("grate"))
	cylinder(_hub, HUB_R + 0.03, 0.05, Vector3(0, -0.16, 0), dressing.surface("dark_steel"))
	cylinder(_hub, 0.22, h, Vector3(0, -h / 2.0, 0), dressing.surface("steel"))
	for i in 3:  # the paddle arms, under the platform
		var arm := box(_hub, Vector3(1.7, 0.08, 0.14), Vector3(0, -0.45, 0), dressing.surface("dark_steel"))
		arm.rotation.y = i * PI / 3.0


## A steel ledge bolted to the wall at `angle`, its top at `top`; its legs go down to the floor.
func _build_ledge(angle: float, top: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Ledge%d" % _ledges.size()
	body.collision_layer = LAYER_WORLD
	body.collision_mask = 0
	var r := VAT_R - LEDGE_SIZE.z / 2.0
	body.position = Vector3(sin(angle) * r, top, cos(angle) * r)
	body.rotation.y = angle
	world.add_child(body)
	var shape := BoxShape3D.new()
	shape.size = Vector3(LEDGE_SIZE.x, 0.12, LEDGE_SIZE.z)
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position.y = -0.06
	body.add_child(col)
	box(body, Vector3(LEDGE_SIZE.x, 0.1, LEDGE_SIZE.z), Vector3(0, -0.05, 0), dressing.surface("grate"))
	box(body, Vector3(LEDGE_SIZE.x, 0.06, 0.06), Vector3(0, -0.1, -LEDGE_SIZE.z / 2.0), dressing.surface("dark_steel"))
	for x in [-1.1, 1.1]:  # legs
		var leg := top - VAT_FLOOR
		box(body, Vector3(0.08, leg, 0.08), Vector3(x, -leg / 2.0, -0.3), dressing.surface("dark_steel"))
	return body


## A float (an AnimatableBody3D: players ride it). Its origin is the top's centre, local x along its
## ring and z out from the middle; the look is a child ("Look"), so it can tip without moving the
## collision. The body goes CASK_H down, under the mash, whatever the look.
func _build_float(index: int, kind: String) -> AnimatableBody3D:
	var body := AnimatableBody3D.new()
	body.name = "Float%d" % index
	body.collision_layer = LAYER_WORLD
	body.collision_mask = 0
	body.sync_to_physics = false  # moved in _physics_process; true would hold back `position` a frame
	world.add_child(body)
	var half: Vector2 = KINDS[kind].half
	var col := CollisionShape3D.new()
	if KINDS[kind].round:
		var round_shape := CylinderShape3D.new()
		round_shape.radius = half.x
		round_shape.height = CASK_H
		col.shape = round_shape
	else:
		var box_shape := BoxShape3D.new()
		box_shape.size = Vector3(half.x * 2.0, CASK_H, half.y * 2.0)
		col.shape = box_shape
	col.position.y = -CASK_H / 2.0
	body.add_child(col)
	var look := Node3D.new()
	look.name = "Look"
	body.add_child(look)
	match kind:
		"cask": _look_cask(look, half.x)
		"tub": _look_tub(look, half.x)
		"crate": _look_crate(look, half)
		"raft": _look_raft(look, half)
	return body


## A big upright cask, XXX on the lid.
func _look_cask(look: Node3D, r: float) -> void:
	var staves: Mesh = props.lathe(PackedVector2Array([
		Vector2(0, -CASK_H), Vector2(r * 0.92, -CASK_H), Vector2(r * 1.08, -CASK_H / 2.0),
		Vector2(r, -0.02), Vector2(r * 0.94, 0.0), Vector2(0, 0.0),
	]), 18, true, 4.0)
	_mesh(look, staves, Vector3.ZERO, dressing.surface("planks", Color(0.9, 0.75, 0.6)))
	cylinder(look, r * 0.9, 0.02, Vector3(0, 0.005, 0), dressing.surface("dark_planks"))
	for y in [-0.12, -0.5]:  # hoops
		cylinder(look, r * (1.0 if y > -0.2 else 1.07) + 0.012, 0.07, Vector3(0, y, 0), dressing.surface("rust"))
	_stencil(look, "XXX", 0.006)


## A wide cut-down barrel, straight-sided, with a plank lid and an iron band at the top.
func _look_tub(look: Node3D, r: float) -> void:
	var staves: Mesh = props.lathe(PackedVector2Array([
		Vector2(0, -CASK_H), Vector2(r * 1.04, -CASK_H), Vector2(r, -0.03), Vector2(r * 0.97, 0.0), Vector2(0, 0.0),
	]), 20, true, 5.0)
	_mesh(look, staves, Vector3.ZERO, dressing.surface("planks", Color(0.72, 0.55, 0.4)))
	cylinder(look, r * 0.95, 0.03, Vector3(0, 0.01, 0), dressing.surface("dark_planks", Color(0.9, 0.8, 0.7)))
	cylinder(look, r + 0.02, 0.1, Vector3(0, -0.07, 0), dressing.surface("dark_steel"))
	for x in [-0.25, 0.25]:  # battens across the lid
		box(look, Vector3(0.08, 0.03, r * 1.7), Vector3(x * r, 0.035, 0), dressing.surface("dark_planks"))


## A grain crate: planks, a dark frame on the edges, MALT on the lid.
func _look_crate(look: Node3D, half: Vector2) -> void:
	box(look, Vector3(half.x * 2.0, CASK_H, half.y * 2.0), Vector3(0, -CASK_H / 2.0, 0),
		dressing.surface("planks", Color(0.95, 0.85, 0.62)))
	var frame: Material = dressing.surface("dark_planks")
	for s in [-1.0, 1.0]:  # the lid's edges, a little proud
		box(look, Vector3(half.x * 2.0 + 0.04, 0.05, 0.1), Vector3(0, 0.0, s * (half.y - 0.03)), frame)
		box(look, Vector3(0.1, 0.05, half.y * 2.0 + 0.04), Vector3(s * (half.x - 0.03), 0.0, 0), frame)
		for t in [-1.0, 1.0]:  # corner posts
			box(look, Vector3(0.1, CASK_H, 0.1), Vector3(s * (half.x - 0.03), -CASK_H / 2.0, t * (half.y - 0.03)), frame)
	_stencil(look, "MALT", 0.005)


## A raft: a plank deck on cross beams, lashed onto two barrels lying in the mash.
func _look_raft(look: Node3D, half: Vector2) -> void:
	var planks := 5
	var w := half.y * 2.0 / planks
	for i in planks:  # the deck, planks along the ring with gaps between
		var tint := Color(0.85, 0.7, 0.52) if i % 2 == 0 else Color(0.78, 0.63, 0.47)
		box(look, Vector3(half.x * 2.0, 0.06, w - 0.04), Vector3(0, -0.03, -half.y + w * (i + 0.5)),
			dressing.surface("planks", tint))
	for x in [-0.75, 0.0, 0.75]:  # cross beams
		box(look, Vector3(0.14, 0.1, half.y * 2.0), Vector3(x * half.x, -0.11, 0), dressing.surface("dark_planks"))
	var r := 0.3
	var barrel: Mesh = props.lathe(PackedVector2Array([
		Vector2(0, -half.x * 0.9), Vector2(r * 0.85, -half.x * 0.9), Vector2(r, 0.0),
		Vector2(r * 0.85, half.x * 0.9), Vector2(0, half.x * 0.9),
	]), 14, true, 3.0)
	for z in [-0.5, 0.5]:  # the barrels under it, lying along the ring
		var b := _mesh(look, barrel, Vector3(0, -0.16 - r, z * half.y * 1.1), dressing.surface("planks", Color(0.7, 0.55, 0.4)))
		b.rotation.z = PI / 2.0
		for x in [-0.6, 0.6]:  # rope lashings
			box(look, Vector3(0.05, r * 2.0 + 0.1, r * 2.0 + 0.02), Vector3(x * half.x, -0.11 - r, z * half.y * 1.1),
				material(Color(0.55, 0.45, 0.3)))


## A word painted on a float's top.
func _stencil(look: Node3D, text: String, size: float) -> void:
	var mark := label(look, text, Vector3(0, 0.035, 0), size, Color(0.2, 0.1, 0.05))
	mark.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	mark.rotation.x = -PI / 2.0
	mark.outline_size = 0
	mark.no_depth_test = false


## The foreman: on a platform past the far rim, at the valve wheel, with the fill pipe beside him.
func _build_foreman() -> void:
	var d: Node = dressing
	var deck := Vector3(0, WALL_TOP + 0.4, -VAT_R + 0.35)  # overhanging the rim, so he is in shot
	d.slab(world, Vector3(3.2, 0.12, 1.6), deck + Vector3(0, -0.06, 0), "grate")
	_foreman = character(world, FOREMAN_LOOK, deck + Vector3(0.5, 0, -0.1), 0.0)
	_foreman.name = "Foreman"
	var mesh: GeometryInstance3D = _foreman.get_node_or_null("Armature/Skeleton3D/character mesh")
	if mesh:  # shaded dark: every suit colour is a player's
		mesh.material_overlay = material(Color(0.03, 0.025, 0.03), 0.6)
	_foreman_rig = rig_of(_foreman)
	# The valve: a wheel on a post at his right hand.
	var post := deck + Vector3(-0.35, 0, 0.25)
	d.pipe(world, post, post + Vector3(0, 1.0, 0), 0.06, 9.0)
	_wheel = Node3D.new()
	_wheel.name = "Wheel"
	_wheel.position = post + Vector3(0, 1.0, 0.12)
	world.add_child(_wheel)
	var rim := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.2
	torus.outer_radius = 0.25
	rim.mesh = torus
	rim.material_override = material(Color(0.7, 0.12, 0.08))
	rim.rotation.x = PI / 2.0
	_wheel.add_child(rim)
	for i in 2:
		var spoke := box(_wheel, Vector3(0.44, 0.035, 0.035), Vector3.ZERO, material(Color(0.6, 0.1, 0.07)))
		spoke.rotation.z = i * PI / 2.0
	var grip := Node3D.new()
	grip.name = "Grip"
	grip.position = Vector3(0.22, 0, 0)
	_wheel.add_child(grip)
	# The fill pipe: over the rim, pouring into the vat while the valves are open.
	var mouth := Vector3(-1.6, WALL_TOP + 1.0, -VAT_R + 0.6)
	d.pipe(world, Vector3(-1.6, WALL_TOP + 1.0, -VAT_R - 2.9), mouth, 0.16, 1.5)
	_spout = cylinder(world, 0.13, 1.0, mouth, material(MASH, 0.95, 0.1))
	_spout.visible = false


# --- Round flow ------------------------------------------------------------------------------------

## Every peer, as the vat is built: the floats' places in their rings (the same everywhere, so
## players can spawn on them before the host's params arrive).
func _lay_out_casks() -> void:
	_phases.clear()
	for i in casks.size():
		var ring := 0 if i < _inner else 1
		var in_ring := _inner if ring == 0 else casks.size() - _inner
		var slot := i if ring == 0 else i - _inner
		_phases.append([ring, TAU * slot / in_ring + (0.0 if ring == 0 else PI / in_ring), i * 1.7, i * 2.3])
	_move_casks(0.0)


## Host: the floats that waterlog, in order (all but FINAL_FLOATS; _logged_at spreads them over
## the surges).
func make_round_params(_round_number: int, _total_rounds: int) -> Dictionary:
	var order: Array = range(casks.size())
	order.shuffle()
	return {"logged": order.slice(0, maxi(casks.size() - FINAL_FLOATS, 0))}


func on_round_params() -> void:
	super.on_round_params()
	for id in players:
		lives[id] = LIVES
		_show_lives(id)


func on_play_started() -> void:
	super.on_play_started()
	_t0_ms = Time.get_ticks_msec()


## Seconds since play started on this peer (0 before).
func play_time() -> float:
	return 0.0 if _t0_ms < 0 else (Time.get_ticks_msec() - _t0_ms) / 1000.0


## Everyone starts on a float of their own, spread round the outer ring.
func spawn_points(count: int) -> Array:
	var out: Array = []
	var outer := casks.size() - _inner
	for i in count:
		var c: int = _inner + (i * outer / maxi(count, 1)) % outer if i < outer else i % casks.size()
		out.append(casks[c].position + Vector3(0, 0.05, 0))
	return out


func speed_factor(id: int) -> float:
	return 0.0 if Time.get_ticks_msec() < int(_rooted_until.get(id, 0)) else 1.0


func _physics_process(_delta: float) -> void:
	if _phases.is_empty():
		return
	_move_casks(play_time())


## Every peer: the mash level, the surges and every cask at play time t.
func _move_casks(t: float) -> void:
	level = level_at(t)
	_mash.position.y = level - 0.02
	_mash_mat.uv1_offset = Vector3(t * 0.01, t * 0.006, 0)
	var turned := t  # the rings turn faster after each surge
	for s in RISES:
		turned += STIR * maxf(0.0, t - float(SURGE_AT[s]) - WARN_S)
	var riders := _riders()
	for i in casks.size():
		var c: AnimatableBody3D = casks[i]
		var ph: Array = _phases[i]
		var ring: Array = RINGS[int(ph[0])]
		var a: float = float(ph[1]) + float(ring[2]) * turned
		var r: float = float(ring[0]) + float(ring[1]) * sin(BREATHE * t + float(ph[2]))
		var on: Array = riders[i]
		var y := level + CASK_FLOAT - DIP * on.size() + 0.04 * sin(1.3 * t + float(ph[3]))
		if _sunk_at.has(i):
			var k: float = (t - float(_sunk_at[i])) / SINK_S
			if k >= 1.0:
				_sunk_at.erase(i)
			else:
				y -= SINK_DEPTH * sin(PI * clampf(k, 0.0, 1.0))
		y -= _logged_drop(i, t)
		c.transform = Transform3D(Basis(Vector3.UP, a), Vector3(sin(a) * r, y, cos(a) * r))  # facing the middle
		# Tip toward whoever stands on it (the look only; the collision stays level).
		var half: Vector2 = KINDS[kinds[i]].half
		var lean := Vector3.ZERO
		for id in on:
			var off: Vector3 = c.transform.affine_inverse() * players[id].position
			lean += Vector3(off.x / half.x, 0, off.z / half.y)
		lean = lean.limit_length(1.0)
		var look: Node3D = c.get_node("Look")
		var axis := Vector3(lean.z, 0, -lean.x)
		look.basis = Basis(axis.normalized(), deg_to_rad(TIP_DEG) * lean.length()) if axis.length() > 0.01 else Basis()


## How far a waterlogged cask has gone down at t (and off for good once it's under).
func _logged_drop(i: int, t: float) -> float:
	var at := _logged_at(i)
	if at < 0.0 or t < at:
		return 0.0
	var k := (t - at) / (LOG_WARN_S + LOG_SINK_S)
	if k >= 1.0:
		if not _gone.has(i):
			_gone[i] = true
			casks[i].collision_layer = 0
			casks[i].visible = false
		return 3.0
	var bubbling := minf((t - at) / LOG_WARN_S, 1.0)
	var sinking := clampf((t - at - LOG_WARN_S) / LOG_SINK_S, 0.0, 1.0)
	return 0.12 * bubbling + 3.0 * sinking * sinking


## When float i starts to waterlog (play seconds), or -1. The surges after the RISES take one each;
## the rest are shared out over the rises, the later ones taking any extra.
func _logged_at(i: int) -> float:
	var order: Array = params.get("logged", [])
	var k := order.find(i)
	if k < 0:
		return -1.0
	var late := SURGE_AT.size() - RISES
	var early := maxi(order.size() - late, 0)
	var s := RISES + (k - early)
	for r in RISES:
		if k < (r + 1) * early / RISES:
			s = r
			break
	return float(SURGE_AT[mini(s, SURGE_AT.size() - 1)]) + WARN_S


## The mash at play time t: a step up (over RISE_S) after each of the first RISES surges' warning.
static func level_at(t: float) -> float:
	var l: float = LEVELS[0]
	for i in RISES:
		var k := (t - float(SURGE_AT[i]) - WARN_S) / RISE_S
		if k > 0.0:
			l = lerpf(float(LEVELS[i]), float(LEVELS[i + 1]), smoothstep(0.0, 1.0, minf(k, 1.0)))
	return l


## Every peer: who stands on each cask (from what this peer sees).
func _riders() -> Array:
	var out: Array = []
	for c in casks:
		out.append([])
	for id in players:
		var p: Node3D = players[id]
		if not p.alive or p.net_state != ArenaPlayer.GROUND:
			continue
		var i := _cask_under(p.position)
		if i >= 0:
			out[i].append(id)
	return out


## The float whose top is under `at` (feet), or -1.
func _cask_under(at: Vector3) -> int:
	for i in casks.size():
		if _gone.has(i):
			continue
		var c: Node3D = casks[i]
		if absf(at.y - c.position.y) < 0.3 and _reach(c.transform, at, KINDS[kinds[i]].half, KINDS[kinds[i]].round)[0] < 0.3:  # the capsule on the rim
			return i
	return -1


## How far `at` is (flat) outside a top with this transform and half size, round or not, and the
## spot on it to climb to (local, a little in from the edge): [distance, local spot].
static func _reach(xf: Transform3D, at: Vector3, half: Vector2, is_round: bool) -> Array:
	var local := xf.affine_inverse() * at
	var flat := Vector2(local.x, local.z)
	if is_round:
		var dir := flat.normalized() if flat.length() > 0.01 else Vector2(0, 1)
		var inset := maxf(half.x - 0.3, 0.1)
		return [maxf(flat.length() - half.x, 0.0), Vector3(dir.x * inset, 0.02, dir.y * inset)]
	var nearest := Vector2(clampf(flat.x, -half.x, half.x), clampf(flat.y, -half.y, half.y))
	var inner := Vector2(maxf(half.x - 0.3, 0.1), maxf(half.y - 0.3, 0.1))
	return [flat.distance_to(nearest), Vector3(clampf(nearest.x, -inner.x, inner.x), 0.02, clampf(nearest.y, -inner.y, inner.y))]


## Where a swimmer at `at` can climb out: the nearest float, ledge or the hub whose edge is within
## CLIMB_REACH and whose top is out of the mash but no more than CLIMB_HIGH above it.
func climb_target(_id: int, at: Vector3) -> Dictionary:
	var best := {}
	var best_d := CLIMB_REACH
	var options: Array = []  # [node, half size, round]
	for i in casks.size():
		if not _gone.has(i):
			options.append([casks[i], KINDS[kinds[i]].half, KINDS[kinds[i]].round])
	options.append([_hub, Vector2(HUB_R, HUB_R), true])
	for ledge in _ledges:
		options.append([ledge, Vector2(LEDGE_SIZE.x / 2.0, LEDGE_SIZE.z / 2.0), false])
	for o in options:
		var node: Node3D = o[0]
		var top := node.global_position.y
		if top < level - 0.2 or top - level > CLIMB_HIGH:
			continue
		var r := _reach(node.global_transform, at, o[1], o[2])
		if float(r[0]) < best_d:
			best_d = r[0]
			best = {"node": node, "local": r[1]}
	return best


func update_play(_delta: float) -> void:
	_read_buttons()
	_show_surge(play_time())
	_show_countdowns()
	if multiplayer.is_server() and not round_over:
		_host_shoves()
		_host_mash()
		_host_crowds()


## Every peer: the klaxon and the valves for each surge, on the schedule (no traffic).
func _show_surge(t: float) -> void:
	if surges_done >= SURGE_AT.size() or t < float(SURGE_AT[surges_done]):
		return
	var index := surges_done
	surges_done += 1
	surged.emit(index)
	sfx(SND_KLAXON, null, -2.0)
	set_info("SURGE!" if index < SURGE_AT.size() - 1 else "LAST SURGE!")
	if is_instance_valid(_foreman_rig):
		_foreman_rig.reach("R", _wheel.get_node("Grip"), 0.3)
	get_tree().create_timer(WARN_S).timeout.connect(_open_valves)


func _open_valves() -> void:
	if not is_inside_tree():
		return
	var spin := create_tween()
	spin.tween_property(_wheel, "rotation:z", _wheel.rotation.z - TAU, 0.9).set_trans(Tween.TRANS_SINE)
	var mouth := _spout.position
	_spout.visible = true
	var drop := mouth.y - level
	_spout.scale = Vector3(1, drop, 1)
	_spout.position = Vector3(mouth.x, level + drop / 2.0, mouth.z)
	_spout_sound = sfx_loop(SND_POUR, _spout, 2.0, 0.55)
	get_tree().create_timer(RISE_S).timeout.connect(func() -> void:
		if not is_inside_tree():
			return
		_spout.visible = false
		_spout.position = mouth
		_spout.scale = Vector3.ONE
		stop_sound(_spout_sound, 0.4)
		if is_instance_valid(_foreman_rig):
			_foreman_rig.release("R", 0.3)
		set_info("STAY OUT OF THE MASH"))


## Every peer: a countdown over everyone in the mash.
func _show_countdowns() -> void:
	var now := Time.get_ticks_msec()
	for id in players:
		var p: Node3D = players[id]
		if not p.alive:
			continue
		if p.net_state == ArenaPlayer.SWIM or p.net_state == ArenaPlayer.CLIMB:
			var left := DROWN_S - (now - int(_in_since.get(id, now))) / 1000.0
			p.set_status("CLIMB OUT! %d" % ceili(maxf(left, 0.0)) if p.net_state == ArenaPlayer.SWIM else "")
		elif _in_since.has(id):
			_in_since.erase(id)
			p.set_status("")


func on_state_shown(id: int, was: int, now: int) -> void:
	var p: Node3D = players.get(id)
	if p == null:
		return
	if now == ArenaPlayer.SWIM and was != ArenaPlayer.CLIMB:
		_in_since[id] = Time.get_ticks_msec()
		sfx(SND_SPLASH, p, 2.0, randf_range(0.8, 0.95))
		props.smoke_puff(p, 8, MASH)
	elif now == ArenaPlayer.CLIMB:
		sfx(SND_CLIMB, p, 0.0)
	elif now == ArenaPlayer.GROUND and was == ArenaPlayer.AIR:
		sfx(SND_LAND, p, -12.0, 1.3)


# --- Shoves --------------------------------------------------------------------------------------

## Controlling peer: shove (action_1). Pressing roots you at once; the host's cooldown decides.
func _read_buttons() -> void:
	var now := Time.get_ticks_msec()
	for id in players:
		if not controls(id):
			continue
		var shove := action_pressed(id)  # read every frame, for the edge detection
		var p: Node3D = players[id]
		if not shove or not p.alive or p.net_state == ArenaPlayer.SWIM or p.net_state == ArenaPlayer.CLIMB:
			continue
		if now - int(_my_push_ms.get(id, -PUSH_COOLDOWN_MS)) < PUSH_COOLDOWN_MS:
			continue
		_my_push_ms[id] = now
		_rooted_until[id] = now + SHOVE_WINDUP_MS
		_push_request_rpc.rpc_id(1, id, p.position, p.net_facing)


## Online, only a player's own peer presses their buttons.
func _sender_ok(player_id: int) -> bool:
	var sender := multiplayer.get_remote_sender_id()
	return GameManager.local_game or sender == player_id or sender == 0


@rpc("any_peer", "call_local", "reliable")
func _push_request_rpc(player_id: int, from: Vector3, facing: float) -> void:
	if not multiplayer.is_server() or round_over or not playing or not _sender_ok(player_id) or not is_alive(player_id):
		return
	var now := Time.get_ticks_msec()
	if now - int(_last_push_ms.get(player_id, -PUSH_COOLDOWN_MS)) < PUSH_COOLDOWN_MS:
		return
	_last_push_ms[player_id] = now
	_windups.append([player_id, from, facing, now + SHOVE_WINDUP_MS])
	_windup_rpc.rpc(player_id)


## Host: land the shoves whose wind-up is over, on whoever is in front of the shover now (on
## roughly the same level: a climber or a swimmer at your feet counts).
func _host_shoves() -> void:
	var now := Time.get_ticks_msec()
	while not _windups.is_empty() and now >= int(_windups[0][3]):
		var w: Array = _windups.pop_front()
		var pusher: int = w[0]
		if not is_alive(pusher):
			continue
		var from: Vector3 = w[1]
		var ours: Vector3 = players[pusher].net_position
		if from.distance_to(ours) > 1.5:
			from = ours
		var ahead := Vector2(sin(float(w[2])), cos(float(w[2])))
		var hits := {}
		for id in alive_ids():
			if id == pusher:
				continue
			var there: Vector3 = players[id].net_position
			var to := Vector2(there.x - from.x, there.z - from.z)
			if there.y - from.y > 0.8 or from.y - there.y > 1.6:
				continue
			if to.length() > PUSH_RANGE or (to.length() > 0.25 and to.normalized().dot(ahead) < PUSH_CONE):
				continue
			var dir := to.normalized() if to.length() > 0.25 else ahead
			hits[id] = Vector3(dir.x, 0.0, dir.y)
			_pushed_by[id] = [pusher, now + PUSH_CREDIT_MS]
		_push_rpc.rpc(pusher, hits)


@rpc("authority", "call_local", "reliable")
func _windup_rpc(pusher: int) -> void:
	var p: Node3D = players.get(pusher)
	if p and p.alive:
		p.rig.shove_windup()


@rpc("authority", "call_local", "reliable")
func _push_rpc(pusher: int, hits: Dictionary) -> void:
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
	shove_landed.emit(pusher, hits.keys())


# --- The mash (host) -------------------------------------------------------------------------------

## Host: who's in the mash (from the synced states), the lives that costs, who climbed out, who
## gets fished out and who drowned.
func _host_mash() -> void:
	var now := Time.get_ticks_msec()
	var dt := 0 if _last_host_ms == 0 else now - _last_host_ms
	_last_host_ms = now
	for id in alive_ids():
		var state: int = players[id].net_state
		var inside := state == ArenaPlayer.SWIM or state == ArenaPlayer.CLIMB
		if _fishing.has(id):  # still in the mash here until their own peer has moved them
			if inside and now - int(_fishing[id]) < FISH_GRACE_MS:
				continue
			_fishing.erase(id)
		if inside and not _under_ms.has(id):
			var pushed: Array = _pushed_by.get(id, [])
			var by: int = pushed[0] if not pushed.is_empty() and now < int(pushed[1]) else NOBODY
			_under_ms[id] = 0
			_dunked_by[id] = by
			went_in.emit(id, by)
			_lose_life(id, by)
		elif inside:
			if state == ArenaPlayer.SWIM:  # the clock stops while you climb
				_under_ms[id] = int(_under_ms[id]) + dt
			if int(_under_ms[id]) >= int(DROWN_S * 1000.0):
				_lose_life(id, int(_dunked_by.get(id, NOBODY)))
				if is_alive(id):
					_fish_out(id)
		elif _under_ms.has(id):
			_under_ms.erase(id)
			_dunked_by.erase(id)
			climbed_out.emit(id)


## Host: one life gone; the last one drowns them (the kill is `by`'s).
func _lose_life(id: int, by: int) -> void:
	var left := int(lives.get(id, LIVES)) - 1
	_lives_rpc.rpc(id, left)
	if left <= 0:
		kill(id, by, "drowned")


## Host: out of time in the mash: onto the nearest float that isn't going under (or the hub).
func _fish_out(id: int) -> void:
	_under_ms.erase(id)
	_dunked_by.erase(id)
	_pushed_by.erase(id)
	_fishing[id] = Time.get_ticks_msec()
	var t := play_time()
	var riders := _riders()
	var at: Vector3 = players[id].net_position
	var best := -1
	var best_d := INF
	for i in casks.size():
		var logs := _logged_at(i)
		if _gone.has(i) or _sunk_at.has(i) or (logs >= 0.0 and t > logs - 1.0) or riders[i].size() >= CROWD - 1:
			continue
		var d := Vector2(casks[i].position.x - at.x, casks[i].position.z - at.z).length()
		if d < best_d:
			best_d = d
			best = i
	fished_out.emit(id)
	_fished_rpc.rpc(id, best)


@rpc("authority", "call_local", "reliable")
func _lives_rpc(id: int, left: int) -> void:
	lives[id] = left
	_show_lives(id)


## Every peer: the foreman fishes them out onto float i (-1: the hub). Their own peer moves them.
@rpc("authority", "call_local", "reliable")
func _fished_rpc(id: int, i: int) -> void:
	var p: Node3D = players.get(id)
	if p == null or not p.alive:
		return
	_in_since.erase(id)
	p.set_status("")
	sfx(SND_SPLASH, p, 0.0, 1.25)
	props.smoke_puff(p, 8, MASH)
	if p.is_multiplayer_authority():
		var node: Node3D = casks[i] if i >= 0 else _hub
		p.put_at(node.position + Vector3(0, 0.1, 0))


## Every peer: a pip over each player's head per life (their suit colour; dark once lost).
func _show_lives(id: int) -> void:
	var p: Node3D = players.get(id)
	if p == null:
		return
	if not _pips.has(id):
		var row: Array = []
		var sphere := SphereMesh.new()
		sphere.radius = 0.13
		sphere.height = 0.26
		for k in LIVES:
			var pip := MeshInstance3D.new()
			pip.mesh = sphere
			pip.position = Vector3((k - (LIVES - 1) / 2.0) * 0.34, 2.8, 0)
			p.add_child(pip)
			row.append(pip)
		_pips[id] = row
	var presence = PlayerManager.player_presences.get(id)
	var full := suit_color(presence) if presence != null else Color.WHITE
	var left := int(lives.get(id, LIVES))
	for k in LIVES:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.no_depth_test = true
		m.render_priority = 10
		if k < left:
			m.albedo_color = full
		else:
			m.albedo_color = Color(0.25, 0.22, 0.2, 0.55)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_pips[id][k].material_override = m
		_pips[id][k].scale = Vector3.ONE if k < left else Vector3.ONE * 0.6


## Host: CROWD or more on one cask for CROWD_MS sinks it under them.
func _host_crowds() -> void:
	var now := Time.get_ticks_msec()
	var t := play_time()
	var riders := _riders()
	for i in casks.size():
		if riders[i].size() < CROWD or _sunk_at.has(i):
			_crowded_since.erase(i)
			continue
		if not _crowded_since.has(i):
			_crowded_since[i] = now
		elif now - int(_crowded_since[i]) >= CROWD_MS:
			_crowded_since.erase(i)
			_sink_rpc.rpc(i, t)


## Every peer: the crowd on cask i sank it (at the host's play time t; ours is close enough).
@rpc("authority", "call_local", "reliable")
func _sink_rpc(i: int, _t: float) -> void:
	_sunk_at[i] = play_time()
	sfx(SND_SPLASH, casks[i], 4.0, 0.7)


func on_killed(id: int, killer_id: int, _cause: String) -> void:
	malort_event.emit(id, 2, "out of lives", false)
	if killer_id != NOBODY and killer_id != id:
		malort_event.emit(killer_id, 1, "knocked someone out", true)


func on_survivor(id: int) -> void:
	malort_event.emit(id, 1, "last one standing", true)


## Every peer: they go under.
func on_death_shown(id: int, _cause: String) -> void:
	var p: Node3D = players.get(id)
	if p == null:
		return
	p.set_status("")
	for pip in _pips.get(id, []):
		pip.visible = false
	sfx(SND_SPLASH, p, 4.0, 0.6)
	props.smoke_puff(p, 14, MASH)
	var down := create_tween()
	down.tween_property(p, "position:y", p.position.y - 2.2, 1.6).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)


func on_points(points: Dictionary) -> void:
	super.on_points(points)
	for id in players:
		var p: Node3D = players[id]
		if p.alive:
			p.rig.cheer()
