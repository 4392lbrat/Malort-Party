extends Node
## Animates one game character built by malort_minigame.character() (it's the model's "Rig" child).
## Purely cosmetic: every peer drives its own copy from state it already has, so nothing here syncs.
##   set_base()   the loop to play when nothing else is (idle, running)
##   action()     a one-shot borrowed from the game's other minigames (flinch, death)
##   reach()      put a hand on something (two-bone IK with a hinged elbow: arm_ik.gd)
##   palm(), follow()  where a hand or bone really is (IK and nudges included): carry things in the
##                palm, so they stay in the hand even when the target is out of reach
##   throw(), shove_windup(), shove(), brace(), cheer(), facepalm(), hands_up(), shake_head(),
##   lean(): moves built from the above
##   nudge() / pose()  extra bone rotations on top, eased or set every frame
##
## Skeleton space on this character: +X forward, +Y up, +Z the character's right; about 4.4 units
## tall with the hips at the origin. Arms are short: a hand reaches ~0.5 m from the shoulder.

const BoneNudge = preload("res://malort/minigames/shared/bone_nudge.gd")
const ArmIK = preload("res://malort/minigames/shared/arm_ik.gd")

const DUCK_GLB := "res://minigames/duck_hunt/models/anim_duck animations2/anim_duck animations2.glb"
## Borrowed animations (they target Armature/Skeleton3D, like our character): name -> an Animation
## resource path, or [scene path, animation name inside it].
const BORROWED := {
	"flinch": [DUCK_GLB, "hit impact"],
	"run_hurt": "res://minigames/duck_hunt/animations/duck animations/running_injured.res",
	"die_standing": "res://minigames/chisel_gauntlet_multiplayer/animations/death shot1.res",
	"die_running": "res://minigames/duck_hunt/animations/duck animations/running_injured_death.res",
	"falling": "res://minigames/disco_dodge/animations/falling.res",
}
const LIBRARY := "malort"
const BLEND := 0.2
## Where elbows point while a hand is placed by IK (skeleton space): down, back and out.
const ELBOWS := {"R": Vector3(-0.6, -1.0, 0.7), "L": Vector3(-0.6, -1.0, -0.7)}

static var _borrowed_cache: Dictionary = {}  # name -> Animation

var model: Node3D
var anim: AnimationPlayer
var skeleton: Skeleton3D

var _base := "standing idle"
var _base_speed := 1.0
var _action := ""  # the one-shot playing, or ""
var _action_token := 0
var _action_timed := false  # the action ends on a timer, not at its end
var _final := false  # a pose that stays for good (death)
var _model_y := 0.0
var _nudge: SkeletonModifier3D
var _nudge_tweens: Dictionary = {}  # bone index -> Tween
var _ik: Dictionary = {}  # side ("L"/"R") -> ArmIK
var _ik_goal: Dictionary = {}  # side -> [Node3D or Vector3, in skeleton space?]
var _ik_tweens: Dictionary = {}
var _ik_shift: Dictionary = {}  # side -> [from (skeleton space), start msec, seconds]: a placed hand moving on
var _follows: Dictionary = {}  # bone name -> BoneAttachment3D
var _reaction_token := 0


func setup(character_model: Node3D) -> void:
	model = character_model
	_model_y = model.position.y
	anim = model.get_node_or_null("AnimationPlayer")
	skeleton = model.get_node("Armature/Skeleton3D")
	_nudge = BoneNudge.new()
	_nudge.name = "Nudge"
	skeleton.add_child(_nudge)  # before any IK, so hands still land where they aim
	if anim and anim.has_animation(_base):
		anim.animation_finished.connect(_on_finished)
		anim.play(_base)
		anim.seek(randf() * anim.current_animation_length)


# --- Animations ------------------------------------------------------------------------------

## The loop to play whenever no action is. Cheap to call every frame.
func set_base(anim_name: String, speed: float = 1.0, blend: float = BLEND) -> void:
	if anim == null:
		return
	var resolved := _resolve(anim_name)
	_base_speed = speed
	if _final or _action != "":
		_base = resolved
		return
	if resolved != _base or anim.assigned_animation != resolved:
		_base = resolved
		anim.play(_base, blend)
	anim.speed_scale = speed


## Play a one-shot, then go back to the base loop. hold > 0: go back after that many seconds instead
## (for single-pose animations). stay: keep its last frame for good (deaths).
func action(anim_name: String, speed: float = 1.0, blend: float = 0.1, hold: float = 0.0, stay: bool = false) -> void:
	if anim == null or _final:
		return
	_action = _resolve(anim_name)
	_action_token += 1
	_action_timed = hold > 0.0
	_final = stay
	anim.play(_action, blend)
	anim.speed_scale = speed
	if _action_timed and not stay:
		get_tree().create_timer(hold).timeout.connect(_end_action.bind(_action_token))


## True while an action plays (a throw...), so callers don't cut it off.
func busy() -> bool:
	return _action != ""


func _end_action(token: int) -> void:
	if token == _action_token and not _final:
		_action = ""
		anim.play(_base, BLEND)
		anim.speed_scale = _base_speed


func _on_finished(anim_name: StringName) -> void:
	if _final:
		return
	if anim_name == _action:
		if not _action_timed:
			_end_action(_action_token)
	elif anim_name == _base and _action == "":
		anim.play(_base)  # the game's own loops aren't marked as loops


func _resolve(anim_name: String) -> String:
	if anim.has_animation(anim_name):
		return anim_name
	var key := LIBRARY + "/" + anim_name
	if not anim.has_animation(key):
		if not anim.has_animation_library(LIBRARY):
			anim.add_animation_library(LIBRARY, AnimationLibrary.new())
		anim.get_animation_library(LIBRARY).add_animation(anim_name, borrowed(anim_name))
	return key


static func borrowed(anim_name: String) -> Animation:
	if not _borrowed_cache.has(anim_name):
		var source = BORROWED[anim_name]
		if source is String:
			_borrowed_cache[anim_name] = load(source)
		else:
			var scene: Node = load(source[0]).instantiate()
			var player: AnimationPlayer = scene.find_child("AnimationPlayer", true, false)
			_borrowed_cache[anim_name] = player.get_animation(source[1])
			scene.free()
	return _borrowed_cache[anim_name]


# --- Hands -----------------------------------------------------------------------------------

## A node that follows a hand, for holding things. Children are scaled with the character: give
## them scale 1 / the model's scale to keep their size.
func hand(side: String = "R") -> Node3D:
	return follow("hand." + side)


## A node that follows a bone in its final pose (nudges and IK included), one frame behind. Make it
## a frame before reading it.
func follow(bone_name: String) -> Node3D:
	if not _follows.has(bone_name):
		var attach := BoneAttachment3D.new()
		attach.bone_name = bone_name
		skeleton.add_child(attach)
		_follows[bone_name] = attach
	return _follows[bone_name]


## Where a hand's palm really is (world space, one frame behind): carry things here so they stay in
## the hand even when its goal is out of reach.
func palm(side: String) -> Vector3:
	return hand(side).global_transform * Vector3(0, ArmIK.PALM, 0)


## How far a placed hand fell short of its goal (out of reach), in metres (0 while it isn't fully
## placed or is still moving on): for tests.
func miss(side: String) -> float:
	if not _ik_goal.has(side) or _ik[side].influence < 0.99 or _ik_shift.has(side):
		return 0.0
	return _ik[side].short * skeleton.global_transform.basis.get_scale().x


## Put a hand on target (a Node3D to follow, or a world point) over `seconds` (a hand already placed
## moves on to it over that time, not in a jump). elbow: the way the elbow points, in skeleton space
## (+X forward, +Y up, +Z the character's right).
func reach(side: String, target, seconds: float = 0.15, elbow: Vector3 = Vector3.INF) -> void:
	_reach(side, [target, false], seconds, elbow)


## Let go: the hand goes back to the animation.
func release(side: String = "", seconds: float = 0.25) -> void:
	for s in (["L", "R"] if side == "" else [side]):
		if _ik.has(s):
			_ik_weight(s, 0.0, seconds)


func _reach(side: String, goal: Array, seconds: float, elbow: Vector3) -> void:
	var ik := _get_ik(side)
	if ik.influence > 0.0 and _ik_goal.has(side):
		_ik_shift[side] = [ik.target, Time.get_ticks_msec(), maxf(seconds, 0.01)]
	ik.pole = ELBOWS[side] if elbow == Vector3.INF else elbow
	_ik_goal[side] = goal
	_update_target(side)
	_ik_weight(side, 1.0, seconds)


func _get_ik(side: String) -> ArmIK:
	if not _ik.has(side):
		var ik := ArmIK.new()
		ik.name = "IK" + side
		ik.influence = 0.0
		skeleton.add_child(ik)  # after the nudges, so hands still land where they aim
		ik.setup(side)
		_ik[side] = ik
	return _ik[side]


func _ik_weight(side: String, weight: float, seconds: float) -> void:
	var ik: ArmIK = _ik[side]
	if _ik_tweens.has(side):
		_ik_tweens[side].kill()
	var tween := create_tween()
	tween.tween_property(ik, "influence", weight, maxf(seconds, 0.01)).set_trans(Tween.TRANS_SINE)
	_ik_tweens[side] = tween
	if weight <= 0.0:
		_ik_shift.erase(side)
		tween.tween_callback(_ik_goal.erase.bind(side))


## Moves the IK target to the goal: a node, a world point, or a point in skeleton space.
func _update_target(side: String) -> void:
	var goal: Array = _ik_goal[side]
	var to: Vector3
	if goal[1]:
		to = goal[0]
	else:
		var world: Vector3
		if goal[0] is Node3D:
			if not is_instance_valid(goal[0]):
				return
			world = goal[0].global_position
		else:
			world = goal[0]
		to = skeleton.global_transform.affine_inverse() * world
	if _ik_shift.has(side):
		var shift: Array = _ik_shift[side]
		var k: float = (Time.get_ticks_msec() - int(shift[1])) / 1000.0 / float(shift[2])
		if k >= 1.0:
			_ik_shift.erase(side)
		else:
			to = (shift[0] as Vector3).lerp(to, k * k * (3.0 - 2.0 * k))
	_ik[side].target = to


func _process(_delta: float) -> void:
	for side in _ik_goal:
		_update_target(side)


# --- Reactions -------------------------------------------------------------------------------

## Both arms up. seconds <= 0: keep them up until release().
func hands_up(seconds: float = 0.0) -> void:
	_reaction_token += 1
	for side in ["L", "R"]:
		var z := 0.75 if side == "R" else -0.75
		_reach(side, [Vector3(0.35, 3.05, z), true], 0.18, Vector3(0.0, -0.3, z * 1.3))
	if seconds > 0.0:
		get_tree().create_timer(seconds).timeout.connect(_end_reaction.bind(_reaction_token))


## An overhand throw with the right arm: wind up behind the head, snap forward, let go.
func throw() -> void:
	_reaction_token += 1
	_reach("R", [Vector3(-0.5, 2.8, 0.9), true], 0.08, Vector3(0.3, 0.3, 1.0))
	get_tree().create_timer(0.1).timeout.connect(_throw_release.bind(_reaction_token))
	get_tree().create_timer(0.35).timeout.connect(_end_reaction.bind(_reaction_token))


func _throw_release(token: int) -> void:
	if token == _reaction_token:
		_reach("R", [Vector3(1.6, 2.2, 0.5), true], 0.09, Vector3(0.0, -0.5, 1.0))


## Getting ready to shove: both hands drawn back to the chest, leaning back. shove() follows.
func shove_windup() -> void:
	_reaction_token += 1
	for side in ["L", "R"]:
		var z := 0.45 if side == "R" else -0.45
		_reach(side, [Vector3(0.15, 1.6, z), true], 0.1, Vector3(-1.0, -0.3, z * 2.0))
	nudge("spine", Vector3(0, 0, 18), 0.1)


## Braced for a hit: forearms up in front of the chest, leaning in, for `seconds`.
func brace(seconds: float) -> void:
	_reaction_token += 1
	for side in ["L", "R"]:
		var z := 0.2 if side == "R" else -0.2
		_reach(side, [Vector3(0.8, 2.35, z), true], 0.05, Vector3(0.2, -1.0, z * 4.0))
	nudge("spine", Vector3(0, 0, -16), 0.05)
	nudge("head", Vector3(0, 0, -8), 0.05)
	get_tree().create_timer(seconds).timeout.connect(_end_reaction.bind(_reaction_token))


## A two-handed shove: both palms out at chest height, leaning in, then back.
func shove() -> void:
	_reaction_token += 1
	for side in ["L", "R"]:
		var z := 0.4 if side == "R" else -0.4
		_reach(side, [Vector3(1.7, 2.15, z), true], 0.07, Vector3(-0.3, -1.0, z * 2.0))
	nudge("spine", Vector3(0, 0, -12), 0.08)
	get_tree().create_timer(0.3).timeout.connect(_end_reaction.bind(_reaction_token))


## Where a bone is now, in world space (the pose as last computed).
func bone_position(bone_name: String) -> Vector3:
	var bone := skeleton.find_bone(bone_name)
	if bone < 0:
		return model.global_position + Vector3.UP * 1.5
	return skeleton.global_transform * skeleton.get_bone_global_pose(bone).origin


## Shot dead: let go of everything and drop, for good.
func die_shot() -> void:
	_reaction_token += 1
	release("", 0.05)
	for bone in ["spine", "chest", "head"]:
		nudge(bone, Vector3.ZERO, 0.05)
	action("die_standing", 1.0, 0.05, 0.0, true)


## Shoved: rock back with a flinch, then recover.
func stagger(seconds: float = 0.5) -> void:
	_reaction_token += 1
	var token := _reaction_token
	action("flinch", 1.2, 0.05, seconds)
	lean(-22.0, 0.08)
	nudge("head", Vector3(0, 0, 14), 0.08)
	get_tree().create_timer(seconds).timeout.connect(func() -> void:
		if token == _reaction_token:
			lean(0.0, 0.3)
			nudge("head", Vector3.ZERO, 0.3))


## Arms up and a couple of hops.
func cheer() -> void:
	hands_up(1.7)
	hop(3)


## A hand to the face, head down.
func facepalm() -> void:
	_reaction_token += 1
	_reach("R", [Vector3(0.45, 2.1, 0.12), true], 0.2, Vector3(0.5, -1.0, 0.5))
	nudge("head", Vector3(0, 0, -20), 0.25)
	nudge("spine", Vector3(0, 0, -8), 0.25)
	get_tree().create_timer(1.6).timeout.connect(_end_reaction.bind(_reaction_token))


func _end_reaction(token: int) -> void:
	if token != _reaction_token:
		return
	release()
	nudge("head", Vector3.ZERO, 0.3)
	nudge("spine", Vector3.ZERO, 0.3)


func hop(count: int = 2, height: float = 0.07) -> void:
	var tween := create_tween()
	for i in count:
		tween.tween_property(model, "position:y", _model_y + height, 0.13).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(model, "position:y", _model_y, 0.13).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)


func shake_head(seconds: float = 0.9, degrees: float = 28.0) -> void:
	var bone := skeleton.find_bone("head")
	_kill_nudge(bone)
	var tween := create_tween()
	tween.tween_method(func(x: float) -> void:
		_nudge.offsets[bone] = Vector3(0, sin(x * TAU * 3.0) * deg_to_rad(degrees) * (1.0 - x), 0), 0.0, 1.0, seconds)
	_nudge_tweens[bone] = tween


## Bend forward from the spine (negative = back).
func lean(degrees: float, seconds: float = 0.25) -> void:
	nudge("spine", Vector3(0, 0, -degrees * 0.6), seconds)
	nudge("chest", Vector3(0, 0, -degrees * 0.4), seconds)


## Ease a bone's extra rotation (degrees, in its own axes) to a value.
func nudge(bone_name: String, degrees: Vector3, seconds: float = 0.2) -> void:
	var bone := skeleton.find_bone(bone_name)
	if bone < 0:
		return
	_kill_nudge(bone)
	var tween := create_tween()
	tween.tween_method(_set_nudge.bind(bone), _nudge.offsets.get(bone, Vector3.ZERO), degrees * (PI / 180.0),
		maxf(seconds, 0.01)).set_trans(Tween.TRANS_SINE)
	_nudge_tweens[bone] = tween


## Set a bone's extra rotation (degrees, in its own axes) right now: for poses driven every frame.
func pose(bone_name: String, degrees: Vector3) -> void:
	var bone := skeleton.find_bone(bone_name)
	if bone >= 0:
		_kill_nudge(bone)
		_nudge.offsets[bone] = degrees * (PI / 180.0)


func _set_nudge(value: Vector3, bone: int) -> void:
	_nudge.offsets[bone] = value


func _kill_nudge(bone: int) -> void:
	if _nudge_tweens.has(bone):
		_nudge_tweens[bone].kill()
