extends SkeletonModifier3D
class_name FootPlantModifier

## The hero's feet on the ground they are drawn over.
##
## The body stands on the ground at ONE point, its feet point (the server's
## and the prediction's capsule, HeroView's position), and the drawn ground
## is exactly that ground (the terrain grid's own triangles). The clips are
## authored on flat ground, though, and two things put the drawn soles under
## it:
##   * the retargeted clips ride low: their soles reach 1.4-4.8 cm under the
##     feet point on flat ground (Idle 3.4, Walk_A 2.6, Running_A 4.8, the
##     strafes and the backward run 4.4-4.6, Cast_Idle 1.5; at rest 0.4);
##   * on a slope the ground under a foot is not the ground under the feet
##     point: the feet stand 0.2-0.3 m to either side of it and up to 0.8 m
##     ahead or behind in a stride, so the uphill foot sank by the slope times
##     that (a 20 degree bank: ~10 cm at rest, more in the stride).
##
## Each frame, per foot: the ground straight under the foot
## (HeroView.ground_probe: RealmSession.ground_below, the bodies' own ground:
## terrain, floors, treads, a staircase where it stands now) and how far the
## foot must rise from where the clip put it: a planted foot (its sole within
## a few centimetres of the flat ground the clip stands on) until its lowest
## sole point is on that ground, its foot turned to the slope; a foot in the
## air until it keeps its clearance over the ground under it. The model
## (HeroView.plant_shift) drops or rises to the planted foot that needs the
## least, and the other leg bends to its own ground (RigIK.two_bone). Without
## a ground (no map, nothing under the foot, the probe starting inside a
## solid) the foot counts the flat ground at the feet point.
##
## The soles are read from the hero's feet meshes (`*_Feet*`, every outfit):
## the vertices skinned to a foot or toes bone, in that bone's own frame
## (bind pose * vertex), the sole patch (within SOLE_PATCH of the lowest at
## rest) cut down to its extreme points; once per mesh, shared by every hero.

## How far over and under the feet point the ground is looked for (a 48 degree
## bank, the steepest walkable, rises 0.45 m over a stride's 0.4 m).
const PROBE_UP := 0.6
const PROBE_DOWN := 0.7
## The model drops at most this far for a downhill foot and rises at most this
## far for low-riding soles.
const MAX_DROP := 0.4
const MAX_LIFT := 0.12
## A foot rises or drops at most this much over the clip's own place.
const MAX_RAISE := 0.5
## A foot is planted while its lowest sole point is this close over the flat
## ground the clip stands on (fully under PLANT_NEAR, not at all over PLANT_FAR;
## the clips' planted soles sit 0-5 cm under it, a lifted one clears it fast).
const PLANT_NEAR := 0.01
const PLANT_FAR := 0.05
## The model drops to the foot that carries the body: the planted foot whose
## sole is lowest, and the other one too while it is within this of it (both
## feet down).
const SUPPORT_BAND := 0.02
## A planted foot turns at most this far to the slope (radians, ~30 degrees).
const MAX_TILT := 0.52
## Rates: the plant fades in and out over ~0.15 s (a landing, a mount). The
## model drops quickly (1/s: ~50 ms), a straight leg cannot reach lower
## ground, and rises slowly (~0.2 s) while the uphill leg bends to its ground
## meanwhile, so a stride up or down a bank does not bob the body from foot
## to foot. A foot comes up at once (never into the ground) but goes down at
## most this fast (m/s: past a stair edge it steps down over a few frames).
const BLEND_RATE := 6.5
const DROP_RATE := 20.0
const RISE_RATE := 5.0
const LOWER_SPEED := 4.0
## Sole points within this of the lowest at rest make the sole patch.
const SOLE_PATCH := 0.01
## Past this far from the camera the feet are left as the clips put them: a
## few centimetres are under a pixel there, and the terrain's far LODs no
## longer draw the exact ground (the plant costs ~40 us of script a hero a
## frame).
const PLANT_RANGE := 40.0

## The HeroView this body belongs to (its position is the feet point, its
## `plant_shift` the model's drop, `feet_planted()` whether the feet stand).
var host: Node3D = null
## 0..1: how much the plant is laid on (fades with feet_planted()).
var weight := 0.0

## [{foot, toes, upper, lower: bone index, side: "L"/"R"}] once resolved.
var _legs: Array = []
## bone index -> PackedVector3Array: the sole points in that bone's frame.
var _soles: Dictionary = {}
## side -> the foot's raise last frame (metres, eased by RAISE_SPEED).
var _raise := {"L": 0.0, "R": 0.0}
## The model's drop the planted feet asked for last (held through a stride's
## flight, when no foot is planted).
var _shift_goal := 0.0

## mesh instance id -> {bone name: PackedVector3Array} (static: every hero
## body shares the glb's meshes).
static var _sole_cache: Dictionary = {}


func _process_modification_with_delta(delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null or host == null or not is_instance_valid(host):
		return
	if _legs.is_empty() and not _resolve(skeleton):
		return
	var planted: bool = host.call("feet_planted")
	if planted:
		var camera := skeleton.get_viewport().get_camera_3d()
		planted = camera == null or camera.global_position.distance_squared_to(host.global_position) < PLANT_RANGE * PLANT_RANGE
	weight = move_toward(weight, 1.0 if planted else 0.0, delta * BLEND_RATE)
	var shift: float = host.get("plant_shift")
	if weight <= 0.001:
		_raise = {"L": 0.0, "R": 0.0}
		_shift_goal = 0.0
		host.set("plant_shift", _ease(shift, 0.0, delta))
		return
	var g := skeleton.global_transform
	var origin_y := host.global_position.y
	# the pose as the clips (and the earlier layers) left it, in world space
	# with the model's drop taken out: where the feet stand on flat ground
	var unshift := Vector3(0.0, shift, 0.0)
	var need := {}
	var plant := {}
	var turns := {}
	var lows := {}
	for leg: Dictionary in _legs:
		var side: String = leg["side"]
		var foot_g := skeleton.get_bone_global_pose(leg["foot"])
		var toes_g := skeleton.get_bone_global_pose(leg["toes"])
		var ankle := g * foot_g.origin - unshift
		var points := PackedVector3Array()
		for p: Vector3 in _soles.get(leg["foot"], PackedVector3Array()):
			points.append(g * (foot_g * p) - unshift)
		for p: Vector3 in _soles.get(leg["toes"], PackedVector3Array()):
			points.append(g * (toes_g * p) - unshift)
		if points.is_empty():
			points.append(g * toes_g.origin - unshift)
		var low := INF
		var mid := Vector3.ZERO
		for p in points:
			low = minf(low, p.y - origin_y)
			mid += p
		mid /= points.size()
		var planted_share := 1.0 - smoothstep(PLANT_NEAR, PLANT_FAR, low)
		# the ground under the foot's middle, as a plane over its sole
		var ground := _ground_under(mid, origin_y)
		var normal := Vector3.UP
		var rise := 0.0
		if ground.normal != Vector3.ZERO:
			normal = ground.normal
			rise = _height(ground, mid.x, mid.z) - origin_y
		var turn := Quaternion()
		var tilt := Vector3.UP.angle_to(normal)
		if tilt > 0.001:
			var axis := Vector3.UP.cross(normal).normalized()
			turn = Quaternion(axis, minf(tilt, MAX_TILT) * planted_share)
		# how far the foot rises for its deepest sole point (turned to the
		# slope about the ankle) to be on the ground under it
		var deepest := -INF
		for p in points:
			var q := ankle + turn * (p - ankle)
			var ground_y := rise + _plane_rise(normal, q.x - mid.x, q.z - mid.z)
			deepest = maxf(deepest, ground_y - (q.y - origin_y))
		# planted: its sole on the ground; in the air: its clearance kept over
		# the ground under it, and never in it
		need[side] = lerpf(maxf(rise, deepest), deepest, planted_share)
		plant[side] = planted_share
		turns[side] = turn
		lows[side] = low
	# the model drops to the foot that carries it (none in a stride's flight:
	# it holds the last)
	var support := minf(float(lows["L"]), float(lows["R"]))
	var goal := INF
	for side: String in need:
		if float(plant[side]) > 0.5 and float(lows[side]) <= support + SUPPORT_BAND:
			goal = minf(goal, float(need[side]))
	if goal != INF:
		_shift_goal = clampf(goal, -MAX_DROP, MAX_LIFT)
	host.set("plant_shift", _ease(shift, _shift_goal * weight, delta))
	var up_s := g.basis.inverse() * Vector3.UP
	var forward_s := g.basis.inverse() * (host.global_basis * Vector3.BACK)
	var turn_frame := g.basis.orthonormalized()
	for leg: Dictionary in _legs:
		var side: String = leg["side"]
		# against the model where it is drawn this frame (dropped by `shift`)
		var raise: float = float(need[side]) * weight - shift
		if plant[side] < 1.0:
			raise = lerpf(maxf(raise, 0.0), raise, float(plant[side]))
		raise = clampf(raise, -MAX_RAISE, MAX_RAISE)
		if raise < float(_raise[side]):
			raise = move_toward(float(_raise[side]), raise, LOWER_SPEED * delta)
		_raise[side] = raise
		var turn: Quaternion = turns[side]
		if absf(raise) < 0.001 and turn.get_angle() * weight < 0.005:
			continue
		var foot: int = leg["foot"]
		var foot_before := skeleton.get_bone_global_pose(foot).basis.orthonormalized()
		var target := skeleton.get_bone_global_pose(foot).origin + up_s * raise
		RigIK.two_bone(skeleton, leg["upper"], leg["lower"], foot, target, forward_s, 1.0)
		# the foot keeps the clip's turn of it, laid onto the slope: the turn
		# (world space) taken into the skeleton's frame
		var turn_s := Basis(Quaternion().slerp(turn, weight))
		turn_s = turn_frame.inverse() * turn_s * turn_frame
		var parent := skeleton.get_bone_global_pose(leg["lower"]).basis.orthonormalized()
		var wanted := parent.inverse() * (turn_s * foot_before)
		RigIK.write_rotation(skeleton, foot, wanted.get_rotation_quaternion(), 1.0)


## The model's drop eased toward `goal` (DROP_RATE down, RISE_RATE up).
static func _ease(from: float, goal: float, delta: float) -> float:
	var rate := DROP_RATE if goal < from else RISE_RATE
	return lerpf(from, goal, 1.0 - exp(-rate * delta))


## The ground under `at` (x, z) as a plane, or a plane with no normal: none
## within reach, a face too steep to stand on, or the probe started inside a
## solid (a foot poking into a wall).
static func _ground_under(at: Vector3, origin_y: float) -> Plane:
	var probe: Callable = HeroView.ground_probe
	if not probe.is_valid():
		return Plane()
	var from := Vector3(at.x, origin_y + PROBE_UP, at.z)
	var hit: Variant = probe.call(from, PROBE_UP + PROBE_DOWN)
	if not hit is Plane:
		return Plane()
	var plane: Plane = hit
	if plane.normal.y < 0.25:
		return Plane()
	if _height(plane, at.x, at.z) > from.y - 0.01:
		return Plane()
	return plane


## The plane's height over (x, z).
static func _height(plane: Plane, x: float, z: float) -> float:
	return (plane.d - plane.normal.x * x - plane.normal.z * z) / plane.normal.y


## How much a plane of `normal` rises over a horizontal step (dx, dz).
static func _plane_rise(normal: Vector3, dx: float, dz: float) -> float:
	return -(normal.x * dx + normal.z * dz) / normal.y


## The legs' bones and the soles; false when the rig has no legs to plant.
func _resolve(skeleton: Skeleton3D) -> bool:
	var legs: Array = []
	for side in ["L", "R"]:
		var leg := {"side": side,
			"upper": RigIK.bone_index(skeleton, HeroBones.upper_leg(side)),
			"lower": RigIK.bone_index(skeleton, HeroBones.lower_leg(side)),
			"foot": RigIK.bone_index(skeleton, HeroBones.foot(side)),
			"toes": RigIK.bone_index(skeleton, HeroBones.toes(side))}
		for key in ["upper", "lower", "foot", "toes"]:
			if int(leg[key]) < 0:
				return false
		legs.append(leg)
	_legs = legs
	var body: Node = host.get("body")
	if body != null:
		for mesh: MeshInstance3D in body.find_children("*_Feet*", "MeshInstance3D", true, false):
			var soles := _mesh_soles(mesh, skeleton)
			for bone_name: String in soles:
				var index := skeleton.find_bone(bone_name)
				if index < 0:
					continue
				var have: PackedVector3Array = _soles.get(index, PackedVector3Array())
				have.append_array(soles[bone_name])
				_soles[index] = have
	return true


## A feet mesh's soles: {foot or toes bone name: points in its frame}.
static func _mesh_soles(mesh: MeshInstance3D, skeleton: Skeleton3D) -> Dictionary:
	if mesh.mesh == null or mesh.skin == null:
		return {}
	var key := mesh.mesh.get_instance_id()
	if _sole_cache.has(key):
		return _sole_cache[key]
	var skin := mesh.skin
	var wanted := {}
	for side in ["L", "R"]:
		wanted[HeroBones.foot(side)] = true
		wanted[HeroBones.toes(side)] = true
	# bind index -> bone name, for the feet's bones only
	var binds := {}
	for i in skin.get_bind_count():
		var bone_name := String(skin.get_bind_name(i))
		if bone_name == "" and skin.get_bind_bone(i) >= 0:
			bone_name = skeleton.get_bone_name(skin.get_bind_bone(i))
		if wanted.has(bone_name):
			binds[i] = bone_name
	var local := {}
	for s in mesh.mesh.get_surface_count():
		var arrays := mesh.mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		if verts.is_empty() or bones.is_empty():
			continue
		var per := bones.size() / verts.size()
		for v in verts.size():
			for j in per:
				var bind := bones[v * per + j]
				if weights[v * per + j] > 0.5 and binds.has(bind):
					var bone_name: String = binds[bind]
					var points: PackedVector3Array = local.get(bone_name, PackedVector3Array())
					points.append(skin.get_bind_pose(bind) * verts[v])
					local[bone_name] = points
	var out := {}
	for bone_name: String in local:
		var rest := skeleton.get_bone_global_rest(skeleton.find_bone(bone_name))
		out[bone_name] = _sole_extremes(local[bone_name], rest)
	_sole_cache[key] = out
	return out


## The sole patch of `points` (bone frame; `rest` puts them in the rest pose,
## feet flat on the ground) cut down to its extreme points round the sole:
## heel, toe, both edges and the four corners between.
static func _sole_extremes(points: PackedVector3Array, rest: Transform3D) -> PackedVector3Array:
	var lowest := INF
	for p in points:
		lowest = minf(lowest, (rest * p).y)
	var out := PackedVector3Array()
	var directions := [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1),
		Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]
	for d: Vector2 in directions:
		var best := -INF
		var pick := Vector3.INF
		for p in points:
			var at := rest * p
			if at.y > lowest + SOLE_PATCH:
				continue
			var score := at.x * d.x + at.z * d.y
			if score > best:
				best = score
				pick = p
		if pick != Vector3.INF and not out.has(pick):
			out.append(pick)
	return out
