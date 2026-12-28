extends SkeletonModifier3D
## Extra bone rotations on top of the character's animation (see rig.gd). Each offset is an euler
## rotation in the bone's own axes. On the game's character, Y runs along every spine/head bone, so
## Y twists (head shake), negative Z bends forward (nod, lean) and X bends sideways.

var offsets: Dictionary = {}  # bone index -> Vector3 (radians)


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	for bone in offsets:
		var e: Vector3 = offsets[bone]
		if not e.is_zero_approx():
			skeleton.set_bone_pose_rotation(bone, skeleton.get_bone_pose_rotation(bone) * Quaternion.from_euler(e))
