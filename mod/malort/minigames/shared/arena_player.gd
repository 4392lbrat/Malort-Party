extends CharacterBody3D
## A player in an arena minigame: the game's character, moved by its own peer (like the game's
## arena players) and mirrored to the others by a MultiplayerSynchronizer built in code (start_sync).
## Each peer builds the same node (named Player<id>) under the same path, so no spawner is needed.
##
## The authority (the player's peer online, the host in local play) reads input and moves; it
## writes net_position/net_facing/net_moving, which the synchronizer sends to the other peers,
## where the body eases toward them. Gameplay outcomes (hits, deaths) are decided by the host.

const RUN_ANIM := "running"
const IDLE_ANIM := "standing idle"
const BLEND := 0.15
const REMOTE_SMOOTHING := 18.0
const RUN_ANIM_SPEED := 4.2  # the running cycle matches about this ground speed (m/s)
const STEP_SECONDS := 0.4  # between footsteps at full speed (the cycle is 0.8 s, two steps)
const KNOCK_DECAY := 12.0  # m/s², how fast a knockback eases off (6 m/s carries 1.5 m)
const KNOCK_CONTROL := 3.0  # above this knockback speed (m/s) the player can't steer at all
const SND_STEPS := ["res://audio/sfx/footstep_floor1.ogg", "res://audio/sfx/footstep_floor2.ogg",
	"res://audio/sfx/footstep_floor3.ogg", "res://audio/sfx/footstep_floor4.ogg",
	"res://audio/sfx/footstep_floor5.ogg", "res://audio/sfx/footstep_floor6.ogg"]
const SND_DEATH := ["res://audio/unique/dvd roomba/dvd roomba player death1.ogg",
	"res://audio/unique/dvd roomba/dvd roomba player death2.ogg"]
const SND_FALL := "res://audio/sfx/manufacture_gun_corpse_falling_over.ogg"

var id: int = 0
var arena: Node  # the arena minigame
var speed: float = 4.2
var active: bool = false  # may move (set by the arena at play start)
var alive: bool = true
var model: Node3D
var pivot: Node3D  # rotates to face the movement direction
var rig: Node  # rig.gd: animations, hands
var run_anim: String = RUN_ANIM  # the arena may swap it (an injured run)

var _step_left: float = 0.0
var knock_velocity := Vector3.ZERO  # authority: a push, easing off

## Synced from the authority to everyone else.
var net_position: Vector3
var net_facing: float = 0.0
var net_moving: bool = false

var _name_label: Label3D


## Build the player. Call before adding to the tree; the same on every peer.
func setup(arena_minigame: Node, player_id: int, presence, at: Vector3, facing: float) -> void:
	arena = arena_minigame
	id = player_id
	name = "Player%d" % player_id
	position = at
	net_position = at
	net_facing = facing
	collision_layer = 2  # players
	collision_mask = 1  # the world (players pass through each other: no fights over sync)

	var shape := CapsuleShape3D.new()
	shape.radius = 0.28
	shape.height = 1.8
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position.y = 0.9
	add_child(col)

	pivot = Node3D.new()
	pivot.name = "Pivot"
	pivot.rotation.y = facing
	add_child(pivot)
	model = arena.character(pivot, presence, Vector3.ZERO, 0.0)
	rig = arena.rig_of(model)
	_name_label = arena.label(self, arena.player_name(player_id), Vector3(0, 2.2, 0), 0.007, arena.suit_color(presence))
	# Online each player moves themselves; in local play the host (this machine) moves everyone.
	set_multiplayer_authority(1 if GameManager.local_game else player_id, true)


## Start sending this player's movement. Every peer calls it once all of them have built the arena
## (when the round params arrive): a synchronizer that starts earlier can reach a peer that hasn't
## built this node yet, and then Godot never resolves its path there, so it never syncs.
func start_sync() -> void:
	if has_node("Sync"):
		return
	var config := SceneReplicationConfig.new()
	for prop in [":net_position", ":net_facing", ":net_moving"]:
		var path := NodePath(prop)
		config.add_property(path)
		config.property_set_replication_mode(path, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	var sync := MultiplayerSynchronizer.new()
	sync.name = "Sync"
	sync.replication_config = config
	add_child(sync)
	sync.set_multiplayer_authority(get_multiplayer_authority())


func _physics_process(delta: float) -> void:
	if not alive:
		return
	if is_multiplayer_authority():
		var move: Vector2 = arena.read_move(id) if active else Vector2.ZERO
		var dir := Vector3(move.x, 0.0, move.y)
		if dir.length() > 1.0:
			dir = dir.normalized()
		var factor: float = arena.speed_factor(id)
		var control := 1.0 - clampf(knock_velocity.length() / KNOCK_CONTROL, 0.0, 1.0)
		velocity.x = dir.x * speed * factor * control + knock_velocity.x
		velocity.z = dir.z * speed * factor * control + knock_velocity.z
		velocity.y = 0.0
		move_and_slide()
		position.y = 0.0
		knock_velocity = knock_velocity.move_toward(Vector3.ZERO, KNOCK_DECAY * delta)
		net_moving = dir.length() > 0.15 and factor > 0.0
		if net_moving:
			net_facing = rotate_toward(net_facing, atan2(dir.x, dir.z), delta * 12.0)
		net_position = position
	else:
		position = position.lerp(net_position, clampf(delta * REMOTE_SMOOTHING, 0.0, 1.0))
	pivot.rotation.y = rotate_toward(pivot.rotation.y, net_facing, delta * 14.0)
	_animate(delta)


func _animate(delta: float) -> void:
	var pace: float = speed * arena.speed_factor(id) / RUN_ANIM_SPEED
	rig.set_base(run_anim if net_moving else IDLE_ANIM, pace if net_moving else 1.0, BLEND)
	if not net_moving:
		_step_left = 0.0
		return
	_step_left -= delta * pace
	if _step_left <= 0.0:
		_step_left = STEP_SECONDS
		arena.sfx(SND_STEPS, self, -12.0)


## Authority only: shove this player (a velocity that eases off; they can't steer while it's strong).
func knock(v: Vector3) -> void:
	knock_velocity = Vector3(v.x, 0.0, v.z)


## Every peer, when the host says this player died.
func die() -> void:
	if not alive:
		return
	alive = false
	active = false
	collision_layer = 0
	rig.release()
	rig.action("die_running" if net_moving else "die_standing", 1.0, 0.1, 0.0, true)
	net_moving = false
	arena.sfx(SND_DEATH, self, -4.0)
	get_tree().create_timer(0.35).timeout.connect(_fall_sound)
	_name_label.modulate.a = 0.35


func _fall_sound() -> void:
	arena.sfx(SND_FALL, self, -6.0)


## Text under the player's name (status, "+1"...).
func set_status(text: String) -> void:
	_name_label.text = arena.player_name(id) + ("\n" + text if text != "" else "")
