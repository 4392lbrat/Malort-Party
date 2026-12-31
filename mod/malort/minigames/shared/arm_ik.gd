extends SkeletonModifier3D
## Two-bone IK for one arm of the game's character (see rig.gd). The elbow is a hinge: the forearm
## only bends toward the upper arm's +X (the front of the arm in the bind pose), so the upper arm's
## roll follows from the bend and the hand keeps its natural, animated angle to the forearm. Godot's
## SkeletonIK3D ignores roll, which twisted the hands upside down.
## `influence` (from SkeletonModifier3D) blends it with the animation.

## How far the wrist stops short of the target, so the palm (not the wrist) lands on it.
const PALM := 0.14

var target := Vector3.ZERO  # skeleton space: where the palm goes
var pole := Vector3(-0.6, -1.0, 0.7)  # skeleton space: the way the elbow points
var twist := 0.0  # radians the forearm rolls about itself (turns the palm)
var short := 0.0  # how far the last solve fell short of the target (out of reach), in skeleton units

var _upper := -1
var _fore := -1
var _hand := -1


func setup(side: String) -> void:
	var skeleton := get_skeleton()
	_upper = skeleton.find_bone("upper_arm." + side)
	_fore = skeleton.find_bone("forearm." + side)
	_hand = skeleton.find_bone("hand." + side)


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null or _upper < 0 or influence <= 0.0:
		return
	var parent: Basis = skeleton.get_bone_global_pose(skeleton.get_bone_parent(_upper)).basis.orthonormalized()
	var shoulder: Vector3 = skeleton.get_bone_global_pose(_upper).origin
	var elbow_at: Vector3 = skeleton.get_bone_global_pose(_fore).origin
	var l1 := shoulder.distance_to(elbow_at)
	var l2 := elbow_at.distance_to(skeleton.get_bone_global_pose(_hand).origin)
	var to := target - shoulder
	if to.length_squared() < 1e-6:
		return
	to -= to.normalized() * PALM
	var dir := to.normalized()
	short = maxf(to.length() - (l1 + l2) * 0.999, 0.0)
	var d := clampf(to.length(), absf(l1 - l2) + 0.01, (l1 + l2) * 0.999)
	var out := pole - dir * pole.dot(dir)  # the elbow's way, square to the arm
	if out.length_squared() < 1e-6:
		out = Vector3.DOWN - dir * dir.y if absf(dir.y) < 0.99 else Vector3.BACK
	out = out.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var elbow := shoulder + dir * (l1 * cos_a) + out * (l1 * sqrt(1.0 - cos_a * cos_a))
	var wrist := shoulder + dir * d
	var y_upper := (elbow - shoulder).normalized()
	var y_fore := (wrist - elbow).normalized()
	var x_upper := y_fore - y_upper * y_fore.dot(y_upper)  # the forearm bends toward +X
	if x_upper.length_squared() < 1e-6:  # straight arm: the front faces away from the elbow
		x_upper = -out - y_upper * (-out).dot(y_upper)
	x_upper = x_upper.normalized()
	var z_axis := x_upper.cross(y_upper)
	var upper := Basis(x_upper, y_upper, z_axis)
	var fore := Basis(y_fore.cross(z_axis), y_fore, z_axis)
	if twist != 0.0:
		fore = Basis(y_fore, twist) * fore
	skeleton.set_bone_pose_rotation(_upper, (parent.inverse() * upper).get_rotation_quaternion())
	skeleton.set_bone_pose_rotation(_fore, (upper.inverse() * fore).get_rotation_quaternion())
