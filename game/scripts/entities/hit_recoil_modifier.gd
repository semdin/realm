extends SkeletonModifier3D
class_name HitRecoilModifier

## A blow on a hero: the upper body gives way along the blow and springs back,
## laid over whatever the clips and the cast layer posed (running, casting
## and standing all go on). Only the spine-to-neck bones turn, so the feet
## stay planted and the wand arm keeps its aim. A damped spring: the body
## reaches its deepest lean in ~0.07 s and is upright again in ~0.35 s.

## How the lean is shared down the spine (the chest takes the most).
const SHARES := {"Spine": 0.22, "Chest": 0.34, "UpperChest": 0.26, "Neck": 0.18}
## The deepest lean for a blow of strength 1 (radians, ~17 degrees).
const MAX_LEAN := 0.3
const STIFFNESS := 240.0
const DAMPING := 20.0
## Hard cap on the lean, whatever blows pile up (radians).
const LEAN_CAP := 0.42

## The lean (an axis-angle vector in the skeleton's frame, horizontal axis)
## and its angular velocity.
var _lean := Vector3.ZERO
var _spin := Vector3.ZERO
var _bones := {}

## `travel`: which way the blow went (world space); `strength`: 0..1 (more
## piles up toward LEAN_CAP).
func kick(travel: Vector3, strength: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null or strength <= 0.0:
		return
	var local := skeleton.global_basis.orthonormalized().inverse() * travel
	var flat := Vector3(local.x, 0.0, local.z)
	if flat.length_squared() < 1e-6:
		return
	flat = flat.normalized()
	# A turn about up x travel tips the chest toward `travel`.
	var axis := Vector3.UP.cross(flat).normalized()
	# This spring (damping ratio ~0.65) released at rest with velocity v0
	# peaks near v0 / w * 0.48.
	var w := sqrt(STIFFNESS)
	_spin += axis * (MAX_LEAN * clampf(strength, 0.0, 1.5) * w / 0.48)

func _process_modification_with_delta(delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	var dt := minf(delta, 1.0 / 30.0)
	_spin += (-STIFFNESS * _lean - DAMPING * _spin) * dt
	_lean += _spin * dt
	if _lean.length() > LEAN_CAP:
		_lean = _lean.normalized() * LEAN_CAP
	if _lean.length_squared() < 1e-8 and _spin.length_squared() < 1e-6:
		_lean = Vector3.ZERO
		_spin = Vector3.ZERO
		return
	var angle := _lean.length()
	var axis := _lean / angle
	for bone_name: String in SHARES:
		var bone := _bone(skeleton, bone_name)
		if bone < 0:
			continue
		var parent := skeleton.get_bone_parent(bone)
		var frame := skeleton.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis()
		var in_parent := (frame.inverse() * axis).normalized()
		var turn := Quaternion(in_parent, angle * float(SHARES[bone_name]))
		skeleton.set_bone_pose_rotation(bone, turn * skeleton.get_bone_pose_rotation(bone))

func _bone(skeleton: Skeleton3D, bone_name: String) -> int:
	if not _bones.has(bone_name):
		_bones[bone_name] = skeleton.find_bone(bone_name)
	return int(_bones[bone_name])
