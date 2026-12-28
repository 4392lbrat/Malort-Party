extends Minigame
## Shared base for Malort's bar minigames (Steady Pour, Slide the Glass): one station per player
## behind a bar, one button, one attempt per round, ranked by how close each player gets.
##
## The .tscn is only a root node with a subclass script; everything else is built in code, on
## every peer, from PlayerManager.player_presences (sorted ids), so no MultiplayerSpawner is needed.
##
## One Minigame instance per round:
##   host initialize() -> _round_params_rpc(params) -> Round -> PlayerMarker -> Countdown -> Play
##   The peer that controls a player (all of them in local play, your own online) simulates it in
##   update_player(), streams a live value to the others (unreliable) and submit()s the attempt.
##   The host evaluates each attempt, shows it everywhere (_show_result_rpc), and when everyone is
##   in (or time is up) scores the round, shows the points and moves to Finish.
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
const Ranking = preload("res://malort/minigames/shared/ranking.gd")

const SUIT_COLORS := {
	"red": Color(0.85, 0.25, 0.22), "blue": Color(0.3, 0.5, 0.9), "green": Color(0.35, 0.75, 0.35),
	"yellow": Color(0.95, 0.8, 0.25), "purple": Color(0.65, 0.4, 0.85),
}
## The game's character is about 4.4 units tall; our bars are built at human scale (metres).
const CHARACTER_SCALE := 0.42
const LIVE_INTERVAL_MS := 50
const TIME_UP_GRACE := 2.0

## Set by subclasses.
var play_seconds: float = 12.0
var results_seconds: float = 4.0

var player_ids: Array = []  # sorted, so every peer lays stations out the same way
var params: Dictionary = {}  # this round's parameters, chosen by the host
var playing: bool = false
var font: Font
var stations: Node3D

## Test harness: id -> bool overrides the button (see debug/minigame_test.gd).
var debug_inputs: Dictionary = {}

var _countdown: Node
var _info_label: Label
var _station_labels: Dictionary = {}  # id -> Label3D
var _done: Dictionary = {}  # id -> true once that player's attempt is over (every peer)
var _results: Dictionary = {}  # host: id -> evaluated result
var _round_over: bool = false
var _deadline_ms: int = 0
var _time_up: bool = false
var _last_button: Dictionary = {}
var _last_stream_ms: Dictionary = {}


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
	_build_common()
	build_scene()
	stations = Node3D.new()
	stations.name = "Stations"
	add_child(stations)
	for i in player_ids.size():
		build_station(i, player_ids[i], PlayerManager.player_presences[player_ids[i]])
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


func fade_in_ambience() -> void:
	pass  # called by the shared Round state; we have no ambience tracks


func cleanup() -> void:
	if is_multiplayer_authority():
		queue_free()


func player_disconnected(network_id: int) -> void:
	super.player_disconnected(network_id)
	player_ids.erase(network_id)
	var node := stations.get_node_or_null("Station%d" % network_id) if stations else null
	if node:
		node.queue_free()
	if multiplayer.is_server() and playing and not _round_over and _results.size() >= player_ids.size():
		_end_round()


func _on_countdown_expired() -> void:
	super._on_countdown_expired()
	_start_play_rpc.rpc()


# --- Virtuals for subclasses -----------------------------------------------------------------

func build_scene() -> void:
	pass


func build_station(_index: int, _id: int, _presence) -> void:
	pass


func make_round_params(_round_number: int, _total_rounds: int) -> Dictionary:
	return {}


## Every peer, once the host's params arrive.
func on_round_params() -> void:
	pass


func on_play_started() -> void:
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

func controls(id: int) -> bool:
	return GameManager.local_game or id == multiplayer.get_unique_id()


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


func suit_color(presence) -> Color:
	var c = presence.customization if presence else null
	return SUIT_COLORS.get(c[2] if c and c.size() > 2 else "", Color(0.85, 0.85, 0.85))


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
	var anim: AnimationPlayer = model.get_node_or_null("AnimationPlayer")
	if anim and anim.has_animation("standing idle"):
		anim.animation_finished.connect(func(_n) -> void: anim.play("standing idle"))
		anim.play("standing idle")
		anim.seek(randf() * anim.current_animation_length)
	return model


## A per-station text (name, then result) floating at pos.
func station_label(parent: Node, id: int, presence, pos: Vector3) -> Label3D:
	var l := label(parent, String(presence.network_name).to_upper() if presence else "?", pos, 0.003, suit_color(presence))
	_station_labels[id] = l
	return l


func set_station_text(id: int, text: String) -> void:
	var l: Label3D = _station_labels.get(id)
	if l:
		var presence = PlayerManager.player_presences.get(id)
		l.text = "%s\n%s" % [String(presence.network_name).to_upper() if presence else "?", text]


# --- Internals -------------------------------------------------------------------------------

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
		rect.set_anchors_preset(Control.PRESET_FULL_RECT)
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
	for id in player_ids:
		if not _done.has(id) and controls(id):
			update_player(id, _button(id), delta)
	if multiplayer.is_server() and not _time_up and Time.get_ticks_msec() > _deadline_ms:
		_on_time_up()


## The player's button, holding its last state while paused or unfocused (so that isn't a release).
func _button(id: int) -> bool:
	if debug_inputs.has(id):
		return debug_inputs[id]
	var presence = PlayerManager.player_presences.get(id)
	if presence == null or PauseMenu.active or not GameManager.game_focused:
		return _last_button.get(id, false)
	if GameManager.local_game and not presence.local_controller_connected:
		return _last_button.get(id, false)
	var pressed := DynamicInput.is_action_pressed(presence.device_id, "action_1")
	_last_button[id] = pressed
	return pressed


func _on_time_up() -> void:
	_time_up = true
	_time_up_rpc.rpc()
	await get_tree().create_timer(TIME_UP_GRACE).timeout
	_end_round()


func _receive(id: int, raw: Dictionary, sender: int) -> void:
	if _round_over or _results.has(id) or not id in player_ids:
		return
	if not GameManager.local_game and sender != id:
		return  # online, players only submit for themselves
	var result := evaluate_result(id, raw)
	_results[id] = result
	_show_result_rpc.rpc(id, result)
	if _results.size() >= player_ids.size():
		_end_round()


func _end_round() -> void:
	if _round_over:
		return
	_round_over = true
	for id in player_ids:
		if not _results.has(id):
			_results[id] = {"error": INF, "bust": true, "text": "TOO SLOW"}
			_show_result_rpc.rpc(id, _results[id])
	var points := Ranking.score(_results)
	for id in _results:
		for ev in result_events(id, _results[id]):
			malort_event.emit(id, ev[0], ev[1], ev[2])
	player_scores_finalized.emit(points)
	_points_rpc.rpc(points)
	await get_tree().create_timer(results_seconds).timeout
	set_minigame_sfx_linear_volume_rpc.rpc(0.0)
	state_machine.transition_to_rpc.rpc(&"Finish")
	set_effects_visibility_rpc.rpc(false)


# --- RPCs ------------------------------------------------------------------------------------

@rpc("authority", "call_local", "reliable")
func _round_params_rpc(p: Dictionary, round_index: int) -> void:
	round_number = round_index  # only the host gets initialize(); clients learn the round here
	params = p
	on_round_params()


@rpc("authority", "call_local", "reliable")
func _start_play_rpc() -> void:
	if playing or _round_over:
		return  # the countdown can expire twice (seen with one player left online)
	state_machine.transition_to(&"Play")
	playing = true
	_deadline_ms = Time.get_ticks_msec() + int(play_seconds * 1000.0)
	on_play_started()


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


@rpc("authority", "call_local", "reliable")
func _points_rpc(points: Dictionary) -> void:
	playing = false
	for id in points:
		var l: Label3D = _station_labels.get(id)
		if l:
			l.text += "\n+%d" % points[id]
