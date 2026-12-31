extends "res://malort/minigames/shared/bar_minigame.gd"
## SHOT ROULETTE: a shell game where only one shot is safe. A row of dark shot cups (one more than
## there are players) stands on the bar, one of them holding water. The head barkeep walks down the row
## pouring Malort into every other one, covers them all with coasters and shuffles them, two at a time,
## with a hand on each. Then everyone picks a cup (left/right) and locks it in; several can pick the
## same one. Whoever finds the water lives (1 point); everyone else gets a Malort slid down the bar,
## downs it and drops dead. Nobody found it? Everyone dies, and the barkeep drinks the water. Every
## round the shuffle is longer and quicker. The pour, shuffle and pick are seen first-person from each
## seat (split screen on a couch); the reveal is one wide shot.
##
## The host picks the cup and the swaps (params); every peer plays the pour and the shuffle from them
## on its own clock (_animate is a function of the time since play started). Picks stream like the
## other bar games' live values; a lock-in is the attempt (submit). The reveal plays on every peer
## when the points arrive.
##
## Hands: everything the barkeep and the customers handle is placed within arm's reach (the
## characters' arms are short), and whatever they carry follows the real palm (rig.palm), so it stays
## in the hand. In a swap each hand takes the cup on its own side, and they trade cups halfway, so
## the arms never cross.

const Cups = preload("res://malort/minigames/shot_roulette/cups.gd")

const COUNTER_Y := 1.0
const PLAYER_GAP := 0.8
const PLAYER_Z := 0.5  # the customers' side (the counter's front edge is at 0.28)
const KEEP_Z := -0.64  # the barkeep, just behind the counter's back edge (-0.52)
const CUP_GAP := 0.3
const CUP_Z := -0.36  # near the barkeep's side, where he can reach
const CUP_H := 0.12
const CUP_R := 0.055
const COASTER_R := 0.07
const ARC := 0.08  # how far a cup swings out of line while it's swapped (just enough to pass)
const LEAN := 30.0  # the barkeep leans over the bar to shuffle
const POUR_LEAN := 22.0
const DRINK_LEAN := 26.0  # a customer leans over the bar for the shot
const SHOULDER := 0.22  # a shoulder's sideways offset from the body
## Elbows while shuffling (skeleton space: +X forward, +Y up, +Z his right): back and only a little
## out, so the forearms come down onto the cups side by side instead of angling into each other.
const SHUFFLE_ELBOWS := {"R": Vector3(-1.0, -0.4, 0.3), "L": Vector3(-1.0, -0.4, -0.3)}
const EYE_Y := 1.62  # first person: a customer's eyes
const FIRST_PERSON_FOV := 58.0
const OWN_LAYER_BIT := 10  # player i's body and name: visual layer 11 + i, which their own view skips

## The round on every peer's clock, in seconds from the start of play.
const GRAB_BOTTLE_AT := 0.2  # his left hand to the bottle (0.3 s)
const POUR_FROM := 0.8  # the first pour (after lifting the bottle)
const MOVE_S := 0.24  # each pour: over to the cup, tip, pour, tip back
const TIP_S := 0.12
const FLOW_S := 0.3
const UNTIP_S := 0.1
const POUR_EACH := MOVE_S + TIP_S + FLOW_S + UNTIP_S
const PUT_BACK_S := 0.5
const COVER_STEP := 0.05
const SWAP_PAUSE := 0.05
const PICK_S := 5.0
const MOVE_REPEAT_S := 0.18  # a held direction moves the pick again after this

## The reveal, in seconds from the points arriving.
const SLIDE_AT := 0.7
const SLIDE_S := 0.7
const GRAB_AT := 1.5
const SIP_AT := 1.8
const DROP_AT := 2.6
const DIE_AT := 3.6
const POINTS_AT := 4.6

const SND_POUR := AUDIO + "pour_loop.ogg"
const SND_CLINK := [AUDIO + "glass_clink_1.ogg", AUDIO + "glass_clink_2.ogg"]
const SND_DOWN := [AUDIO + "glass_down_1.ogg", AUDIO + "glass_down_2.ogg", AUDIO + "glass_down_3.ogg"]
const SND_SCRAPE := AUDIO + "scrape.ogg"
const SND_GULP := [AUDIO + "splash_1.ogg", AUDIO + "splash_2.ogg"]
const SND_PICK := "res://audio/unique/blip1.ogg"
const SND_COUGH := ["res://audio/sfx/anim1_cough1.ogg", "res://audio/sfx/anim2_cough2.ogg", "res://audio/sfx/anim3_cough1.ogg"]
const MALORT_COLOR := Color(0.92, 0.74, 0.22)
const WATER_COLOR := Color(0.8, 0.88, 0.95)
const SAFE_GLOW := Color(0.6, 0.85, 1.0)
const SICK := Color(0.55, 0.78, 0.22)

## Every peer: someone downed their shot (for tests): a customer the Malort (malort true, dies), or
## the barkeep the water (id NO_ID) when nobody found it.
signal drank(id: int, malort: bool)

const NO_ID := -100

## Test harness: id -> the cup to move the pick to (see debug/minigame_test.gd).
var debug_cursor: Dictionary = {}

var _cups: Array = []  # cup -> Node3D (cups are numbered by their starting slot)
var _coasters: Array = []  # cup -> Node3D
var _liquids: Array = []  # cup -> MeshInstance3D
var _keep: Node3D
var _keep_rig: Node
var _keep_x := 0.0  # where the barkeep is heading along the bar
var _bottle: Node3D
var _bottle_rest: Transform3D
var _bottle_goal: Node3D  # where his hand goes for the bottle (its grip, as the pour wants it)
var _stream: MeshInstance3D
var _pour_sound: Node
var _t0_ms: int = 0  # when play started here (0 = not yet)
var _fired: Dictionary = {}  # one-off timeline moments already played
var _swap_hands: int = -1  # the half-swap the barkeep's hands are on
var _cursor: Dictionary = {}  # id -> slot being pointed at
var _camera: Camera3D
var _overhead: Transform3D  # high over the bar (the spare quarter of a three-player split)
var _views: CanvasLayer  # the first-person views (_show_views)
var _arrows: Dictionary = {}  # id -> Node3D over the cup
var _pointers: Dictionary = {}  # id -> where the pointing hand goes
var _locked: Dictionary = {}  # id -> slot (every peer, from the result)
var _held: Dictionary = {}  # controlling peer: id -> [direction, seconds held]
var _was_pressed: Dictionary = {}  # controlling peer: id -> the button last frame
var _lock_order: Array = []  # host: ids in the order they locked in
var _carry: Array = []  # [node, rig, side, offset from the palm]: in a hand every frame
## Tests: id (NO_ID: the barkeep) -> how far the hand was from the shot as it picked it up (metres).
var grab_miss: Dictionary = {}


func _ready() -> void:
	play_seconds = 14.0  # set per round in on_round_params
	results_seconds = POINTS_AT + 1.6
	super._ready()


# --- The room ---------------------------------------------------------------------------------

func build_scene() -> void:
	var width := maxf(player_ids.size(), 2) * PLAYER_GAP + 1.2
	var d: Node = dressing
	d.slab(self, Vector3(16, 0.1, 12), Vector3(0, -0.05, 1.0), "tiles")
	d.slab(self, Vector3(16, 2.0, 0.2), Vector3(0, 1.0, -2.0), "brick")
	d.slab(self, Vector3(16, 3.0, 0.2), Vector3(0, 3.5, -2.0), "plaster")
	d.slab(self, Vector3(16, 0.08, 0.06), Vector3(0, 2.0, -1.88), "dark_steel")
	d.pipe(self, Vector3(-8, 2.6, -1.8), Vector3(8, 2.6, -1.8), 0.06)
	d.back_bar(self, width + 0.6, Vector3(0, 0, -1.68), 2.1, 19)
	d.neon(self, "Malört", Vector3(-width / 2.0 - 0.9, 1.85, -1.86), Color(1.0, 0.2, 0.32), 0.22)
	d.neon(self, "NO REFUNDS", Vector3(width / 2.0 + 0.9, 1.7, -1.86), Color(0.25, 0.85, 1.0), 0.12)
	var side := width / 2.0 + 0.6
	d.game_prop("radiator", self, Vector3(-side - 0.4, 0, -1.75), 0.75, 90.0)
	d.game_prop("no_smoking", self, Vector3(-side - 0.4, 1.05, -1.89), 0.45)
	d.keg(self, Vector3(side + 0.3, 0, -1.4))
	d.keg(self, Vector3(side + 0.8, 0, -1.45))
	d.game_prop("crate", self, Vector3(-side - 0.6, 0, -1.0), 0.45, 15.0)
	d.counter(self, Vector3(width, COUNTER_Y, 0.8), Vector3(0, 0, -0.12))
	for x in [-0.6, 0.6]:
		d.pendant_lamp(self, Vector3(x, 3.0, -0.2), 0.7, 1.0, 2.6)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 15, 0)
	sun.light_energy = 0.55
	sun.light_color = Color(1.0, 0.85, 0.7)
	sun.shadow_enabled = true
	add_child(sun)
	# The shared screen: the whole bar and the floor where the losers drop (the briefing and the
	# reveal). The pour, shuffle and pick are watched first-person instead (_show_views).
	_camera = Camera3D.new()
	_camera.fov = 36
	add_child(_camera)
	_camera.look_at_from_position(Vector3(0, 3.3 + width * 0.3, 1.2 + width * 0.3), Vector3(0, COUNTER_Y, -0.25))
	_overhead = _camera.transform
	_camera.look_at_from_position(Vector3(0, 3.6 + width * 0.25, 3.6 + width * 0.32), Vector3(0, 0.85, 0.4))
	_camera.make_current()
	_keep = head_barkeep(self, Vector3(0, 0, KEEP_Z), 0.0)  # facing the customers
	_keep_rig = rig_of(_keep)
	for bone in ["hand.L", "hand.R", "head"]:  # followed from the start, so they're in place when read
		_keep_rig.follow(bone)
	_bottle = props.liquor_bottle(self, 5)  # the back bar's Malort
	_bottle.scale = Vector3.ONE * 1.4
	var grip := Node3D.new()
	grip.name = "Grip"
	grip.position = Vector3(0, 0.2, 0)
	_bottle.add_child(grip)
	var mouth := Node3D.new()
	mouth.name = "Mouth"
	mouth.position = Vector3(0, 0.33, 0)
	_bottle.add_child(mouth)
	_bottle_goal = Node3D.new()
	add_child(_bottle_goal)
	_stream = cylinder(self, 0.007, 1.0, Vector3.ZERO, material(MALORT_COLOR, 0.85, 0.3))
	_stream.visible = false


func _player_x(index: int) -> float:
	return (index - (player_ids.size() - 1) / 2.0) * PLAYER_GAP


static func slot_x(slot: int, cups: int) -> float:
	return (slot - (cups - 1) / 2.0) * CUP_GAP


func build_station(index: int, id: int, presence) -> void:
	var root := Node3D.new()
	root.name = "Station%d" % id
	stations.add_child(root)
	var x := _player_x(index)
	var model := bartender(root, id, presence, Vector3(x, 0, PLAYER_Z), 180.0)  # a customer, facing the bar
	for bone in ["hand.R", "head"]:
		rigs[id].follow(bone)
	var label := station_label(root, id, presence, Vector3(x, 2.25, PLAYER_Z))
	for node in [model, label] + model.find_children("*", "VisualInstance3D", true, false):
		if node is VisualInstance3D:  # their own view looks out through this head: hide it there
			node.layers = 1 << (OWN_LAYER_BIT + index)
	var arrow := Node3D.new()  # their pick: a cone pointing down at the cup
	arrow.visible = false
	root.add_child(arrow)
	var cone := cylinder(arrow, 0.0, 0.13, Vector3(0, 0.065, 0), material(suit_color(presence), 1.0, 0.6), 0.055)
	cone.name = "Cone"
	_arrows[id] = arrow
	var pointer := Node3D.new()
	root.add_child(pointer)
	_pointers[id] = pointer


## Every peer: a first-person view from the seat of each player it controls (one on an online peer,
## everyone on a couch: two side by side, three or four in quarters, the spare quarter overhead).
## Shown for the pour, the shuffle and the pick; the reveal goes back to the shared wide shot.
func _show_views(on: bool) -> void:
	if _views == null and on:
		_build_views()
	if _views:
		_views.visible = on
		_camera.cull_mask = 0 if on else 0xFFFFF  # nothing to draw under the views


func _build_views() -> void:
	var mine: Array = player_ids.filter(func(id): return controls(id))
	if mine.is_empty():
		return
	_views = CanvasLayer.new()
	_views.layer = -1  # under the HUD and the game's menus
	add_child(_views)
	var grid := GridContainer.new()
	grid.columns = 1 if mine.size() == 1 else 2
	grid.set_anchors_preset(Control.PRESET_FULL_RECT)
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	_views.add_child(grid)
	for k in (4 if mine.size() == 3 else mine.size()):
		var cell := Control.new()
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.size_flags_vertical = Control.SIZE_EXPAND_FILL
		grid.add_child(cell)
		var box := SubViewportContainer.new()
		box.stretch = true
		box.set_anchors_preset(Control.PRESET_FULL_RECT)
		cell.add_child(box)
		var view := SubViewport.new()  # shares the minigame's world
		box.add_child(view)
		var cam := Camera3D.new()
		view.add_child(cam)
		cam.current = true
		if k >= mine.size():
			cam.fov = _camera.fov
			cam.transform = _overhead
			continue
		var index: int = player_ids.find(mine[k])
		var x := _player_x(index)
		cam.fov = FIRST_PERSON_FOV
		cam.cull_mask = 0xFFFFF & ~(1 << (OWN_LAYER_BIT + index))
		# Down at the cups, with the barkeep's face still in the top of the frame.
		cam.look_at_from_position(Vector3(x, EYE_Y, PLAYER_Z - 0.1), Vector3(x * 0.3, EYE_Y - 0.32, CUP_Z - 0.3))
		if mine.size() > 1:  # whose view is whose
			var presence = PlayerManager.player_presences.get(mine[k])
			var tag := Label.new()
			tag.text = player_name(mine[k])
			tag.add_theme_font_override("font", font)
			tag.add_theme_font_size_override("font_size", 30)
			tag.add_theme_color_override("font_color", suit_color(presence))
			tag.add_theme_color_override("font_outline_color", Color.BLACK)
			tag.add_theme_constant_override("outline_size", 10)
			cell.add_child(tag)
			tag.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 18)  # the top is the HUD's


## Every peer, once the host's params arrive: the cups, lined up, the safe one holding water and the
## rest empty (the Malort is poured in front of everyone).
func on_round_params() -> void:
	var n: int = params.cups
	play_seconds = shuffle_end() + PICK_S
	_show_views(true)
	set_info("ROUND %d  -  WATCH THE WATER" % round_number if round_number > 0 else "WATCH THE WATER")
	for cup in n:
		var node := Node3D.new()
		node.name = "Cup%d" % cup
		node.position = Vector3(slot_x(cup, n), COUNTER_Y, CUP_Z)
		add_child(node)
		_cups.append(node)
		var body: Mesh = props.lathe(PackedVector2Array([
			Vector2(0, 0), Vector2(CUP_R * 0.82, 0), Vector2(CUP_R * 0.85, 0.012), Vector2(CUP_R, CUP_H - 0.004),
			Vector2(CUP_R - 0.004, CUP_H), Vector2(CUP_R - 0.009, CUP_H), Vector2(CUP_R * 0.75, 0.02), Vector2(0, 0.02),
		]), 10, true)
		var glaze := material(Color(0.07, 0.06, 0.06))
		glaze.roughness = 0.25
		glaze.metallic_specular = 0.8
		_mesh(node, body, Vector3.ZERO, glaze)
		var safe: bool = cup == int(params.safe)
		var liquid := cylinder(node, CUP_R - 0.009, 0.004, Vector3(0, CUP_H - 0.018, 0),
			material(WATER_COLOR if safe else MALORT_COLOR, 1.0, 0.05 if safe else 0.25))
		liquid.visible = safe
		_liquids.append(liquid)
		var coaster := Node3D.new()
		coaster.visible = false
		node.add_child(coaster)
		cylinder(coaster, COASTER_R, 0.008, Vector3(0, 0.004, 0), material(Color(0.82, 0.74, 0.58)))
		cylinder(coaster, COASTER_R * 0.6, 0.009, Vector3(0, 0.004, 0), material(Color(0.7, 0.15, 0.12)))
		_coasters.append(coaster)
		var grip := Node3D.new()  # where a hand goes: on top of the coaster
		grip.name = "Grip"
		grip.position = Vector3(0, CUP_H + 0.015, 0)
		node.add_child(grip)
	# The bottle stands at the right-hand end (his left), at the back of the counter.
	_bottle_rest = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 1.4), Vector3(slot_x(n - 1, n) + 0.3, COUNTER_Y, CUP_Z - 0.08))
	_bottle.transform = _bottle_rest
	for i in player_ids.size():  # everyone starts pointing at the cup nearest them
		var id: int = player_ids[i]
		_cursor[id] = clampi(roundi(_player_x(i) / CUP_GAP + (n - 1) / 2.0), 0, n - 1)


## Host: the safe cup, the swaps and how fast they go. Longer and quicker every round.
func make_round_params(round_index: int, _total_rounds: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var n := clampi(player_ids.size() + 1, 3, 9)
	var r := maxi(round_index, 1)
	var count := 6 + 3 * (r - 1) + n / 3
	return {"cups": n, "safe": rng.randi_range(0, n - 1), "swaps": Cups.make_swaps(rng, n, count),
		"swap_s": maxf(0.18, 0.46 - 0.11 * (r - 1))}


## The cups he pours Malort into, in order: from his left-hand end, skipping the water.
func pour_order() -> Array:
	var n: int = params.cups
	return range(n - 1, -1, -1).filter(func(c): return c != int(params.safe))


func pours_end() -> float:
	return POUR_FROM + pour_order().size() * POUR_EACH


func cover_at() -> float:
	return pours_end() + PUT_BACK_S + 0.2


func shuffle_at() -> float:
	return cover_at() + 0.7


func shuffle_end() -> float:
	return shuffle_at() + params.swaps.size() * (float(params.swap_s) + SWAP_PAUSE) + 0.3


func safe_slot() -> int:
	return Cups.track(int(params.safe), int(params.cups), params.swaps)


# --- The pour and the shuffle (every peer, from the time since play started) -------------------

func on_play_started() -> void:
	_t0_ms = Time.get_ticks_msec()


func _time() -> float:
	return (Time.get_ticks_msec() - _t0_ms) / 1000.0 if _t0_ms > 0 else -1.0


func _once(key: String) -> bool:
	if _fired.has(key):
		return false
	_fired[key] = true
	return true


func _process(delta: float) -> void:
	super._process(delta)
	var t := _time()
	if t >= 0.0 and not _cups.is_empty() and t < shuffle_end() + 1.0:
		_animate(t)
	if is_instance_valid(_keep):
		_keep.position.x = lerpf(_keep.position.x, _keep_x, 1.0 - exp(-20.0 * delta))
	for c in _carry:
		if is_instance_valid(c[0]) and is_instance_valid(c[1]):
			c[0].global_position = c[1].palm(c[2]) + c[3]
	_update_picks()


func _animate(t: float) -> void:
	_animate_pour(t)
	var n: int = params.cups
	# The coasters drop onto every cup.
	for cup in n:
		var at := cover_at() + cup * COVER_STEP
		var coaster: Node3D = _coasters[cup]
		if t >= at:
			coaster.visible = true
			var k := minf((t - at) / 0.18, 1.0)
			coaster.position = Vector3(0, CUP_H + 0.25 * (1.0 - k * k), 0)
			if k >= 1.0 and _once("coaster %d" % cup):
				sfx(SND_CLINK, coaster, -12.0, 1.4)
	# The shuffle. Each hand takes the cup on its own side and they trade cups halfway, so the arms
	# never cross. He faces the customers, so his right hand is on the -x side.
	var swap_s := float(params.swap_s)
	var step := swap_s + SWAP_PAUSE
	var swaps: Array = params.swaps
	var start := shuffle_at()
	var k := int(floor((t - start) / step)) if t >= start else -1
	var done := clampi(k, 0, swaps.size())
	var slot_of: Array = Cups.slots_after(n, swaps, done)
	for cup in n:
		_cups[cup].position = Vector3(slot_x(slot_of[cup], n), COUNTER_Y, CUP_Z)
	if k >= 0 and k < swaps.size():
		var a: int = swaps[k][0]
		var b: int = swaps[k][1]
		var raw := clampf((t - start - k * step) / swap_s, 0.0, 1.0)
		var e := _ease(raw)
		var ca: int = slot_of.find(a)
		var cb: int = slot_of.find(b)
		_cups[ca].position = Vector3(lerpf(slot_x(a, n), slot_x(b, n), e), COUNTER_Y, CUP_Z + ARC * sin(PI * e))
		_cups[cb].position = Vector3(lerpf(slot_x(b, n), slot_x(a, n), e), COUNTER_Y, CUP_Z - ARC * sin(PI * e))
		var half := k * 2 + (0 if raw < 0.5 else 1)
		if _swap_hands != half:
			var first := half % 2 == 0
			var glide := minf(0.08, swap_s * 0.3) if _swap_hands >= 0 else 0.12
			_swap_hands = half
			_keep_rig.reach("R", _cups[ca if first else cb].get_node("Grip"), glide, SHUFFLE_ELBOWS.R)
			_keep_rig.reach("L", _cups[cb if first else ca].get_node("Grip"), glide, SHUFFLE_ELBOWS.L)
			if first:
				_keep_x = (slot_x(a, n) + slot_x(b, n)) / 2.0
				sfx(SND_SCRAPE, _cups[ca], -16.0, 1.6 + randf() * 0.3)
			if k == 0 and first:
				_keep_rig.lean(LEAN, 0.2)
				set_info("FOLLOW THE WATER")
	elif t >= start - 0.4 and t < start and _once("lean in"):
		_keep_rig.lean(LEAN, 0.4)
	if t >= start + swaps.size() * step and _once("shuffle done"):
		_keep_rig.release("", 0.3)
		_keep_rig.lean(0.0, 0.3)
		_keep_x = 0.0
	if t >= shuffle_end() and _once("pick"):
		set_info("PICK THE WATER  -  LOCK IT IN")
		for id in _arrows:
			_arrows[id].visible = true


## The pour: his left hand takes the bottle, and he walks down the row tipping Malort into every cup
## but the water. The bottle sits where the pour wants it, shifted onto his real palm.
func _animate_pour(t: float) -> void:
	var order := pour_order()
	var holding := t >= GRAB_BOTTLE_AT + 0.3 and t < pours_end() + PUT_BACK_S
	if t >= GRAB_BOTTLE_AT and _once("reach bottle"):
		_keep_rig.reach("L", _bottle_goal, 0.3)
		_keep_rig.lean(POUR_LEAN, 0.4)
	var want := _bottle_at(t, order)
	var grip_at: Vector3 = want * Vector3(0, 0.2, 0)
	_bottle_goal.global_position = grip_at
	_bottle.transform = want
	if holding:
		_bottle.global_position += _keep_rig.palm("L") - grip_at
	# Along the bar with the bottle, his left hand (+x) under its grip.
	if t < pours_end() + PUT_BACK_S:
		_keep_x = grip_at.x - SHOULDER
	elif _once("let go of bottle"):
		_keep_rig.release("L", 0.3)
		_keep_rig.lean(0.0, 0.4)
		_keep_x = 0.0
	# The stream and the cups filling.
	var flowing := -1
	for i in order.size():
		var at := POUR_FROM + i * POUR_EACH + MOVE_S + TIP_S
		var cup: int = order[i]
		if t < at:
			continue
		var liquid: Node3D = _liquids[cup]
		liquid.visible = true
		liquid.scale = Vector3.ONE * clampf((t - at) / FLOW_S * 1.5, 0.2, 1.0)
		if t < at + FLOW_S:
			flowing = cup
			if _once("pour %d" % i):
				_pour_sound = sfx_loop(SND_POUR, _cups[cup], -6.0, 1.3)
		elif _once("pour end %d" % i):
			stop_sound(_pour_sound, 0.05)
	_stream.visible = flowing >= 0
	if flowing >= 0:
		var from: Vector3 = _bottle.get_node("Mouth").global_position
		var to: Vector3 = _cups[flowing].global_position + Vector3(0, CUP_H - 0.02, 0)
		_stream.global_position = (from + to) / 2.0
		_stream.scale = Vector3(1, maxf(from.y - to.y, 0.01), 1)


## Where the bottle should be at time t (its grip is where his hand goes).
func _bottle_at(t: float, order: Array) -> Transform3D:
	var lifted := Transform3D(_bottle_rest.basis, _bottle_rest.origin + Vector3(-0.04, 0.16, 0.04))
	if t < GRAB_BOTTLE_AT + 0.3:
		return _bottle_rest
	if t < POUR_FROM:
		return _bottle_rest.interpolate_with(lifted, _ease((t - GRAB_BOTTLE_AT - 0.3) / (POUR_FROM - GRAB_BOTTLE_AT - 0.3)))
	var i := int(floor((t - POUR_FROM) / POUR_EACH))
	if i >= order.size():
		var back := clampf((t - pours_end()) / PUT_BACK_S, 0.0, 1.0)
		return _hover(order.back()).interpolate_with(_bottle_rest, _ease(back))
	var u := t - POUR_FROM - i * POUR_EACH
	var hover := _hover(order[i])
	var tipped := _tipped(order[i])
	if u < MOVE_S:
		return (lifted if i == 0 else _hover(order[i - 1])).interpolate_with(hover, _ease(u / MOVE_S))
	u -= MOVE_S
	if u < TIP_S:
		return hover.interpolate_with(tipped, _ease(u / TIP_S))
	u -= TIP_S + FLOW_S
	return tipped if u < 0.0 else tipped.interpolate_with(hover, _ease(minf(u / UNTIP_S, 1.0)))


## The bottle tipped over a cup, its mouth just above it (pouring toward -x, away from his hand).
func _tipped(cup: int) -> Transform3D:
	var basis := Basis(Vector3.BACK, deg_to_rad(105.0)) * _bottle_rest.basis
	var top: Vector3 = _cups[cup].global_position + Vector3(0, CUP_H + 0.08, 0)
	return Transform3D(basis, top - basis * Vector3(0, 0.33, 0))


## Upright, held where it tips from: the grip barely moves as it tips.
func _hover(cup: int) -> Transform3D:
	var grip: Vector3 = _tipped(cup) * Vector3(0, 0.2, 0)
	return Transform3D(_bottle_rest.basis, grip + Vector3(0, 0.04, 0) - _bottle_rest.basis * Vector3(0, 0.2, 0))


static func _ease(x: float) -> float:
	return x * x * (3.0 - 2.0 * x)


func picking() -> bool:
	return _t0_ms > 0 and _time() >= shuffle_end() and not round_over


## Test harness: how far the barkeep's hands are from what they hold (metres; 0 when free).
func keep_hand_miss() -> float:
	return maxf(_keep_rig.miss("L"), _keep_rig.miss("R"))


## Test harness: how far the barkeep's hands are crossed (his right palm past his left, toward +x;
## 0 when they aren't, or aren't both placed).
func keep_hands_crossed() -> float:
	for side in ["L", "R"]:
		if not _keep_rig._ik_goal.has(side) or _keep_rig._ik[side].influence < 0.99:
			return 0.0
	return maxf(_keep_rig.palm("R").x - _keep_rig.palm("L").x, 0.0)


# --- Picking ---------------------------------------------------------------------------------

## Controlling peer: left/right moves the pick, the button locks it in.
func update_player(id: int, pressed: bool, delta: float) -> void:
	var was: bool = _was_pressed.get(id, true)  # held as the pick opens: let go first
	_was_pressed[id] = pressed
	if not picking() or not _cursor.has(id):
		return
	var n: int = params.cups
	var dir := _direction(id)
	var held: Array = _held.get(id, [0, 0.0])
	if dir != 0 and (dir != held[0] or held[1] >= MOVE_REPEAT_S):
		_cursor[id] = clampi(_cursor[id] + dir, 0, n - 1)
		held = [dir, 0.0]
		sfx(SND_PICK, null, -18.0, 1.4)
		stream(id, _cursor[id], true)
	elif dir != 0:
		held[1] += delta
	else:
		held = [0, 0.0]
	_held[id] = held
	if pressed and not was:
		submit(id, {"cup": _cursor[id]})


## -1, 0 or 1 from left/right (or the test harness's target cup).
func _direction(id: int) -> int:
	if debug_cursor.has(id):
		return signi(int(debug_cursor[id]) - int(_cursor[id]))
	var presence = PlayerManager.player_presences.get(id)
	if input_blocked(presence):
		return 0
	var x: float = DynamicInput.get_axis(presence.device_id, "left", "right")
	return 0 if absf(x) < 0.5 else signi(int(signf(x)))


func on_live_value(id: int, value) -> void:
	if value is int and _cursor.has(id) and not _locked.has(id):
		_cursor[id] = clampi(value, 0, int(params.cups) - 1)


## Every peer, every frame: the arrows over the picked cups (stacked when they share one) and the
## customers pointing at theirs.
func _update_picks() -> void:
	if _cups.is_empty():
		return
	var stack := {}
	for id in player_ids:
		var arrow: Node3D = _arrows.get(id)
		if not is_instance_valid(arrow) or not _cursor.has(id):
			continue
		var slot: int = _locked.get(id, _cursor[id])
		var level: int = stack.get(slot, 0)
		stack[slot] = level + 1
		var bob := 0.0 if _locked.has(id) else 0.02 * sin(Time.get_ticks_msec() / 160.0)
		var goal := Vector3(slot_x(slot, int(params.cups)), COUNTER_Y + CUP_H + 0.1 + 0.16 * level + bob, CUP_Z)
		arrow.global_position = arrow.global_position.lerp(goal, 0.35) if arrow.visible else goal
		var rig: Node = rigs.get(id)
		if arrow.visible and is_instance_valid(rig) and not is_shot(id) and not _fired.has("reveal"):
			var shoulder: Vector3 = rig.model.global_position + Vector3(0.12, 1.4, 0)
			_pointers[id].global_position = shoulder + (goal - shoulder).normalized() * 0.5
			if _once("point %d" % id):
				rig.reach("R", _pointers[id], 0.2)


func force_finish(id: int) -> Dictionary:
	return {"cup": _cursor.get(id, Cups.NO_PICK)}


func evaluate_result(id: int, raw: Dictionary) -> Dictionary:
	var cup := int(raw.get("cup", Cups.NO_PICK))
	if cup < 0 or cup >= int(params.cups):
		cup = Cups.NO_PICK
	_lock_order.append(id)
	return {"cup": cup, "error": 0.0, "bust": false, "text": "LOCKED" if cup != Cups.NO_PICK else "NO PICK"}


func on_result(id: int, result: Dictionary) -> void:
	var cup := int(result.get("cup", Cups.NO_PICK))
	if cup == Cups.NO_PICK:
		return
	_locked[id] = cup
	_cursor[id] = cup
	var arrow: Node3D = _arrows.get(id)
	if is_instance_valid(arrow):
		arrow.scale = Vector3.ONE * 1.3
		sfx(SND_CLINK, arrow, -8.0, 0.8)


func score_round(results: Dictionary) -> Dictionary:
	var picks := {}
	for id in results:
		picks[id] = int(results[id].get("cup", Cups.NO_PICK))
	return Cups.points(picks, safe_slot())


func result_events(id: int, result: Dictionary) -> Array:
	var cup := int(result.get("cup", Cups.NO_PICK))
	if cup != safe_slot():
		return [[2, "downed the malort", false]]
	if not _lock_order.is_empty() and _lock_order[0] == id:
		return [[1, "first to lock in the water", true]]
	return []


# --- The reveal (every peer, once the points arrive) --------------------------------------------

func on_points(points: Dictionary) -> void:
	_fired["reveal"] = true
	stop_sound(_pour_sound)
	set_info("")
	var safe := safe_slot()
	var n: int = params.cups
	var slot_of: Array = Cups.slots_after(n, params.swaps, params.swaps.size())
	for cup in n:  # coasters off
		var coaster: Node3D = _coasters[cup]
		var fly := create_tween().set_parallel()
		fly.tween_property(coaster, "position", coaster.position + Vector3(randf_range(-0.15, 0.15), 0.35, 0.25), 0.35) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		fly.tween_property(coaster, "rotation", Vector3(randf_range(2, 4), randf_range(-2, 2), 0), 0.35)
		fly.chain().tween_callback(coaster.hide)
	sfx(SND_CLINK, null, -6.0, 0.9)
	var water: Node3D = _cups[slot_of.find(safe)]
	var glow := OmniLight3D.new()
	glow.light_color = SAFE_GLOW
	glow.light_energy = 1.6
	glow.omni_range = 0.9
	add_child(glow)
	glow.global_position = water.global_position + Vector3(0, CUP_H + 0.15, 0)
	# The coasters come off in first person; then the shared wide shot, to watch who drinks.
	get_tree().create_timer(SLIDE_AT - 0.1).timeout.connect(_show_views.bind(false))
	var safe_ones: Array = player_ids.filter(func(id): return _locked.get(id, Cups.NO_PICK) == safe)
	var served := {}  # malort cup -> how many shots it has sent
	for id in player_ids:
		if not is_instance_valid(rigs.get(id)):
			continue
		if id in safe_ones:
			get_tree().create_timer(SLIDE_AT + 0.3).timeout.connect(func() -> void:
				if is_instance_valid(rigs.get(id)):
					rigs[id].release("R", 0.2)
					rigs[id].cheer())
			continue
		# A Malort from the cup they picked (or the one nearest them), slid down the bar.
		var slot: int = _locked.get(id, -1)
		if slot < 0 or slot == safe:
			slot = _nearest_malort(rigs[id].model.global_position.x, safe)
		var cup: Node3D = _cups[slot_of.find(slot)]
		served[cup] = served.get(cup, 0) + 1
		_serve(id, cup)
	for cup in served:
		get_tree().create_timer(SLIDE_AT).timeout.connect(cup.hide)  # it's the one sliding down
	if safe_ones.is_empty():
		_keep_drinks(water)
	else:
		sfx(SND_APPLAUSE, null, -12.0)
	get_tree().create_timer(POINTS_AT).timeout.connect(_show_points.bind(points))


func _nearest_malort(x: float, safe: int) -> int:
	var n: int = params.cups
	var best := 0 if safe != 0 else 1
	for slot in n:
		if slot != safe and absf(slot_x(slot, n) - x) < absf(slot_x(best, n) - x):
			best = slot
	return best


## A shot of Malort slides down the bar to this customer, who downs it and drops dead.
func _serve(id: int, from_cup: Node3D) -> void:
	var rig: Node = rigs[id]
	rig.release("R", 0.2)
	var shot := _filled_cup(MALORT_COLOR)
	shot.global_position = from_cup.global_position
	var x: float = rig.model.global_position.x
	var front := Vector3(x + 0.1, COUNTER_Y, 0.16)  # in front of their right hand
	var slide := create_tween()
	slide.tween_interval(SLIDE_AT)
	slide.tween_callback(sfx.bind(SND_SCRAPE, shot, -6.0, 1.0))
	slide.tween_property(shot, "global_position", front, SLIDE_S).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_down_it(rig, shot, id)


## Every peer, when nobody found the water: the barkeep drinks it himself, untroubled.
func _keep_drinks(water: Node3D) -> void:
	var shot := _filled_cup(WATER_COLOR)
	shot.global_position = water.global_position
	water.visible = false  # he picks that one up
	_keep_x = water.position.x + SHOULDER - 0.08  # his right hand (-x) over it
	_down_it(_keep_rig, shot, NO_ID)


## The base's "+N" under each name, once the reveal has played.
func _show_points(points: Dictionary) -> void:
	super.on_points(points)


## Grab the shot, knock it back. Customers gag on the Malort and die of it; the barkeep's is water.
func _down_it(rig: Node, shot: Node3D, id: int) -> void:
	var hand := Node3D.new()
	add_child(hand)
	var seq := create_tween()
	seq.tween_interval(GRAB_AT)
	seq.tween_callback(func() -> void:
		hand.global_position = shot.global_position + Vector3(0, CUP_H + 0.01, 0)
		rig.reach("R", hand, 0.2)
		rig.lean(DRINK_LEAN if id != NO_ID else LEAN * 0.8, 0.2))
	seq.tween_interval(0.25)
	seq.tween_callback(func() -> void:
		grab_miss[id] = rig.palm("R").distance_to(hand.global_position)
		_carry.append([shot, rig, "R", Vector3(0, -CUP_H * 0.8, 0)])  # the rim in his fingers
		sfx(SND_CLINK, shot, -6.0))
	seq.tween_method(func(k: float) -> void:  # up to the mouth, straightening up
		var mouth: Vector3 = rig.follow("head").global_position + (-rig.model.global_basis.z) * 0.14 + Vector3.DOWN * 0.04
		hand.global_position = hand.global_position.lerp(mouth, k), 0.0, 1.0, SIP_AT - GRAB_AT - 0.25)
	seq.parallel().tween_callback(rig.lean.bind(0.0, SIP_AT - GRAB_AT - 0.25))
	seq.tween_callback(func() -> void:
		rig.nudge("head", Vector3(0, 0, 32), 0.2)
		sfx(SND_GULP, shot, -8.0, 0.7))
	seq.parallel().tween_property(shot, "rotation_degrees:x", -110.0, 0.25)
	seq.tween_interval(DROP_AT - SIP_AT - 0.25)
	if id == NO_ID:  # the barkeep: sets it down, nods, and lives
		seq.tween_callback(func() -> void:
			hand.global_position = shot.global_position + Vector3(0, -0.15, 0.15)
			rig.nudge("head", Vector3.ZERO, 0.3)
			shot.rotation_degrees.x = 0.0)
		seq.tween_interval(0.35)
		seq.tween_callback(func() -> void:
			_carry = _carry.filter(func(c): return c[0] != shot)
			rig.release("R", 0.3)
			_keep_x = 0.0
			sfx(SND_DOWN, shot, -6.0)
			rig.nudge("head", Vector3(0, 0, -14), 0.2)
			drank.emit(NO_ID, false))
		seq.tween_interval(0.3)
		seq.tween_callback(rig.nudge.bind("head", Vector3.ZERO, 0.3))
		return
	seq.tween_callback(func() -> void:
		_carry = _carry.filter(func(c): return c[0] != shot)
		var fall := create_tween()
		fall.tween_property(shot, "global_position:y", 0.03, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		fall.tween_callback(sfx.bind(SND_DOWN, shot, -4.0, 0.8))
		rig.release("R", 0.15)
		rig.nudge("head", Vector3(0, 0, -18), 0.15)
		rig.stagger(0.8)
		sfx(SND_COUGH, rig.model, -2.0)
		var puff := Node3D.new()
		add_child(puff)
		puff.global_position = rig.follow("head").global_position + (-rig.model.global_basis.z) * 0.12
		props.smoke_puff(puff, 26, SICK))
	seq.tween_interval(DIE_AT - DROP_AT)
	seq.tween_callback(func() -> void:
		_shot[id] = true  # no more pointing or cheering
		sfx(SND_COUGH, rig.model, 0.0, 0.8)
		rig.die_shot()
		sfx(SND_DEATH, rig.model, -3.0)
		get_tree().create_timer(0.45).timeout.connect(sfx.bind(SND_BODY_FALL, rig.model, -4.0, 1.0))
		drank.emit(id, true))


## A fresh shot cup, full, for serving.
func _filled_cup(color: Color) -> Node3D:
	var node := Node3D.new()
	add_child(node)
	var glaze := material(Color(0.07, 0.06, 0.06))
	glaze.roughness = 0.25
	_mesh(node, _cups[0].get_child(0).mesh, Vector3.ZERO, glaze)
	cylinder(node, CUP_R - 0.009, 0.004, Vector3(0, CUP_H - 0.018, 0), material(color, 1.0, 0.25))
	return node
