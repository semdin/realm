extends Node

## `--bake-grass-mask` (dev tool, not shipped): where the grass must not
## grow on the grounds. Once the map is built (joined to a grounds server, as
## for `--check-grounds`), every drawn surface near the ground (paving,
## floors, platforms, the sand of the training ground: a triangle within
## BELOW..ABOVE metres of the terrain under it) is laid over a 1 m grid of the
## whole map from above; a cell one covers (at its centre or near a corner)
## is marked. The
## terrain itself, its vegetation and the grass are not drawn meshes here.
## Writes assets/terrain/grounds/grass_mask.png (L8, 255 = no grass; texel
## (i, j) is the metre square at map min + (i, j)) and quits.
##
## Run it again after changing what stands on the ground (a new site, moved
## paving): grounds_grass.gd reads the file as it is.
##
##   build/logs/gup_grounds.sh, then
##   godot --path game -- --bake-grass-mask --server 127.0.0.1:7821 --character 900951

const OUT := "res://assets/terrain/grounds/grass_mask.png"
## A surface this far under the ground is buried; this far over it the grass
## (at most ~0.6 m) stands clear under it.
const BELOW := 0.45
const ABOVE := 0.85
const CELL := 1.0
## Where a cell is looked at (its centre and four points near its corners):
## covered at any of them, it is marked, so no grass root sits under the
## edge of a paving.
const PROBES := [Vector2(0.5, 0.5), Vector2(0.15, 0.15), Vector2(0.85, 0.15), Vector2(0.15, 0.85), Vector2(0.85, 0.85)]

var map: Node3D
var _terrain: Terrain3D
var _min := Vector2.ZERO
var _size := 0
var _heights := PackedFloat32Array()
var _mask := PackedByteArray()
var _triangles := 0
var _near := 0


func _ready() -> void:
	# a few frames for the last deferred site meshes
	for _i in 10:
		await get_tree().process_frame
	_terrain = map.get("terrain") as Terrain3D
	var started := Time.get_ticks_msec()
	var span := float(_terrain.region_size) * _terrain.vertex_spacing
	var locations: Array = _terrain.data.get_region_locations()
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := -lo
	for loc: Vector2i in locations:
		lo = Vector2i(mini(lo.x, loc.x), mini(lo.y, loc.y))
		hi = Vector2i(maxi(hi.x, loc.x), maxi(hi.y, loc.y))
	_min = Vector2(lo) * span
	_size = int(float(maxi(hi.x - lo.x, hi.y - lo.y) + 1) * span / CELL)
	_heights.resize(_size * _size)
	_heights.fill(NAN)
	_mask.resize(_size * _size)
	_mask.fill(0)
	for node: Node in map.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree() or _terrain.is_ancestor_of(mi):
			continue
		_lay(mi.mesh.get_faces(), mi.global_transform)
	for node: Node in map.find_children("*", "MultiMeshInstance3D", true, false):
		var mmi := node as MultiMeshInstance3D
		if mmi.multimesh == null or mmi.multimesh.mesh == null or not mmi.is_visible_in_tree() or _terrain.is_ancestor_of(mmi):
			continue
		var faces := mmi.multimesh.mesh.get_faces()
		for k in mmi.multimesh.visible_instance_count if mmi.multimesh.visible_instance_count >= 0 else mmi.multimesh.instance_count:
			_lay(faces, mmi.global_transform * mmi.multimesh.get_instance_transform(k))
	var marked := 0
	for v in _mask:
		if v != 0:
			marked += 1
	var image := Image.create_from_data(_size, _size, false, Image.FORMAT_L8, _mask)
	var path := ProjectSettings.globalize_path(OUT)
	var err := image.save_png(path)
	print("grass mask: %d x %d cells from %s, %d triangles (%d near the ground), %d cells marked, %.1f s -> %s (%s)" % [
		_size, _size, str(_min), _triangles, _near, marked, (Time.get_ticks_msec() - started) / 1000.0, path, error_string(err)])
	get_tree().quit(0 if err == OK else 1)


func _height(i: int, j: int) -> float:
	var k := j * _size + i
	var h := _heights[k]
	if is_nan(h):
		h = _terrain.data.get_height(Vector3(_min.x + (i + 0.5) * CELL, 0.0, _min.y + (j + 0.5) * CELL))
		_heights[k] = h
	return h


## The triangles of `faces` (three vertices each) placed by `xform`.
func _lay(faces: PackedVector3Array, xform: Transform3D) -> void:
	for t in range(0, faces.size() - 2, 3):
		_triangles += 1
		var a := xform * faces[t]
		var b := xform * faces[t + 1]
		var c := xform * faces[t + 2]
		var lo_y := minf(a.y, minf(b.y, c.y))
		var hi_y := maxf(a.y, maxf(b.y, c.y))
		var x0 := floori((minf(a.x, minf(b.x, c.x)) - _min.x) / CELL)
		var x1 := floori((maxf(a.x, maxf(b.x, c.x)) - _min.x) / CELL)
		var z0 := floori((minf(a.z, minf(b.z, c.z)) - _min.y) / CELL)
		var z1 := floori((maxf(a.z, maxf(b.z, c.z)) - _min.y) / CELL)
		if x1 < 0 or z1 < 0 or x0 >= _size or z0 >= _size:
			continue
		# a quick look at the ground under its middle first
		var mid_i := clampi((x0 + x1) / 2, 0, _size - 1)
		var mid_j := clampi((z0 + z1) / 2, 0, _size - 1)
		var ground := _height(mid_i, mid_j)
		var spread := float(maxi(x1 - x0, z1 - z0)) * CELL
		if lo_y > ground + ABOVE + spread or hi_y < ground - BELOW - spread:
			continue
		_near += 1
		# the plane through it, for the height over each cell's centre
		var e1 := Vector2(b.x - a.x, b.z - a.z)
		var e2 := Vector2(c.x - a.x, c.z - a.z)
		var det := e1.x * e2.y - e1.y * e2.x
		if absf(det) < 1e-6:
			continue
		for j in range(maxi(z0, 0), mini(z1, _size - 1) + 1):
			for i in range(maxi(x0, 0), mini(x1, _size - 1) + 1):
				var k := j * _size + i
				if _mask[k] != 0:
					continue
				var h := _height(i, j)
				for probe: Vector2 in PROBES:
					var p := Vector2(_min.x + (i + probe.x) * CELL - a.x, _min.y + (j + probe.y) * CELL - a.z)
					var u := (p.x * e2.y - p.y * e2.x) / det
					var v := (e1.x * p.y - e1.y * p.x) / det
					if u < 0.0 or v < 0.0 or u + v > 1.0:
						continue
					var y := a.y + u * (b.y - a.y) + v * (c.y - a.y)
					if y > h - BELOW and y < h + ABOVE:
						_mask[k] = 255
						break
