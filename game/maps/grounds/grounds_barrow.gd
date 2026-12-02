extends RefCounted

## The Morhal Warden's barrow, the way down into the Morhal Well (maps.json
## grounds portal dressed "barrow_mouth"; grounds_precinct.gd places it):
##
##   mound      a great grassed dome of earth, ten metres round, on a ring
##              of kerb stones set in the turf
##   facade     where the kerb meets the doorway it rises into a curved
##              dry-stone face, tallest at the door
##   doorway    two leaning standing stones under a capstone, a passage of
##              stacked stone running into the mound behind them, and the
##              dark in it gone to a pale turning mist (barrow_veil.gdshader)
##   forecourt  worn flags up to the door, two posts with cold lanterns, low
##              stones, a pair of dead trees, mist lying on the ground
##
## Stone is rough-hewn: boxes rounded and pushed about by noise
## (rock()), so no two read alike. Local frame: the portal's trigger centre
## on the ground, +z the way the doorway faces (toward whoever comes to it).
## The colliders (`solids`) go to the grounds' patch (map_solids.gd) and are
## read from the same numbers: the two stones, the mound as three turned
## boxes (a twelve-sided ring inside its kerb), the lantern posts.

const PBR := preload("res://maps/grounds/grounds_pbr.gd")
const Layout := preload("res://maps/grounds/grounds_layout.gd")
const CastleFire = preload("res://maps/castle_interior/castle_fire.gd")
const VEIL := preload("res://assets/shaders/barrow_veil.gdshader")
const MIST := preload("res://assets/shaders/well_mist.gdshader")
const NOISE := "res://assets/vfx/tex/cloud_noise_512.png"
const GLOW := "res://assets/vfx/tex/soft_glow_512.png"
const COLD := Color(0.62, 0.8, 1.0)

## The mound: its centre behind the trigger, radius, height.
const MOUND_Z := -11.0
const MOUND_R := 10.0
const MOUND_H := 7.2
## The doorway's stones.
const STONE_X := 2.55
const STONE_Z := -0.9
const STONE_H := 5.0
const LANTERN_X := 4.6
const LANTERN_Z := 1.6
## The facade's arc either side of the door (degrees round the mound).
const FACADE_ARC := 52.0

## The colliders, in the patch format of grounds_precinct._patch_box.
static func solids(c: Vector3, yaw_deg: float, box: Callable) -> Array:
	var basis := Basis(Vector3.UP, deg_to_rad(yaw_deg))
	var out: Array = []
	for s: float in [-1.0, 1.0]:
		var p := c + basis * Vector3(s * STONE_X, 2.4, STONE_Z)
		out.append(box.call(p, Vector3(0.62, 2.4, 0.6), yaw_deg - s * 4.0,
			"barrow mouth stone %s" % ("west" if s < 0.0 else "east")))
	# deep enough under the trigger's height for the turf round it to dip
	var m := c + basis * Vector3(0, 0.5, MOUND_Z)
	var half := (MOUND_R - 0.15) * cos(deg_to_rad(15.0))
	for k in 3:
		out.append(box.call(m, Vector3(half, 6.0, half), yaw_deg + 30.0 * k, "barrow mound %d" % k))
	for s: float in [-1.0, 1.0]:
		var p := c + basis * Vector3(s * LANTERN_X, 1.3, LANTERN_Z)
		out.append(box.call(p, Vector3(0.2, 1.3, 0.2), yaw_deg, "barrow lantern %s" % ("west" if s < 0.0 else "east")))
	return out

static func build(root: Node3D, mats: Dictionary, c: Vector3, rot: float) -> Node3D:
	var node := Node3D.new()
	node.name = "Barrow"
	node.transform = Transform3D(Basis(Vector3.UP, rot), c)
	root.add_child(node)
	var stone := PBR.surface("large_sandstone_blocks_01", Color(0.62, 0.64, 0.62), {"metres": 7.0})
	var kerb := PBR.surface("large_sandstone_blocks_01", Color(0.55, 0.57, 0.55), {"metres": 5.0})
	var dry := PBR.surface("stone_wall", Color(0.58, 0.6, 0.58), {"metres": 2.6})
	var grass := PBR.surface("leafy_grass", Color(0.42, 0.48, 0.36), {"metres": 3.0})
	var flags := PBR.surface("lichen_rock", Color(1.25, 1.27, 1.22), {"metres": 2.2})
	var wood := PBR.surface("medieval_wood", Color(0.3, 0.27, 0.24), {"metres": 1.6})
	var dark: Material = mats.get("dark")
	var metal: Material = mats.get("metal")
	var rng := RandomNumberGenerator.new()
	rng.seed = 90211
	var to_local := node.transform.affine_inverse()
	var ground := func(x: float, z: float) -> float:
		var w := node.transform * Vector3(x, 0, z)
		return (to_local * Layout.ground(w.x, w.z)).y
	_mound(node, grass, ground)
	_kerb(node, kerb, rng, ground)
	_facade(node, dry, ground)
	_doorway(node, stone, dry, dark, rng, ground)
	_forecourt(node, flags, kerb, rng, ground)
	if DisplayServer.get_name() != "headless":
		_lanterns(node, wood, metal, ground)
		_trees(node, wood, rng, ground)
		_mist(node, ground)
	return node

# --------------------------------------------------------------- shapes

## A rough-hewn stone `size` metres (full), its corners worn round, its faces
## pushed about by noise: mesh arrays with normals (triplanar materials need
## no UVs).
static func rock(size: Vector3, seed_: int, rough: float = 0.12, round_: float = 0.3) -> Array:
	var bm := BoxMesh.new()
	bm.size = Vector3(2, 2, 2)
	bm.subdivide_width = 5
	bm.subdivide_height = maxi(3, int(size.y / maxf(size.x, 0.5) * 4.0))
	bm.subdivide_depth = 4
	var a := bm.get_mesh_arrays()
	var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var noise := FastNoiseLite.new()
	noise.seed = seed_
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.45
	noise.fractal_octaves = 3
	var half := size * 0.5
	for i in verts.size():
		var v := verts[i]
		var rounded := v.lerp(v.normalized() * 1.25, round_)
		var p := rounded * half
		var dir := rounded.normalized()
		var n := noise.get_noise_3dv(p * 1.0) * rough * minf(minf(size.x, size.y), size.z) * 2.2
		verts[i] = p + dir * n
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var index: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	for k in index.size():
		st.add_vertex(verts[index[k]])
	st.generate_normals()
	return st.commit_to_arrays()

static func _mesh(parent: Node3D, arrays: Array, mat: Material, xf: Transform3D, node_name: String) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.transform = xf
	parent.add_child(mi)
	return mi

## Many stones as one mesh (one draw).
static func _stones(parent: Node3D, list: Array, mat: Material, node_name: String) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for item: Array in list:
		var arrays: Array = item[0]
		var xf: Transform3D = item[1]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		st.append_from(mesh, 0, xf)
	var out := st.commit()
	if out == null:
		return
	out.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = out
	parent.add_child(mi)

# --------------------------------------------------------------- parts

## The mound: a dome of turf over the kerb, a little uneven, its foot
## tucked behind the kerb stones.
static func _mound(node: Node3D, grass: Material, ground: Callable) -> void:
	var rings := 14
	var segs := 48
	var noise := FastNoiseLite.new()
	noise.seed = 551
	noise.frequency = 0.18
	var pts: Array = []
	for i in rings + 1:
		var row: Array = []
		var r := MOUND_R * 0.98 * float(i) / rings
		for j in segs:
			var a := TAU * float(j) / segs
			var x := sin(a) * r
			var z := MOUND_Z + cos(a) * r
			var u := r / MOUND_R
			var h := MOUND_H * pow(maxf(1.0 - u * u, 0.0), 0.62)
			h += noise.get_noise_2d(x, z) * 0.45 * (1.0 - u * 0.5)
			var base := float(ground.call(x, z))
			# the foot sinks behind the kerb
			var y := base + h - (0.25 if i == rings else 0.0)
			row.append(Vector3(x, y, z))
		pts.append(row)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in rings:
		for j in segs:
			var j1 := (j + 1) % segs
			var p00: Vector3 = pts[i][j]
			var p01: Vector3 = pts[i][j1]
			var p10: Vector3 = pts[i + 1][j]
			var p11: Vector3 = pts[i + 1][j1]
			# the passage runs in under the front of the mound: no turf in it
			var mid := (p00 + p11) * 0.5
			if absf(mid.x) < 2.4 and mid.z > -3.8:
				continue
			# Godot fronts clockwise faces: outward (up) from the dome
			st.add_vertex(p00); st.add_vertex(p01); st.add_vertex(p11)
			st.add_vertex(p00); st.add_vertex(p11); st.add_vertex(p10)
	st.generate_normals()
	var arrays := st.commit_to_arrays()
	_fix_facing(arrays, Vector3.UP)
	_mesh(node, arrays, grass, Transform3D.IDENTITY, "Mound")

## Turns every triangle whose normal points against `up` (winding mistakes
## are cheaper fixed than reasoned about).
static func _fix_facing(arrays: Array, up: Vector3) -> void:
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	for k in range(0, v.size(), 3):
		var face := (v[k + 1] - v[k]).cross(v[k + 2] - v[k])
		if face.dot(up) > 0.0:
			var t := v[k + 1]; v[k + 1] = v[k + 2]; v[k + 2] = t
			var tn := n[k + 1]; n[k + 1] = n[k + 2]; n[k + 2] = tn
		for q in 3:
			if n[k + q].dot(up) < 0.0:
				n[k + q] = -n[k + q]
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = n

## The kerb: stones set on edge round the mound's foot (none in the facade).
static func _kerb(node: Node3D, mat: Material, rng: RandomNumberGenerator, ground: Callable) -> void:
	var list: Array = []
	var a := FACADE_ARC + 4.0
	while a < 360.0 - FACADE_ARC - 4.0:
		var len := rng.randf_range(1.5, 2.2)
		var step := rad_to_deg(len / MOUND_R) + 0.6
		var mid := a + step * 0.5
		var x := sin(deg_to_rad(mid)) * (MOUND_R + 0.05)
		var z := MOUND_Z + cos(deg_to_rad(mid)) * (MOUND_R + 0.05)
		var h := rng.randf_range(1.0, 1.5)
		var size := Vector3(len, h, rng.randf_range(0.55, 0.8))
		var base := float(ground.call(x, z))
		var xf := Transform3D(Basis(Vector3.UP, deg_to_rad(mid)) * Basis(Vector3.FORWARD, rng.randf_range(-0.05, 0.05)),
			Vector3(x, base + h * 0.4, z))
		list.append([rock(size, rng.randi(), 0.1, 0.35), xf])
		a += step
	_stones(node, list, mat, "Kerb")

## The facade: a curved dry-stone face either side of the door, its head
## falling from the capstone's height to the kerb's.
static func _facade(node: Node3D, mat: Material, ground: Callable) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var steps := 22
	for s: float in [-1.0, 1.0]:
		for k in steps:
			var t0 := float(k) / steps
			var t1 := float(k + 1) / steps
			# from beside the door (13 deg) out to the arc's end
			var a0 := deg_to_rad(s * lerpf(15.0, FACADE_ARC + 4.0, t0))
			var a1 := deg_to_rad(s * lerpf(15.0, FACADE_ARC + 4.0, t1))
			var h0 := 1.2 + 3.6 * pow(1.0 - t0, 1.6)
			var h1 := 1.2 + 3.6 * pow(1.0 - t1, 1.6)
			for face in 2:
				var r := MOUND_R + (0.45 if face == 0 else -0.45)
				var p0 := Vector3(sin(a0) * r, 0, MOUND_Z + cos(a0) * r)
				var p1 := Vector3(sin(a1) * r, 0, MOUND_Z + cos(a1) * r)
				var g0 := float(ground.call(p0.x, p0.z)) - 0.3
				var g1 := float(ground.call(p1.x, p1.z)) - 0.3
				var q := [p0 + Vector3(0, g0, 0), p1 + Vector3(0, g1, 0), p1 + Vector3(0, g1 + h1 + 0.3, 0), p0 + Vector3(0, g0 + h0 + 0.3, 0)]
				st.add_vertex(q[0]); st.add_vertex(q[1]); st.add_vertex(q[2])
				st.add_vertex(q[0]); st.add_vertex(q[2]); st.add_vertex(q[3])
			# its coping
			var o0 := Vector3(sin(a0) * (MOUND_R + 0.5), 0, MOUND_Z + cos(a0) * (MOUND_R + 0.5))
			var o1 := Vector3(sin(a1) * (MOUND_R + 0.5), 0, MOUND_Z + cos(a1) * (MOUND_R + 0.5))
			var i0 := Vector3(sin(a0) * (MOUND_R - 0.5), 0, MOUND_Z + cos(a0) * (MOUND_R - 0.5))
			var i1 := Vector3(sin(a1) * (MOUND_R - 0.5), 0, MOUND_Z + cos(a1) * (MOUND_R - 0.5))
			var y0 := float(ground.call(o0.x, o0.z)) + h0
			var y1 := float(ground.call(o1.x, o1.z)) + h1
			st.add_vertex(o0 + Vector3(0, y0, 0)); st.add_vertex(o1 + Vector3(0, y1, 0)); st.add_vertex(i1 + Vector3(0, y1, 0))
			st.add_vertex(o0 + Vector3(0, y0, 0)); st.add_vertex(i1 + Vector3(0, y1, 0)); st.add_vertex(i0 + Vector3(0, y0, 0))
	st.generate_normals()
	var arrays := st.commit_to_arrays()
	_fix_out(arrays)
	_mesh(node, arrays, mat, Transform3D.IDENTITY, "Facade")

## Every facade triangle faced away from the mound's middle (or up).
static func _fix_out(arrays: Array) -> void:
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var centre := Vector3(0, 0, MOUND_Z)
	for k in range(0, v.size(), 3):
		var mid := (v[k] + v[k + 1] + v[k + 2]) / 3.0
		var face := (v[k + 1] - v[k]).cross(v[k + 2] - v[k]).normalized()
		var out := Vector3(mid.x - centre.x, 0, mid.z - centre.z).normalized()
		var r := Vector2(mid.x - centre.x, mid.z - centre.z).length()
		var want := Vector3.UP if absf(face.y) > 0.7 else (out if r > MOUND_R - 0.01 else -out)
		# Godot fronts clockwise: the cross product looks away from the front
		if face.dot(want) > 0.0:
			var t := v[k + 1]; v[k + 1] = v[k + 2]; v[k + 2] = t
		for q in 3:
			n[k + q] = want
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = n

## The doorway: the leaning stones, the capstone, the passage behind them
## (walls of stacked stone, roof slabs), its dark and the veil of mist.
static func _doorway(node: Node3D, stone: Material, dry: Material, dark: Material, rng: RandomNumberGenerator,
		ground: Callable) -> void:
	var list: Array = []
	var g := float(ground.call(0.0, STONE_Z))
	for s: float in [-1.0, 1.0]:
		var base := float(ground.call(s * STONE_X, STONE_Z))
		var xf := Transform3D(Basis(Vector3.UP, deg_to_rad(-s * 4.0)) * Basis(Vector3.BACK, deg_to_rad(s * 3.0)),
			Vector3(s * STONE_X, base + STONE_H * 0.5 - 0.35, STONE_Z))
		list.append([rock(Vector3(1.45, STONE_H + 0.5, 1.35), 7 + int(s), 0.1, 0.22), xf])
	# the capstone resting on them, a little askew
	list.append([rock(Vector3(8.2, 1.35, 2.6), 31, 0.09, 0.3),
		Transform3D(Basis(Vector3.FORWARD, 0.025) * Basis(Vector3.UP, 0.03), Vector3(0.1, g + STONE_H + 0.35, STONE_Z - 0.2))])
	# the passage: two walls of stacked stone, roof slabs over it
	for s: float in [-1.0, 1.0]:
		for row in 4:
			for k in 3:
				var z := STONE_Z - 1.4 - k * 1.5 + rng.randf_range(-0.2, 0.2)
				var size := Vector3(0.9, rng.randf_range(0.8, 1.15), 1.4)
				list.append([rock(size, rng.randi(), 0.12, 0.35),
					Transform3D(Basis(Vector3.UP, rng.randf_range(-0.1, 0.1)), Vector3(s * 1.85, g + 0.45 + row * 1.05, z))])
	for k in 3:
		list.append([rock(Vector3(4.8, 0.7, 1.4), 60 + k, 0.1, 0.3),
			Transform3D(Basis(Vector3.FORWARD, rng.randf_range(-0.04, 0.04)), Vector3(0, g + 4.45, STONE_Z - 1.5 - k * 1.45))])
	_stones(node, list, stone, "Doorway")
	# the dark at the end of the passage and the veil
	var back := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(3.6, 4.6, 0.3)
	bm.material = dark
	back.mesh = bm
	back.position = Vector3(0, g + 2.2, STONE_Z - 5.6)
	node.add_child(back)
	var veil := MeshInstance3D.new()
	veil.name = "Veil"
	var qm := QuadMesh.new()
	qm.size = Vector2(3.3, 4.3)
	var vm := ShaderMaterial.new()
	vm.shader = VEIL
	vm.set_shader_parameter("noise", load(NOISE))
	qm.material = vm
	veil.mesh = qm
	veil.position = Vector3(0, g + 2.15, STONE_Z - 1.6)
	veil.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(veil)
	var light := OmniLight3D.new()
	light.name = "VeilLight"
	light.light_color = COLD
	light.light_energy = 1.6
	light.omni_range = 9.0
	light.position = Vector3(0, g + 2.0, STONE_Z - 0.6)
	light.add_to_group("grounds_torch_lights")
	node.add_child(light)

## The forecourt: worn flags to the door, a few low stones about it.
static func _forecourt(node: Node3D, flags: Material, kerb: Material, rng: RandomNumberGenerator, ground: Callable) -> void:
	var list: Array = []
	for k in 9:
		var z := STONE_Z + 0.6 + k * 0.95
		for col in 2:
			var x := (col - 0.5) * 1.35 + rng.randf_range(-0.12, 0.12)
			if k > 5 and rng.randf() < 0.45:
				continue
			var size := Vector3(rng.randf_range(1.1, 1.4), 0.18, rng.randf_range(0.8, 0.95))
			var base := float(ground.call(x, z))
			# bedded in the turf: their edges go down into it
			list.append([rock(size, rng.randi(), 0.05, 0.25),
				Transform3D(Basis(Vector3.UP, rng.randf_range(-0.12, 0.12)), Vector3(x, base - 0.03, z))])
	# and on into the passage, up to the mist
	for k in 3:
		var z := STONE_Z - 0.2 - k * 0.95
		var base := float(ground.call(0.0, z))
		list.append([rock(Vector3(2.6, 0.18, 0.9), rng.randi(), 0.05, 0.25),
			Transform3D(Basis(Vector3.UP, rng.randf_range(-0.05, 0.05)), Vector3(0, base - 0.02, z))])
	_stones(node, list, flags, "Flags")
	var low: Array = []
	for k in 7:
		var a := rng.randf_range(-1.0, 1.0)
		var x := a * 7.5
		if absf(x) < 3.0:
			x = signf(x) * (3.2 + absf(a))
		var z := rng.randf_range(1.0, 6.5)
		var size := Vector3(rng.randf_range(0.5, 1.1), rng.randf_range(0.35, 0.8), rng.randf_range(0.5, 1.0))
		var base := float(ground.call(x, z))
		low.append([rock(size, rng.randi(), 0.14, 0.4),
			Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(x, base + size.y * 0.3, z))])
	_stones(node, low, kerb, "LowStones")

## Two posts with iron lanterns, a cold flame in each.
static func _lanterns(node: Node3D, wood: Material, metal: Material, ground: Callable) -> void:
	for s: float in [-1.0, 1.0]:
		var base := float(ground.call(s * LANTERN_X, LANTERN_Z))
		var foot := Vector3(s * LANTERN_X, base, LANTERN_Z)
		var post := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.24, 2.9, 0.24)
		pm.material = wood
		post.mesh = pm
		post.position = foot + Vector3(0, 1.45, 0)
		node.add_child(post)
		var arm := MeshInstance3D.new()
		var am := BoxMesh.new()
		am.size = Vector3(0.9, 0.12, 0.12)
		am.material = wood
		arm.mesh = am
		arm.position = foot + Vector3(-s * 0.35, 2.75, 0)
		node.add_child(arm)
		var at := foot + Vector3(-s * 0.7, 2.25, 0)
		var lamp := MeshInstance3D.new()
		var lm := CylinderMesh.new()
		lm.top_radius = 0.1
		lm.bottom_radius = 0.2
		lm.height = 0.5
		lm.radial_segments = 6
		lm.material = metal
		lamp.mesh = lm
		lamp.position = at + Vector3(0, 0.28, 0)
		node.add_child(lamp)
		CastleFire.make(node, at - Vector3(0, 0.22, 0), Vector2(0.26, 0.42), COLD, 1.7)
		var halo := Sprite3D.new()
		halo.texture = load(GLOW)
		halo.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		halo.shaded = false
		halo.modulate = Color(COLD.r, COLD.g, COLD.b, 0.4)
		halo.pixel_size = 0.006
		halo.position = at
		node.add_child(halo)
		var l := OmniLight3D.new()
		l.light_color = COLD
		l.light_energy = 1.1
		l.omni_range = 8.0
		l.position = at
		l.add_to_group("grounds_torch_lights")
		node.add_child(l)

## Two dead trees by the mound, bare and leaning.
static func _trees(node: Node3D, wood: Material, rng: RandomNumberGenerator, ground: Callable) -> void:
	for spot: Vector2 in [Vector2(-8.5, 0.5), Vector2(9.5, -2.5)]:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var base := float(ground.call(spot.x, spot.y))
		var lean := Vector3(rng.randf_range(-0.25, 0.25), 1.0, rng.randf_range(-0.25, 0.25)).normalized()
		_branch(st, Vector3(spot.x, base - 0.3, spot.y), lean, 6.5, 0.32, 4, rng)
		st.generate_normals()
		var arrays := st.commit_to_arrays()
		_mesh(node, arrays, wood, Transform3D.IDENTITY, "DeadTree")

static func _branch(st: SurfaceTool, from: Vector3, dir: Vector3, length: float, girth: float, depth: int, rng: RandomNumberGenerator) -> void:
	var n := 6
	var pts: Array = [from]
	var d := dir
	for j in n:
		d = (d + Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(-0.05, 0.1), rng.randf_range(-0.3, 0.3)) * 0.35).normalized()
		pts.append((pts[j] as Vector3) + d * length / n)
	var sides := 6
	for j in n:
		var a: Vector3 = pts[j]
		var b: Vector3 = pts[j + 1]
		var ra := girth * (1.0 - 0.75 * float(j) / n)
		var rb := girth * (1.0 - 0.75 * float(j + 1) / n)
		var ax := (b - a).normalized()
		var s1 := ax.cross(Vector3.RIGHT if absf(ax.x) < 0.9 else Vector3.FORWARD).normalized()
		var s2 := ax.cross(s1).normalized()
		for k in sides:
			var t0 := TAU * float(k) / sides
			var t1 := TAU * float(k + 1) / sides
			var o0 := s1 * cos(t0) + s2 * sin(t0)
			var o1 := s1 * cos(t1) + s2 * sin(t1)
			var q := [a + o0 * ra, a + o1 * ra, b + o1 * rb, b + o0 * rb]
			var face := ((q[1] as Vector3) - (q[0] as Vector3)).cross((q[2] as Vector3) - (q[0] as Vector3))
			if face.dot(o0 + o1) > 0.0:
				st.add_vertex(q[0]); st.add_vertex(q[2]); st.add_vertex(q[1])
				st.add_vertex(q[0]); st.add_vertex(q[3]); st.add_vertex(q[2])
			else:
				st.add_vertex(q[0]); st.add_vertex(q[1]); st.add_vertex(q[2])
				st.add_vertex(q[0]); st.add_vertex(q[2]); st.add_vertex(q[3])
		if depth > 0 and j >= 2 and j < n - 1 and rng.randf() < 0.6:
			var side := (s1 * rng.randf_range(-1, 1) + s2 * rng.randf_range(-1, 1)).normalized()
			_branch(st, b, (ax * 0.6 + side * 0.8 + Vector3.UP * 0.2).normalized(), length * 0.45, rb * 0.7, depth - 1, rng)

## Mist lying in the forecourt and round the mound's foot.
static func _mist(node: Node3D, ground: Callable) -> void:
	var g := float(ground.call(0.0, 2.0))
	for k in 2:
		var pm := PlaneMesh.new()
		var size := 22.0 + k * 6.0
		pm.size = Vector2(size, size)
		var m := ShaderMaterial.new()
		m.shader = MIST
		m.set_shader_parameter("noise", load(NOISE))
		m.set_shader_parameter("strength", 0.32 - k * 0.1)
		m.set_shader_parameter("turn", 1.0 if k == 0 else -1.0)
		m.set_shader_parameter("size", size)
		m.set_shader_parameter("tint", Color(0.7, 0.78, 0.88))
		pm.material = m
		var mi := MeshInstance3D.new()
		mi.name = "GroundMist"
		mi.mesh = pm
		mi.position = Vector3(0, g + 0.35 + k * 0.5, -3.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(mi)
