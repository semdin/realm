extends MultiMeshInstance3D
class_name ChainLine

## An iron chain laid along a line of points that may move every frame: one
## multimesh of torus links, each turned a quarter round the chain from the
## last (the Morhal Well's Turnkey: the chains at his arms, the hook he
## throws). `lay` spreads the links along the points by arc length; links
## past the line's length are hidden.

const PITCH := 0.74

static var _mesh: TorusMesh
static var _iron: StandardMaterial3D

var link := 0.2
var _count := 0

## A chain of at most `max_links` links `link` metres long, under `parent`.
static func make(parent: Node, link_size: float, max_links: int) -> ChainLine:
	var c := ChainLine.new()
	c.name = "Chain"
	c.link = link_size
	c.top_level = true
	c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _link_mesh()
	mm.instance_count = max_links
	mm.visible_instance_count = 0
	c.multimesh = mm
	c._count = max_links
	parent.add_child(c)
	return c

static func _link_mesh() -> TorusMesh:
	if _mesh == null:
		_iron = StandardMaterial3D.new()
		_iron.albedo_color = Color(0.19, 0.17, 0.16)
		_iron.metallic = 0.75
		_iron.roughness = 0.42
		_mesh = TorusMesh.new()
		_mesh.inner_radius = 0.24
		_mesh.outer_radius = 0.44
		_mesh.rings = 6
		_mesh.ring_segments = 4
		_mesh.material = _iron
	return _mesh

## Lays the links along `points` (world space).
func lay(points: PackedVector3Array) -> void:
	var lengths := PackedFloat32Array([0.0])
	var total := 0.0
	for i in range(1, points.size()):
		total += points[i].distance_to(points[i - 1])
		lengths.append(total)
	var pitch := link * PITCH
	var n := mini(_count, floori(total / pitch)) if points.size() > 1 else 0
	var seg := 0
	var mm := multimesh
	for k in n:
		var s := (float(k) + 0.5) * pitch
		while seg < points.size() - 2 and lengths[seg + 1] < s:
			seg += 1
		var a := points[seg]
		var b := points[seg + 1]
		var t := (s - lengths[seg]) / maxf(lengths[seg + 1] - lengths[seg], 0.001)
		var dir := (b - a).normalized()
		if dir.length() < 0.5:
			dir = Vector3.DOWN
		var side := dir.cross(Vector3.UP)
		if side.length() < 0.1:
			side = dir.cross(Vector3.RIGHT)
		side = side.normalized()
		if k % 2 == 1:
			side = side.rotated(dir, PI * 0.5)
		var basis := Basis(dir * 1.4, side.cross(dir).normalized(), side).scaled(Vector3.ONE * link)
		mm.set_instance_transform(k, Transform3D(basis, a.lerp(b, t)))
	mm.visible_instance_count = n

## An iron hook (a J on its side: its eye at the node, the shank along +z,
## the bend past it curling down and back), top level under `parent`.
static func hook(parent: Node) -> Node3D:
	_link_mesh()
	var root := Node3D.new()
	root.name = "Hook"
	root.top_level = true
	parent.add_child(root)
	var pts := PackedVector3Array()
	for i in 13:
		var t := float(i) / 12.0
		if t < 0.45:
			pts.append(Vector3(0, 0, t / 0.45 * 0.5))
		else:
			# the bend: round a centre 0.2 to the side, past a half turn
			var a := (t - 0.45) / 0.55 * PI * 1.15
			pts.append(Vector3(0, -0.2 + cos(a) * 0.2, 0.5 + sin(a) * 0.2))
	var mi := MeshInstance3D.new()
	mi.mesh = tube(pts, 0.05, 0.016)
	mi.material_override = _iron
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	return root

## A tube swept along `pts`, its radius tapering from `r0` to `r1`.
static func tube(pts: PackedVector3Array, r0: float, r1: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := 6
	var rings: Array = []
	for i in pts.size():
		var dir := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var side := dir.cross(Vector3.UP)
		if side.length() < 0.1:
			side = dir.cross(Vector3.RIGHT)
		side = side.normalized()
		var up := side.cross(dir).normalized()
		var r := lerpf(r0, r1, float(i) / (pts.size() - 1))
		var ring: Array = []
		for k in sides:
			var a := TAU * float(k) / sides
			var n := side * cos(a) + up * sin(a)
			ring.append([pts[i] + n * r, n])
		rings.append(ring)
	for i in pts.size() - 1:
		for k in sides:
			var k2 := (k + 1) % sides
			var q := [rings[i][k], rings[i + 1][k], rings[i + 1][k2], rings[i][k2]]
			for idx in [0, 2, 1, 0, 3, 2]:
				st.set_normal(q[idx][1])
				st.add_vertex(q[idx][0])
	return st.commit()

## A hanging line from `a` to `b` that sags `sag` metres at its middle.
static func sag(a: Vector3, b: Vector3, sag_m: float, steps := 10) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in steps + 1:
		var t := float(i) / steps
		out.append(a.lerp(b, t) - Vector3(0.0, sag_m * 4.0 * t * (1.0 - t), 0.0))
	return out
