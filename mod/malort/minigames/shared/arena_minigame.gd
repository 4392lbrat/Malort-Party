extends "res://malort/minigames/shared/malort_minigame.gd"
## Shared base for Malort's arena minigames (Firewater, Bootlegging): players run around one arena, the host
## decides who dies, last one standing. The round flow and helpers come from malort_minigame.gd.
##
## Players are arena_player.gd bodies built on every peer (see that file for how movement syncs).
## Scoring, like the game's FIREARM FACTORY: +1 per kill, +1 for the last player standing.
## The host ends the round when one player (or none) is left (unless last_one_standing_wins() is
## false: Bootlegging), or the subclass calls finish_round().

const ArenaPlayer = preload("res://malort/minigames/shared/arena_player.gd")

## "No player" in ids: local ids include -1 (keyboard) and 0 (pad 0), so never use those.
const NOBODY := -1000000

## Collision layers.
const LAYER_WORLD := 1
const LAYER_PLAYERS := 2

var players: Dictionary = {}  # id -> ArenaPlayer (every peer)
var world: Node3D  # static geometry
var camera: Camera3D

## Test harness: id -> {"move": Vector2, "action": bool, ...} overrides that player's input.
var debug_inputs: Dictionary = {}

var _alive: Array = []  # host: ids still alive, in death order once they're not
var _scores: Dictionary = {}  # host: id -> points this round
var _last_buttons: Dictionary = {}  # "id:key" -> that button held last frame (edge detection)


func build_world() -> void:
	world = Node3D.new()
	world.name = "World"
	add_child(world)
	build_arena()
	var spawns := spawn_points(player_ids.size())
	var holder := Node3D.new()
	holder.name = "Players"
	add_child(holder)
	for i in player_ids.size():
		var id: int = player_ids[i]
		var p: CharacterBody3D = ArenaPlayer.new()
		var at: Vector3 = spawns[i % spawns.size()]
		p.setup(self, id, PlayerManager.player_presences[id], at, atan2(-at.x, -at.z))  # face the middle
		holder.add_child(p)
		players[id] = p
		_scores[id] = 0
	_alive = player_ids.duplicate()


## Every peer has built the arena by the time the host's round params arrive: start syncing.
## Subclasses that override this must call super.
func on_round_params() -> void:
	for id in players:
		players[id].start_sync()


func on_play_started() -> void:
	for id in players:
		players[id].active = true


func on_player_left(id: int) -> void:
	var p = players.get(id)
	if p:
		p.queue_free()
	players.erase(id)
	if multiplayer.is_server():
		_alive.erase(id)
		_scores.erase(id)
		_check_last_standing()


## Default time-up: everyone still alive survives (+1 each). Subclasses may do sudden death instead.
func on_time_up() -> void:
	end_with_survivors()


## Host: end the round now; everyone still alive survives (+1 each).
func end_with_survivors() -> void:
	if round_over:
		return
	for id in _alive:
		_scores[id] = int(_scores.get(id, 0)) + 1
		on_survivor(id)
	finish_round(_scores.duplicate())


# --- Virtuals for subclasses -----------------------------------------------------------------

## Every peer: build floor, walls and obstacles under `world` (use solid_box for collision).
func build_arena() -> void:
	pass


## Where players start, at least `count` of them.
func spawn_points(count: int) -> Array:
	var out: Array = []
	for i in count:
		var a: float = TAU * i / maxf(count, 1.0)
		out.append(Vector3(sin(a) * 3.0, 0.0, cos(a) * 3.0))
	return out


## Multiplier on a player's run speed (status effects).
func speed_factor(_id: int) -> float:
	return 1.0


## Host, after someone died: drinking events etc. cause is the subclass's word for it.
func on_killed(_id: int, _killer_id: int, _cause: String) -> void:
	pass


## Host: this player survived the round (+1), just before it's scored.
func on_survivor(_id: int) -> void:
	pass


## Every peer, after someone died (visuals).
func on_death_shown(_id: int, _cause: String) -> void:
	pass


## The round ends when one player is left, who scores +1. False: the subclass ends it itself.
func last_one_standing_wins() -> bool:
	return true


## Heights (see arena_player.gd): true gives players gravity, a hop, moving floors and a liquid.
func has_height() -> bool:
	return false


## Every peer: the top of the liquid (arenas with height).
func liquid_level() -> float:
	return -INF


## Authority peer: the hop button (action_2: right mouse, K, pad east) went down this frame.
func hop_pressed(id: int) -> bool:
	return button_pressed(id, "hop", "action_2")


## Authority peer: where a player swimming at `at` can climb out: {"node": Node3D, "local": Vector3,
## the point on it in its own space}, or {} if nothing is in reach.
func climb_target(_id: int, _at: Vector3) -> Dictionary:
	return {}


## Every peer: a player's net_state changed (arena_player GROUND, AIR, SWIM, CLIMB): splashes etc.
func on_state_shown(_id: int, _was: int, _now: int) -> void:
	pass


# --- Host API ----------------------------------------------------------------------------------

func is_alive(id: int) -> bool:
	var p = players.get(id)
	return p != null and p.alive


## Host: kill a player. killer_id is the player credited (NOBODY, or the victim, for no credit).
func kill(id: int, killer_id: int, cause: String) -> void:
	if not multiplayer.is_server() or round_over or not id in _alive:
		return
	_alive.erase(id)
	if killer_id != NOBODY and killer_id != id and _scores.has(killer_id):
		_scores[killer_id] += 1
	_kill_rpc.rpc(id, cause)
	on_killed(id, killer_id, cause)
	_check_last_standing()


func alive_ids() -> Array:
	return _alive.duplicate()


# --- Input (controlling peer) --------------------------------------------------------------------

## Movement for a player this peer controls: x = right, y = toward the camera (screen down).
func read_move(id: int) -> Vector2:
	if debug_inputs.has(id):
		return debug_inputs[id].get("move", Vector2.ZERO)
	var presence = PlayerManager.player_presences.get(id)
	if input_blocked(presence):
		return Vector2.ZERO
	return Vector2(DynamicInput.get_axis(presence.device_id, "left", "right"),
		DynamicInput.get_axis(presence.device_id, "up", "down"))


## The action button (action_1) went down this frame, for a player this peer controls.
func action_pressed(id: int) -> bool:
	return button_pressed(id, "action", "action_1")


## A button went down this frame, for a player this peer controls. key: its debug_inputs entry;
## input: the game's action (action_1: south face / left mouse / J, action_2: east face / right
## mouse / K).
func button_pressed(id: int, key: String, input: String) -> bool:
	var held := false
	if debug_inputs.has(id):
		held = debug_inputs[id].get(key, false)
	else:
		var presence = PlayerManager.player_presences.get(id)
		held = not input_blocked(presence) and DynamicInput.is_action_pressed(presence.device_id, input)
	var slot := "%d:%s" % [id, key]
	var was: bool = _last_buttons.get(slot, false)
	_last_buttons[slot] = held
	return held and not was


# --- World helpers -------------------------------------------------------------------------------

## A box players can't walk through.
func solid_box(parent: Node, size: Vector3, pos: Vector3, mat: Material) -> StaticBody3D:
	var body := blocker(parent, size, pos)
	box(body, size, Vector3.ZERO, mat)
	return body


## Collision only (dress it separately).
func blocker(parent: Node, size: Vector3, pos: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = LAYER_WORLD
	body.collision_mask = 0
	body.position = pos
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	parent.add_child(body)
	return body


func add_camera(from: Vector3, at: Vector3, fov: float = 50.0) -> void:
	camera = Camera3D.new()
	camera.fov = fov
	add_child(camera)
	camera.look_at_from_position(from, at)
	camera.current = true


# --- Internals -------------------------------------------------------------------------------

func _check_last_standing() -> void:
	if not multiplayer.is_server() or round_over or not playing:
		return
	if not last_one_standing_wins():
		return
	if _alive.size() > 1 or (_alive.size() == 1 and player_ids.size() < 2):
		return  # a lone player (others left) plays on until time is up
	for id in _alive:
		_scores[id] = int(_scores.get(id, 0)) + 1  # last one standing
		on_survivor(id)
	finish_round(_scores.duplicate())


func on_points(points: Dictionary) -> void:
	for id in points:
		var p = players.get(id)
		if p:
			p.set_status("+%d" % points[id])


@rpc("authority", "call_local", "reliable")
func _kill_rpc(id: int, cause: String) -> void:
	var p = players.get(id)
	if p:
		p.die()
	on_death_shown(id, cause)
