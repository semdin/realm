extends RefCounted

## The grounds design as the scenery reads it: assets/terrain/grounds/layout.json
## (landmarks, roads, regions, lake), the same file the old world's terrain and
## every building placement came from, and the ground height from the
## Terrain3D data. The server's map pack was compiled from the old world built
## out of these very files, so a building placed here stands on the pack's
## collider for it.

const PATH := "res://assets/terrain/grounds/layout.json"

static var _data: Dictionary = {}
## The grounds' Terrain3D (set by GroundsMap before anything is built).
static var terrain: Node = null


## The Terrain3D data's region files (1 m cells, REGION_SIZE square), read
## without the node: a headless build (the collider patch, map_solids.gd) has
## no terrain to ask, and the lake stair is laid on the same heights in both.
const REGIONS_DIR := "res://assets/terrain/grounds/data/"
const REGION_SIZE := 1024
static var _regions: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		_data = parsed if parsed is Dictionary else {}
	return _data


## Ground height at (x, z) from the terrain data (NAN outside it or with no
## terrain loaded): the surface the old world's collision was built from.
static func height_at(x: float, z: float) -> float:
	if terrain == null or not is_instance_valid(terrain):
		return NAN
	var d: Variant = terrain.get("data")
	if d == null:
		return NAN
	return float(d.call("get_surface_height", Vector3(x, 0.0, z)))


## Ground height at (x, z) read from the terrain's region files, bilinear over
## the 1 m vertex grid (NAN outside the regions). The same with or without the
## Terrain3D node: what the drawing and the server's colliders both lay
## the lake stair on.
static func baked_height(x: float, z: float) -> float:
	var x0 := floori(x)
	var z0 := floori(z)
	var fx := x - x0
	var fz := z - z0
	var a := _vertex(x0, z0)
	var b := _vertex(x0 + 1, z0)
	var c := _vertex(x0, z0 + 1)
	var d := _vertex(x0 + 1, z0 + 1)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fz)


static func _vertex(x: int, z: int) -> float:
	var loc := Vector2i(floori(float(x) / REGION_SIZE), floori(float(z) / REGION_SIZE))
	if not _regions.has(loc):
		var file := REGIONS_DIR + "terrain3d%s%02d%s%02d.res" % [
			"-" if loc.x < 0 else "_", absi(loc.x), "-" if loc.y < 0 else "_", absi(loc.y)]
		var region: Resource = load(file) if ResourceLoader.exists(file) else null
		_regions[loc] = region.call("get_height_map") if region != null else null
	var img: Image = _regions[loc]
	if img == null:
		return NAN
	return img.get_pixel(x - loc.x * REGION_SIZE, z - loc.y * REGION_SIZE).r


## Landmark position on the ground (x, ground y, z); Vector3.INF if unknown.
static func landmark(id: String) -> Vector3:
	for l: Dictionary in data().get("landmarks", []):
		if String(l.get("id", "")) == id:
			var p: Array = l["pos"]
			return ground(float(p[0]), float(p[1]))
	return Vector3.INF


## Point on the ground at (x, z); y = 0 if the terrain is not loaded.
static func ground(x: float, z: float) -> Vector3:
	var h := height_at(x, z)
	return Vector3(x, 0.0 if is_nan(h) else h, z)


static func road(id: String) -> Dictionary:
	for r: Dictionary in data().get("roads", []):
		if String(r.get("id", "")) == id:
			return r
	return {}


static func roads() -> Array:
	return data().get("roads", [])


## Distance on the XZ plane from p to the nearest road's verge.
static func road_distance(p: Vector2) -> float:
	var best := INF
	for r: Dictionary in roads():
		var pts: Array = r["points"]
		for i in pts.size() - 1:
			var a := Vector2(pts[i][0], pts[i][1])
			var b := Vector2(pts[i + 1][0], pts[i + 1][1])
			best = minf(best, Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) - float(r.get("width", 4.0)) * 0.5)
	return best


## Height range (min, max) of the ground over a rotated rectangle, sampled on
## a 4 x 4 grid, or every `step` metres when given (the terrain's 1 m cells
## rise and fall between the coarse grid's points).
static func ground_span(center: Vector2, size: Vector2, rot_y: float = 0.0, step: float = 0.0) -> Vector2:
	var lo := INF
	var hi := -INF
	var b := Basis(Vector3.UP, rot_y)
	var nx := 4
	var nz := 4
	if step > 0.0:
		nx = ceili(size.x / step) + 1
		nz = ceili(size.y / step) + 1
	for i in nx:
		for j in nz:
			var o := b * Vector3((float(i) / (nx - 1) - 0.5) * size.x, 0, (float(j) / (nz - 1) - 0.5) * size.y)
			var h := height_at(center.x + o.x, center.y + o.z)
			if is_nan(h):
				continue
			lo = minf(lo, h)
			hi = maxf(hi, h)
	return Vector2(lo, hi) if lo != INF else Vector2.ZERO
