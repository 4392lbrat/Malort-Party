extends Minigame
## Shared base for every Malort minigame (bar games, arena games). It wires a code-built scene into
## the game's minigame flow, so subclasses only build their world and play.
##
## The .tscn is only a root node with a subclass script; everything else is built in code, on
## every peer, from PlayerManager.player_presences (sorted ids), so no MultiplayerSpawner is needed.
##
## One Minigame instance per round:
##   host initialize() -> _round_params_rpc(params) -> Round -> PlayerMarker -> Countdown -> Play
##   Play runs until the subclass calls finish_round(points); host time-up calls on_time_up().
## Drinking: the host emits malort_event(), which MinigameRules forwards to the drinking director.

signal malort_event(player_id: int, units: int, reason: String, give: bool)

const CHARACTER_SCENE := "res://minigames/exploding_collar_race/models/main character2/main character2.glb"
const CUSTOMIZATION_SCENE := "res://modules/character_customization/customization_assigner_instance.tscn"
const OVERLAY_SCENE := "res://modules/minigame/components/overlay/minigame_overlay.tscn"
const FONT := "res://fonts/whitrabt.ttf"
const STATE := "res://modules/state_machine/State.gd"
const STATE_MACHINE := "res://modules/state_machine/StateMachine.gd"
const ROUND_STATE := "res://minigames/shared/states/round_state.gd"
const COUNTDOWN_STATE := "res://minigames/shared/states/countdown_state.gd"
const PLAYER_MARKER_STATE := "res://minigames/shared/states/player_marker_state.gd"
const FINISH_STATE := "res://malort/minigames/shared/finish_state.gd"
const VIGNETTE_SHADER := "res://shaders/vignette.gdshader"
const POSTERIZE_SHADER := "res://shaders/posterization.gdshader"
const Rig = preload("res://malort/minigames/shared/rig.gd")
const Props = preload("res://malort/minigames/shared/props.gd")
const SetDressing = preload("res://malort/minigames/shared/set_dressing.gd")

## Our own sounds (CC0, see audio/CREDITS.md); the game's are used by their res:// paths.
const AUDIO := "res://malort/audio/"
const SFX_BUS := &"MINIGAME_SFX"  # the game mutes it when a round ends
const SFX_UNIT_SIZE := 12.0  # metres before a sound fades with distance (our cameras are 3-13 m away)

const SUIT_COLORS := {
	"red": Color(0.85, 0.25, 0.22), "blue": Color(0.3, 0.5, 0.9), "green": Color(0.35, 0.75, 0.35),
	"yellow": Color(0.95, 0.8, 0.25), "purple": Color(0.65, 0.4, 0.85),
}
## The game's character is about 4.4 units tall; our worlds are built at human scale (metres).
const CHARACTER_SCALE := 0.42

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


## Set by subclasses.
var play_seconds: float = 12.0
var results_seconds: float = 4.0
var ambience_sound: String = ""  # looped quietly from the round screen on
var ambience_db: float = -16.0

var player_ids: Array = []  # sorted, so every peer lays the world out the same way
var params: Dictionary = {}  # this round's parameters, chosen by the host
var playing: bool = false
var round_over: bool = false
var font: Font
var props: Node  # builds the bottles, glasses and matches (shared/props.gd)
var dressing: Node  # walls, floors, bar furniture and game props in the game's look (shared/set_dressing.gd)

var _countdown: Node
var _info_label: Label
var _deadline_ms: int = 0
var _time_up: bool = false


func _init() -> void:
	var sm := Node.new()
	sm.name = "StateMachine"
	sm.set_script(load(STATE_MACHINE))
	sm.initial_state = NodePath("Empty")
	add_child(sm)
	sm.owner = self
	for state_name in ["Empty", "Round", "PlayerMarker", "Countdown", "Play", "Finish"]:
		var state := Node.new()
		state.name = state_name
		state.set_script(load({"Round": ROUND_STATE, "PlayerMarker": PLAYER_MARKER_STATE, "Countdown": COUNTDOWN_STATE,
			"Finish": FINISH_STATE}.get(state_name, STATE)))
		sm.add_child(state)
		state.owner = self
	# The shared PlayerMarker state fades out the round screen's black background. It also marks and
	# names player nodes, but ours aren't players to it (names are always shown): give it none.
	var no_players := Node3D.new()
	no_players.name = "NoPlayerNodes"
	add_child(no_players)
	var marker: Node = sm.get_node("PlayerMarker")
	marker.players_node = no_players
	marker.show_player_names = false
	_countdown = sm.get_node("Countdown")
	var overlay: Node = load(OVERLAY_SCENE).instantiate()
	add_child(overlay)
	minigame_overlay = overlay


func _ready() -> void:
	super._ready()
	font = load(FONT)
	player_ids = PlayerManager.player_presences.keys()
	player_ids.sort()
	props = Props.new()
	props.name = "Props"
	add_child(props)
	dressing = SetDressing.new()
	dressing.name = "Dressing"
	dressing.props = props
	add_child(dressing)
	_build_common()
	build_world()
	if multiplayer.is_server():
		_countdown.countdown_started.connect(_on_countdown_started)
		_countdown.tick.connect(_on_countdown_tick)
		_countdown.expired.connect(_on_countdown_expired)
	if GameManager.local_game:
		await get_tree().create_timer(1.0).timeout
		minigame_ready.emit(1)


func all_players_loaded() -> void:
	super.all_players_loaded()
	if multiplayer.is_server():
		is_all_player_loaded = true
		minigame_ready.emit(multiplayer.get_unique_id())


func initialize(_round_number: int, _total_rounds: int, _scores: Dictionary = {}) -> void:
	super.initialize(_round_number, _total_rounds, _scores)
	_round_params_rpc.rpc(make_round_params(_round_number, _total_rounds), _round_number)
	state_machine.transition_to_rpc.rpc(&"Round", {"round": _round_number, "total": _total_rounds})


## Called on every peer by the shared Round state.
func fade_in_ambience() -> void:
	if ambience_sound != "":
		var player := sfx_loop(ambience_sound, null, -50.0)
		create_tween().tween_property(player, "volume_db", ambience_db, 3.0)


func cleanup() -> void:
	if is_multiplayer_authority():
		queue_free()


func player_disconnected(network_id: int) -> void:
	super.player_disconnected(network_id)
	player_ids.erase(network_id)
	on_player_left(network_id)


func _on_countdown_expired() -> void:
	super._on_countdown_expired()
	_start_play_rpc.rpc()


# --- Virtuals for subclasses -----------------------------------------------------------------

## Every peer, in _ready: build the scene (world, players, camera) for player_ids.
func build_world() -> void:
	pass


## Host: this round's parameters, sent to every peer before the round starts.
func make_round_params(_round_number: int, _total_rounds: int) -> Dictionary:
	return {}


## Every peer, once the host's params arrive.
func on_round_params() -> void:
	pass


## Every peer, when the countdown ends.
func on_play_started() -> void:
	pass


## Every peer, every frame while playing.
func update_play(_delta: float) -> void:
	pass


## Host, once, when play_seconds have passed.
func on_time_up() -> void:
	pass


## Every peer: a player disconnected (already removed from player_ids).
func on_player_left(_id: int) -> void:
	pass


# --- Round end -------------------------------------------------------------------------------

## Host: score the round, show it for results_seconds, then finish. Call once.
func finish_round(points: Dictionary) -> void:
	if round_over:
		return
	round_over = true
	player_scores_finalized.emit(points)
	_points_rpc.rpc(points)
	await get_tree().create_timer(results_seconds).timeout
	set_minigame_sfx_linear_volume_rpc.rpc(0.0)
	state_machine.transition_to_rpc.rpc(&"Finish")
	set_effects_visibility_rpc.rpc(false)


## Every peer: the round's points, for subclasses to display.
func on_points(_points: Dictionary) -> void:
	pass


# --- Helpers for subclasses ----------------------------------------------------------------

func controls(id: int) -> bool:
	return GameManager.local_game or id == multiplayer.get_unique_id()


## True when this peer shouldn't read a player's input (paused, unfocused, controller gone).
func input_blocked(presence) -> bool:
	if presence == null or PauseMenu.active or not GameManager.game_focused:
		return true
	return GameManager.local_game and not presence.local_controller_connected


func suit_color(presence) -> Color:
	var c = presence.customization if presence else null
	return SUIT_COLORS.get(c[2] if c and c.size() > 2 else "", Color(0.85, 0.85, 0.85))


func player_name(id: int) -> String:
	var presence = PlayerManager.player_presences.get(id)
	return String(presence.network_name).to_upper() if presence else "?"


func set_info(text: String) -> void:
	_info_label.text = text


func material(color: Color, alpha: float = 1.0, emission: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color, alpha)
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = emission
	return m


func box(parent: Node, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _mesh(parent, mesh, pos, mat)


func cylinder(parent: Node, radius: float, height: float, pos: Vector3, mat: Material, top_radius: float = -1.0) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = radius
	mesh.top_radius = radius if top_radius < 0.0 else top_radius
	mesh.height = height
	mesh.radial_segments = 24
	return _mesh(parent, mesh, pos, mat)


func label(parent: Node, text: String, pos: Vector3, pixel_size: float = 0.003, color: Color = Color.WHITE) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = font
	l.font_size = 48
	l.pixel_size = pixel_size
	l.modulate = color
	l.outline_size = 12
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.position = pos
	parent.add_child(l)
	return l


## The game's character in the player's cosmetics, playing its idle loop. yaw 0 faces +Z (the camera).
## Its "Rig" child (rig.gd, see rig_of) animates it.
func character(parent: Node, presence, pos: Vector3, yaw_degrees: float = 0.0) -> Node3D:
	var model: Node3D = load(CHARACTER_SCENE).instantiate()
	var skeleton: Node = model.get_node("Armature/Skeleton3D")
	var assigner: Node = load(CUSTOMIZATION_SCENE).instantiate()
	assigner.character_mesh = skeleton.get_node("character mesh")
	skeleton.add_child(assigner)
	model.position = pos
	model.scale = Vector3.ONE * CHARACTER_SCALE
	model.rotation_degrees.y = yaw_degrees + 180.0  # the model itself faces -Z
	parent.add_child(model)
	var c = presence.customization if presence else null
	if c and c.size() >= 3:
		assigner.assign_hat(c[0])
		assigner.assign_glasses(c[1])
		assigner.assign_suit_color(c[2])
	var rig: Node = Rig.new()
	rig.name = "Rig"
	model.add_child(rig)
	rig.setup(model)
	return model


func rig_of(model: Node3D) -> Node:
	return model.get_node("Rig")


## Every peer: a one-shot sound. sound: a path, or an Array of paths (one at random). at: a Node3D
## (the sound follows it), a world position, or null (not positional).
func sfx(sound, at = null, volume_db: float = 0.0, pitch: float = 1.0) -> Node:
	var player := _sound_player(sound, at, volume_db, pitch * randf_range(0.95, 1.05))
	player.finished.connect(player.queue_free)
	player.play()
	return player


## Every peer: a sound that loops until stop_sound() (or its parent goes). Same arguments as sfx().
func sfx_loop(sound, at = null, volume_db: float = 0.0, pitch: float = 1.0) -> Node:
	var player := _sound_player(sound, at, volume_db, pitch)
	if player.stream is AudioStreamOggVorbis:
		player.stream.loop = true  # we only loop our own files, so changing the shared resource is fine
	player.play()
	return player


## Fade a sound out and free it. Safe on one that's already gone.
func stop_sound(player: Node, seconds: float = 0.15) -> void:
	if not is_instance_valid(player) or player.is_queued_for_deletion():
		return
	var tween := player.create_tween()
	tween.tween_property(player, "volume_db", -50.0, maxf(seconds, 0.01))
	tween.tween_callback(player.queue_free)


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


# --- Internals -------------------------------------------------------------------------------

func _sound_player(sound, at, volume_db: float, pitch: float) -> Node:
	var path: String = sound.pick_random() if sound is Array else sound
	var player: Node
	if at == null:
		player = AudioStreamPlayer.new()
		add_child(player)
	else:
		player = AudioStreamPlayer3D.new()
		player.unit_size = SFX_UNIT_SIZE
		if at is Node3D:
			at.add_child(player)
		else:
			add_child(player)  # the minigame root isn't a Node3D, so this position is a world position
			player.position = at
	player.stream = load(path)
	player.bus = SFX_BUS
	player.volume_db = volume_db
	player.pitch_scale = pitch
	return player


func _mesh(parent: Node, mesh: Mesh, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _build_common() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.015, 0.01)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.45, 0.38, 0.3)
	env.ambient_light_energy = 0.6
	env.ssao_enabled = true
	env.ssao_intensity = 2.5
	env.glow_enabled = true  # neon signs and bulbs bloom
	env.glow_intensity = 0.7
	env.glow_hdr_threshold = 1.0
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.2
	env.adjustment_saturation = 0.8
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)

	# The game's post-processing look: vignette + posterization over the whole screen.
	var post := Control.new()
	post.name = "PostProcessing"
	post.set_anchors_preset(Control.PRESET_FULL_RECT)
	post.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(post)
	var shaders := [
		[VIGNETTE_SHADER, {"radius": 0.906, "softness": 0.38, "intensity": 1.934, "contrast": 1.572, "vignette_color": Color.BLACK}],
		[POSTERIZE_SHADER, {"SCREEN_WIDTH": 320.0, "RED_COMPONENT": 7.785, "GREEN_COMPONENT": 11.0, "BLUE_COMPONENT": 11.0}],
	]
	for entry in shaders:
		var copy := BackBufferCopy.new()
		copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
		post.add_child(copy)
		var rect := ColorRect.new()
		# Under a BackBufferCopy (not a Control) anchors have nothing to fill: size it like the game
		# does, a little past the 960x540 viewport (the window stretches it).
		rect.position = Vector2(-10, -7)
		rect.size = Vector2(978, 555)
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var mat := ShaderMaterial.new()
		mat.shader = load(entry[0])
		for key in entry[1]:
			mat.set_shader_parameter(key, entry[1][key])
		rect.material = mat
		copy.add_child(rect)

	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_info_label = Label.new()
	_info_label.add_theme_font_override("font", load(FONT))
	_info_label.add_theme_font_size_override("font_size", 28)
	_info_label.add_theme_constant_override("outline_size", 8)
	_info_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info_label.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_info_label.offset_top = 24
	layer.add_child(_info_label)


func _process(delta: float) -> void:
	if not playing:
		return
	update_play(delta)
	if multiplayer.is_server() and not _time_up and Time.get_ticks_msec() > _deadline_ms:
		_time_up = true
		on_time_up()


# --- RPCs ------------------------------------------------------------------------------------

@rpc("authority", "call_local", "reliable")
func _round_params_rpc(p: Dictionary, round_index: int) -> void:
	round_number = round_index  # only the host gets initialize(); clients learn the round here
	params = p
	on_round_params()


@rpc("authority", "call_local", "reliable")
func _start_play_rpc() -> void:
	if playing or round_over:
		return  # the countdown can expire twice (seen with one player left online)
	state_machine.transition_to(&"Play")
	playing = true
	_deadline_ms = Time.get_ticks_msec() + int(play_seconds * 1000.0)
	on_play_started()


@rpc("authority", "call_local", "reliable")
func _points_rpc(points: Dictionary) -> void:
	playing = false
	on_points(points)
