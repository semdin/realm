extends RefCounted

## Buildings and set dressing at the grounds' landmarks: Orvell (its square
## built from VillageKit's kit buildings), Borin's hut, the greenhouses, the
## boathouse and its stair, the station, the skyring pitch, the highland stone
## circle, the smugglers' camp, the ruined crypt and the spider hollow.
##
## Positions come from GroundsLayout (the same layout.json the old world's
## terrain was built from, and the server's pack compiled from that world).
## Each site is one ArchKit batch: a few draw calls. Every footing is founded
## down to the lowest ground under it.

const Layout := preload("res://maps/grounds/grounds_layout.gd")
const PBR := preload("res://maps/grounds/grounds_pbr.gd")
const ArchKit := preload("res://maps/grounds/arch_kit.gd")
const Mats := preload("res://maps/grounds/grounds_mats.gd")
const VillageKit := preload("res://maps/grounds/village_kit.gd")
const Scatter := preload("res://maps/grounds/grounds_scatter.gd")
const PumpkinMesh := preload("res://maps/grounds/pumpkin_mesh.gd")
## The ground's render layer bit (GroundsTerrain.RENDER_BIT): the pitch's
## chalk decal paints only the ground.
const GROUND_RENDER_BIT := 1 << 17


static func build_all(parent: Node3D) -> void:
	var root := Node3D.new()
	root.name = "Sites"
	parent.add_child(root)
	_orvell(root)
	_borin(root)
	_greenhouses(root)
	_boathouse(root)
	_station(root)
	_skyring(root)
	_stone_circle(root)
	_smugglers_camp(root)
	_crypt(root)
	_spider_hollow(root)
	# Village and site meshes end at the preset's site range (QualityPreset.apply):
	# a pitch hoop 900 m off is a few pixels and still a draw call.
	for node in root.find_children("*", "GeometryInstance3D", true, false):
		node.add_to_group("grounds_site_geometry")


# --------------------------------------------------------------- buildings

## An Orvell cottage: stone ground floor, plastered timber-framed upper floor,
## steep slate roof, chimney, lit windows, a door on the street side (+z local).
static func cottage(kit: ArchKit, c: Vector2, rot: float, w: float, d: float, floors: int, roof_key: String = "roof", tall: bool = false) -> Vector3:
	var span := Layout.ground_span(c, Vector2(w + 1, d + 1), rot)
	var floor_y := span.y + 0.1
	var basis := Basis(Vector3.UP, rot)
	var at := func(x: float, y: float, z: float) -> Vector3:
		return Vector3(c.x, 0, c.y) + basis * Vector3(x, 0, z) + Vector3.UP * y
	var storey := 3.3
	var base := span.x - 1.0
	# plinth/ground floor in stone, founded into the slope
	kit.box(at.call(0, (base + floor_y + storey) * 0.5, 0), Vector3(w, floor_y + storey - base, d), rot, "stone")
	var y := floor_y + storey
	for f in floors - 1:
		kit.box(at.call(0, y + storey * 0.5, 0), Vector3(w + 0.5, storey, d + 0.5), rot, "plaster")
		# timber frame: posts and a rail
		for i in 5:
			var x := -w * 0.5 - 0.25 + i * (w + 0.5) / 4.0
			kit.box(at.call(x, y + storey * 0.5, d * 0.5 + 0.28), Vector3(0.22, storey, 0.1), rot, "timber", false)
			kit.box(at.call(x, y + storey * 0.5, -d * 0.5 - 0.28), Vector3(0.22, storey, 0.1), rot, "timber", false)
		kit.box(at.call(0, y + 0.1, d * 0.5 + 0.3), Vector3(w + 0.6, 0.25, 0.12), rot, "timber", false)
		kit.box(at.call(0, y + 0.1, -d * 0.5 - 0.3), Vector3(w + 0.6, 0.25, 0.12), rot, "timber", false)
		y += storey
	var roof_h := (d * 0.85) if not tall else d * 1.15
	kit.gable(at.call(0, y, 0), Vector2(w + 0.6, d + 0.6), roof_h, rot, roof_key, "plaster" if floors > 1 else "stone", 0.9)
	# chimney
	kit.box(at.call(w * 0.32, y + roof_h * 0.7, -d * 0.18), Vector3(0.9, roof_h * 1.1, 0.9), rot, "stone")
	# door and windows on the street face, windows at the back and the ends
	kit.box(at.call(0, floor_y + 1.15, d * 0.5 + 0.06), Vector3(1.3, 2.3, 0.15), rot, "wood", false)
	kit.box(at.call(0, floor_y + 2.45, d * 0.5 + 0.1), Vector3(1.7, 0.25, 0.25), rot, "timber", false)
	var n_front := basis * Vector3(0, 0, 1)
	var n_back := basis * Vector3(0, 0, -1)
	for f in floors:
		var wy := floor_y + 1.7 + f * storey
		for sx in [-1, 1]:
			var x: float = sx * w * 0.3
			if f == 0 and absf(x) < 1.2:
				continue
			kit.window(at.call(x, wy, d * 0.5 + (0.25 if f > 0 else 0.0)), n_front, 0.9, 1.2, "timber", "glass")
			kit.window(at.call(x, wy, -d * 0.5 - (0.25 if f > 0 else 0.0)), n_back, 0.9, 1.2, "timber", "glass")
	# doorstep
	kit.box(at.call(0, floor_y - 0.12, d * 0.5 + 0.7), Vector3(1.8, 0.3, 1.0), rot, "stone")
	return at.call(0, floor_y, d * 0.5 + 1.5)


# ----------------------------------------------------------------- Orvell

static func _orvell(parent: Node3D) -> void:
	var sq := Layout.landmark("orvell_square")
	if sq == Vector3.INF:
		return
	var kit := ArchKit.new()
	var centre := Vector2(sq.x, sq.z)
	var placed: Array[Rect2] = []
	# Kit buildings (VillageKit) shoulder to shoulder round the square, every
	# door to it: the inn on the north side and Kestrin's smithy on the west
	# fixed, shops and houses clockwise between, narrow alleys, gaps where the
	# roads come in. Then houses with fenced front gardens along the roads out.
	var buildings: Array = []
	var arcs: Array = []   # [from, to] angles the fixed buildings hold
	for fixed in [["inn", -PI * 0.5], ["smithy", SMITHY_ANGLE]]:
		var sz := VillageKit.size(fixed[0])
		var dir := Vector2(cos(fixed[1]), sin(fixed[1]))
		var p: Vector2 = centre + dir * (SQUARE_FRONT + sz.y * 0.5)
		buildings.append(VillageKit.found(kit, fixed[0], p, atan2(-dir.x, -dir.y)))
		var reach := maxf(sz.x, sz.y) * 0.5 + 1.0
		placed.append(Rect2(p - Vector2(reach, reach), Vector2(reach, reach) * 2.0))
		var half := (sz.x * 0.5 + ALLEY) / SQUARE_FRONT
		arcs.append([fixed[1] - half, fixed[1] + half])
	var inn_half: float = arcs[0][1] - (-PI * 0.5)
	var theta := -PI * 0.5 + inn_half
	var stop := -PI * 0.5 + TAU - inn_half
	var smithy_arc: Array = arcs[1]
	if smithy_arc[0] < theta:
		smithy_arc = [smithy_arc[0] + TAU, smithy_arc[1] + TAU]
	var built := 0
	while built < 64:
		var id: String = RING[built % RING.size()]
		var sz := VillageKit.size(id)
		var at := theta + (sz.x * 0.5) / SQUARE_FRONT
		var end := at + (sz.x * 0.5) / SQUARE_FRONT
		if end > stop:
			break
		if end > smithy_arc[0] and theta < smithy_arc[1]:
			theta = smithy_arc[1]   # the smithy's stretch of the ring
			continue
		var dir := Vector2(cos(at), sin(at))
		var p := centre + dir * (SQUARE_FRONT + sz.y * 0.5)
		if _try_building(kit, id, p, -dir, placed, buildings):
			theta = at + (sz.x * 0.5 + ALLEY) / SQUARE_FRONT
			built += 1
		else:
			theta += 3.0 / SQUARE_FRONT   # a road: step past it with the same building
	var fences: Array = []
	var gardens: Array = []
	_road_houses(kit, centre, placed, buildings, fences, gardens)
	# square: a well and four lamp posts
	kit.cylinder(sq + Vector3(0, -0.5, 0), 1.6, 1.4, "stone", 14)
	kit.cylinder(sq + Vector3(0, 0.9, 0), 1.35, 0.1, "dark", 14, false)
	for sx in [-1, 1]:
		kit.box(sq + Vector3(sx * 1.2, 1.9, 0), Vector3(0.18, 2.2, 0.18), 0.0, "timber", false)
	kit.gable(sq + Vector3(0, 2.9, 0), Vector2(3.0, 2.4), 0.9, 0.0, "roof", "timber", 0.2)
	var root := kit.finish(parent, Mats.materials(), "OrvellVillage")
	VillageKit.place(root, buildings, Mats.materials())
	VillageKit.place_fences(root, fences, Mats.materials())
	_gardens(root, _clear_gardens(gardens, buildings))
	for i in 4:
		var a := TAU * (i + 0.5) / 4.0
		_lamp_post(root, Layout.ground(sq.x + cos(a) * 26.0, sq.z + sin(a) * 26.0))
	var inn: Vector2 = centre + Vector2(0, -SQUARE_FRONT)
	Mats.lamp_light(root, Vector3(inn.x, sq.y + 3.0, inn.y + 3.0), 1.6, 12.0)


## The square's ring of kit buildings, clockwise from the inn's east.
const RING := ["shop_bakery", "house_tall", "shop_tailor", "house_gable", "house_tower", "shop_wide", "cottage",
	"house_sample", "storybook", "shop_tailor", "house_tall", "shop_bakery", "house_gable", "house_sample",
	"house_tower", "shop_wide", "storybook", "cottage"]
## Radius of the square's building fronts (its paving ends at 32 m) and the
## alley left between two buildings.
const SQUARE_FRONT := 35.0
const ALLEY := 1.5
## Kestrin's smithy: the west side of the square, a little north of west
## (where his old open forge stood).
const SMITHY_ANGLE := -2.891
## Houses along the roads out of the square: mostly homes, now and then a shop.
const ROAD_TYPES := ["house_sample", "cottage", "house_wood", "house_gable", "cottage_long", "storybook",
	"house_tall", "cottage", "house_tower", "house_sample", "shop_bakery", "cottage_long", "house_wood",
	"house_gable", "cottage", "storybook", "shop_tailor", "house_sample"]
const ROADS := ["castle_east", "orvell_station", "highlands_path"]
## Front garden: grass verge from the road edge to the fence, then the yard.
const VERGE := 1.0
const YARD := 3.5
## How far a garden bush / flower keeps from its house and the crates before
## its door (m: the bush's spread, a flower's leaves).
const BUSH_CLEAR := 1.0
const FLOWER_CLEAR := 0.6


## Kestrin's smithy: its centre (x, z) and turn, door to the square.
static func smithy_site() -> Array:
	var sq := Layout.landmark("orvell_square")
	var dir := Vector2(cos(SMITHY_ANGLE), sin(SMITHY_ANGLE))
	var c := Vector2(sq.x, sq.z) + dir * (SQUARE_FRONT + VillageKit.size("smithy").y * 0.5)
	return [c, atan2(-dir.x, -dir.y)]


## Houses with fenced front gardens along both sides of the roads leaving the
## square, between the square's ring and 160 m out; a garden gap of 3-7 m
## between neighbours. Fills `fences` with the fence pieces' transforms (their
## colliders go into kit) and `gardens` with bush and flower spots.
static func _road_houses(kit: ArchKit, centre: Vector2, placed: Array[Rect2], out: Array, fences: Array, gardens: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 6870
	var lamps := Scatter.instances("lamp")
	var pick := 0
	for road_id in ROADS:
		var r := Layout.road(road_id)
		if r.is_empty():
			continue
		var half := float(r["width"]) * 0.5
		var pts: Array = r["points"]
		for k in pts.size() - 1:
			var a := Vector2(pts[k][0], pts[k][1])
			var b := Vector2(pts[k + 1][0], pts[k + 1][1])
			var length := a.distance_to(b)
			var dir := (b - a) / length
			var nrm := Vector2(-dir.y, dir.x)
			for side in [-1.0, 1.0]:
				var s := 2.0
				while s < length - 4.0:
					var id: String = ROAD_TYPES[pick % ROAD_TYPES.size()]
					var sz := VillageKit.size(id)
					var mid := a + dir * (s + sz.x * 0.5)
					var dist := mid.distance_to(centre)
					if dist < SQUARE_FRONT + 14.0 or dist > 160.0 or s + sz.x > length:
						s += 4.0
						continue
					var p: Vector2 = mid + nrm * side * (half + VERGE + YARD + sz.y * 0.5)
					if not _try_building(kit, id, p, -nrm * side, placed, out, true):
						s += 3.0
						continue
					pick += 1
					var gap := rng.randf_range(3.0, 7.0)
					# the fence along the garden front, a gate gap before the door
					var fence_line := half + VERGE
					var from := s - gap * 0.5
					var to := s + sz.x + gap * 0.5
					var x := from
					while x + 2.06 <= to:
						var c := x + 1.03
						if absf(c - (s + sz.x * 0.5)) > 1.6:
							var at: Vector2 = a + dir * c + nrm * side * fence_line
							if _clear_of(lamps, at, 1.2) and Layout.road_distance(at) > 0.6:
								fences.append(VillageKit.found_fence(at, atan2(-dir.y, dir.x)))
						x += 2.06
					# a bush or two and a flower bed in the yard (_clear_gardens
					# keeps them off every building and its crates)
					for j in rng.randi_range(1, 2):
						var along := s + rng.randf_range(0.6, sz.x - 0.6)
						if absf(along - (s + sz.x * 0.5)) < 1.4:
							continue
						gardens.append(["bush", a + dir * along + nrm * side * (fence_line + rng.randf_range(1.2, YARD - 0.8)), rng.randf() * TAU, rng.randf_range(2.2, 3.0)])
					for j in 6:
						var along := s + rng.randf_range(0.4, sz.x - 0.4)
						if absf(along - (s + sz.x * 0.5)) < 1.2:
							continue
						gardens.append(["flower", a + dir * along + nrm * side * (fence_line + 0.5), rng.randf() * TAU, rng.randf_range(0.9, 1.3)])
					s += sz.x + gap


## The garden spots clear of every building and the crates before its door
## (VillageKit.covers): a yard's bush grew out of the next house's crates or
## plinth (2026-11-16, placement_check.gd). Filtered after all the draws, so
## everything else stays where it was.
static func _clear_gardens(gardens: Array, buildings: Array) -> Array:
	var out: Array = []
	for g: Array in gardens:
		var margin := BUSH_CLEAR if g[0] == "bush" else FLOWER_CLEAR
		var clear := true
		for b: Array in buildings:
			if not b.is_empty() and VillageKit.covers(b[0], Vector2(b[1].x, b[1].z), b[2], g[1], margin):
				clear = false
				break
		if clear:
			out.append(g)
	return out


static func _clear_of(lamps: PackedFloat32Array, at: Vector2, r: float) -> bool:
	for i in lamps.size() / 5:
		if Vector2(lamps[i * 5], lamps[i * 5 + 2]).distance_to(at) < r:
			return false
	return true


## The gardens' bushes (rooibos) and flowers (gazania, ursinia), the courtyard's plants.
static func _gardens(root: Node3D, spots: Array) -> void:
	var bushes: Array = []
	var flowers: Array = []
	for g in spots:
		var p := Layout.ground(g[1].x, g[1].y)
		(bushes if g[0] == "bush" else flowers).append([p, g[2], g[3]])
	Mats.plant(root, "GardenBush", Mats.plant_meshes("wild_rooibos_bush"), bushes, 180.0)
	var blooms: Array = Mats.plant_meshes("flower_gazania") + Mats.plant_meshes("flower_ursinia")
	Mats.plant(root, "GardenFlowers", blooms, flowers, 70.0)


## Kit building `id` at p, door toward `toward`, unless it would sit on a
## road, straddle a slope or (check_overlap) overlap a placed building
## (VillageKit). Returns whether it was built.
static func _try_building(kit: ArchKit, id: String, p: Vector2, toward: Vector2, placed: Array[Rect2], out: Array,
		check_overlap: bool = false) -> bool:
	var sz := VillageKit.size(id)
	var rot := atan2(toward.x, toward.y)
	var reach := maxf(sz.x, sz.y) * 0.5 + 1.0
	var rect := Rect2(p - Vector2(reach, reach), Vector2(reach, reach) * 2.0)
	if check_overlap:
		for r in placed:
			if r.intersects(rect):
				return false
	# the road may pass any corner of the footprint, not just its middle
	var basis := Basis(Vector3.UP, rot)
	for corner in [Vector3(0, 0, 0), Vector3(-1, 0, -1), Vector3(1, 0, -1), Vector3(-1, 0, 1), Vector3(1, 0, 1)]:
		var c: Vector3 = basis * (corner * Vector3(sz.x * 0.5, 0, sz.y * 0.5))
		if Layout.road_distance(p + Vector2(c.x, c.z)) < 1.5:
			return false
	var span := Layout.ground_span(p, sz, rot)
	if span.y - span.x > 3.0:
		return false
	placed.append(rect)
	out.append(VillageKit.found(kit, id, p, rot))
	return true


static func _lamp_post(parent: Node3D, at: Vector3) -> void:
	var kit := ArchKit.new()
	kit.box(at + Vector3(0, 1.6, 0), Vector3(0.16, 3.2, 0.16), 0.0, "metal")
	kit.box(at + Vector3(0, 3.35, 0), Vector3(0.5, 0.5, 0.5), 0.0, "glass", false)
	kit.pyramid(at + Vector3(0, 3.6, 0), Vector2(0.6, 0.6), 0.35, 0.0, "metal", 0.05)
	kit.finish(parent, Mats.materials(), "Lamp")
	Mats.lamp_light(parent, at + Vector3(0, 3.3, 0), 1.0, 8.0)


# -------------------------------------------------------------- Borin's hut

static func _borin(parent: Node3D) -> void:
	var h := Layout.landmark("borin_hut")
	if h == Vector3.INF:
		return
	var kit := ArchKit.new()
	var span := Layout.ground_span(Vector2(h.x, h.z), Vector2(10, 10))
	var fy := span.y + 0.1
	kit.cylinder(Vector3(h.x, span.x - 1.0, h.z), 4.6, fy + 3.6 - span.x + 1.0, "rubble", 18)
	kit.cone(Vector3(h.x, fy + 3.6, h.z), 4.6, 4.2, "roof_warm", 18, 1.2)
	kit.box(Vector3(h.x + 2.2, fy + 5.0, h.z - 1.5), Vector3(1.0, 4.0, 1.0), 0.0, "rubble")
	kit.box(Vector3(h.x, fy + 1.3, h.z + 4.62), Vector3(1.6, 2.6, 0.3), 0.0, "wood", false)
	kit.window(Vector3(h.x + 3.2, fy + 1.9, h.z + 3.2), Vector3(0.7, 0, 0.7), 0.8, 1.0, "timber", "glass")
	kit.window(Vector3(h.x - 3.2, fy + 1.9, h.z + 3.2), Vector3(-0.7, 0, 0.7), 0.8, 1.0, "timber", "glass")
	# pumpkin patch with a low post-and-rail fence: pumpkins of every size that
	# never overlap, a few giants among them, leaves on the ground between
	var patch := Vector2(h.x + 10.0, h.z + 4.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 280
	var placed: Array = []   # [Vector2 at, float diameter]
	for attempt in 400:
		if placed.size() >= 16:
			break
		var d := rng.randf_range(0.55, 1.0) if placed.size() >= 3 else rng.randf_range(1.25, 1.5)
		var p := patch + Vector2(rng.randf_range(-4.6, 4.6), rng.randf_range(-3.3, 3.3))
		if pow((p.x - patch.x) / 5.0, 2.0) + pow((p.y - patch.y) / 3.7, 2.0) > 1.0:
			continue
		var free := true
		for other in placed:
			if p.distance_to(other[0]) < (d + float(other[1])) * 0.55:
				free = false
				break
		if free:
			placed.append([p, d])
	var pumpkins: Array[Transform3D] = []
	for item in placed:
		var p: Vector2 = item[0]
		var d: float = item[1]
		var g := Layout.ground(p.x, p.y)
		var tilt := Basis(Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized(), rng.randf_range(0.0, 0.12))
		var squash := Vector3(d, d * rng.randf_range(0.85, 1.1), d)
		pumpkins.append(Transform3D(tilt * Basis(Vector3.UP, rng.randf() * TAU).scaled(squash), g + Vector3(0, -0.03 * d, 0)))
	var leaves: Array[Transform3D] = []
	for i in 34:
		var p := patch + Vector2(rng.randf_range(-4.7, 4.7), rng.randf_range(-3.4, 3.4))
		if pow((p.x - patch.x) / 5.2, 2.0) + pow((p.y - patch.y) / 3.9, 2.0) > 1.0:
			continue
		var g := Layout.ground(p.x, p.y)
		var tip := Basis(Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized(), rng.randf_range(0.0, 0.25))
		leaves.append(Transform3D(tip * Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.8, 1.35)), g + Vector3(0, 0.02, 0)))
	var posts: Array[Vector3] = []
	for i in 14:
		var a := TAU * i / 14.0
		var p := patch + Vector2(cos(a) * 6.0, sin(a) * 4.6)
		var g := Layout.ground(p.x, p.y)
		posts.append(g)
		kit.box(g + Vector3(0, 0.55, 0), Vector3(0.16, 1.1, 0.16), a, "timber", false)
	for i in posts.size():
		var a := posts[i]
		var b := posts[(i + 1) % posts.size()]
		var mid := (a + b) * 0.5
		var run := Vector2(b.x - a.x, b.z - a.z)
		for rail_y in [0.42, 0.86]:
			kit.box(mid + Vector3(0, rail_y, 0), Vector3(run.length() + 0.1, 0.09, 0.07), atan2(-run.y, run.x), "timber", false)
	var root := kit.finish(parent, Mats.materials(), "BorinsHut")
	Mats.lamp_light(root, Vector3(h.x, fy + 2.4, h.z + 5.5), 1.2, 9.0)
	_pumpkin_patch(root, pumpkins, leaves, rng)


## The pumpkins and their leaves as two MultiMeshes of the Blender-baked
## PumpkinMesh, each a shade apart (instance colour multiplies the skin).
static func _pumpkin_patch(parent: Node3D, xforms: Array[Transform3D], leaves: Array[Transform3D], rng: RandomNumberGenerator) -> void:
	for layer in [["Pumpkins", PumpkinMesh.mesh(), xforms], ["PumpkinLeaves", PumpkinMesh.leaf_mesh(), leaves]]:
		if layer[1] == null:
			continue
		var list: Array[Transform3D] = layer[2]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = layer[1]
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])
			var v := rng.randf_range(0.88, 1.1)
			mm.set_instance_color(i, Color(v, v * rng.randf_range(0.94, 1.04), v * rng.randf_range(0.9, 1.0)))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = String(layer[0])
		mmi.multimesh = mm
		parent.add_child(mmi)


# ------------------------------------------------------------- greenhouses

static func _greenhouses(parent: Node3D) -> void:
	var g := Layout.landmark("greenhouses")
	if g == Vector3.INF:
		return
	# Founded on a stone plinth that follows the ground; the greenhouse itself
	# is the Blender model (art/greenhouse/greenhouse_work.blend). Its glass
	# shell's plain box collider is the server's.
	var kit := ArchKit.new()
	var tops: Array[Vector3] = []
	for i in 3:
		var c := Vector2(g.x - 14.0 + i * 14.0, g.z)
		var span := Layout.ground_span(c, Vector2(9, 18))
		var fy := span.y + 0.05
		kit.box(Vector3(c.x, (span.x - 1.0 + fy + 0.6) * 0.5, c.y), Vector3(9.4, fy + 0.6 - span.x + 1.0, 18.4), 0.0, "stone")
		tops.append(Vector3(c.x, fy + 0.6, c.y))
	var root := kit.finish(parent, Mats.materials(), "Greenhouses")
	if not ResourceLoader.exists(GREENHOUSE):
		return
	for at in tops:
		var house: Node3D = (load(GREENHOUSE) as PackedScene).instantiate()
		house.name = "Greenhouse"
		root.add_child(house)
		house.global_position = at
		_greenhouse_materials(house)


const GREENHOUSE := "res://assets/models/grounds/greenhouse.glb"

## The model's slots (GH_*) painted with the site's own PBR stone and wood,
## dark green painted iron, clear sky-tinted glass, terracotta and leaves.
static func _greenhouse_materials(house: Node3D) -> void:
	var mats := Mats.materials()
	if not mats.has("gh_frame"):
		var frame := StandardMaterial3D.new()
		frame.albedo_color = Color(0.09, 0.2, 0.14)
		frame.metallic = 0.55
		frame.roughness = 0.42
		var glass := StandardMaterial3D.new()
		glass.albedo_color = Color(0.78, 0.9, 0.86, 0.16)
		glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass.roughness = 0.04
		glass.metallic = 0.2
		glass.metallic_specular = 1.0
		glass.rim_enabled = true
		glass.rim = 0.6
		glass.rim_tint = 0.8
		glass.cull_mode = BaseMaterial3D.CULL_DISABLED
		var pot := StandardMaterial3D.new()
		pot.albedo_color = Color(0.62, 0.3, 0.16)
		pot.roughness = 0.85
		var leaf := StandardMaterial3D.new()
		leaf.albedo_color = Color(0.16, 0.38, 0.12)
		leaf.roughness = 0.6
		leaf.cull_mode = BaseMaterial3D.CULL_DISABLED
		Mats.put("gh_frame", frame)
		Mats.put("gh_glass", glass)
		Mats.put("gh_pot", pot)
		Mats.put("gh_leaf", leaf)
	var by_name := {"GH_Stone": mats["stone"], "GH_Frame": mats["gh_frame"], "GH_Glass": mats["gh_glass"],
		"GH_Wood": mats["wood"], "GH_Floor": mats["cobble"], "GH_Pot": mats["gh_pot"], "GH_Leaf": mats["gh_leaf"]}
	for node in house.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i)
			if m != null and by_name.has(m.resource_name):
				mi.set_surface_override_material(i, by_name[m.resource_name])
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


# -------------------------------------------------- boathouse and lake stair

## The lake stair, from the road's end on the castle plateau down the cliff to
## the boathouse beach (2026-12-02). The old one ran straight down the
## layout's `boathouse_stairs` line at 0.3 m in 0.5: that line cannot lose the
## cliff's 56 m, so it ended 17 m over the beach on a 22 m wall. This one is a
## switchback found by a search over the terrain: straight flights rising
## LAKE_RISE over LAKE_RUN (under a body's 0.45 m step), their turns winding
## round a newel, the walking line LAKE_TURN out from its middle, so the
## treads stay within ~8 m of the cliff all the way down. LAKE_PATH[0] -> [1]
## is the plateau's paved approach from the road's end, LAKE_PATH[-1] the
## foot on the beach; BEACH_PATH goes on to the boathouse's back door.
## Every tread is a solid block founded under the lowest ground beneath it,
## parapets stand on both flanks (the turns' outer one; the newel is their
## inner), a gate arch over the head of the stair.
## lake_plan() measures it all once, on Layout's ground: the drawing here
## and the server's colliders (lake_solids(), written to the grounds' patch
## by map_solids.gd with the terrain loaded) are the same blocks.
const LAKE_PATH := [[-110.0, 80.0], [-126.0, 77.0], [-139.5, 73.9], [-150.4, 61.7], [-157.5, 77.6],
	[-161.4, 59.7], [-168.4, 72.6], [-181.7, 56.0]]
## The beach path leaves the foot straight on, between its lamp posts, and
## only then turns back for the boathouse clear of the last flight's parapet.
const BEACH_PATH := [[-181.7, 56.0], [-184.0, 53.2], [-187.5, 62.5], [-189.6, 72.4]]
const LAKE_WIDTH := 2.8
const LAKE_TURN := 2.6
const LAKE_RUN := 0.45
const LAKE_RISE := 0.36
## A turn's newel: a round drum NEWEL_R across the turn's inner side. A
## winder narrows towards its middle, and a body cannot climb a tread
## shallower than its reach to the riser above (movement.rs step_up: about
## 0.4 m at LAKE_RISE), so the drum takes the treads' steep inner ends
## (their depth is LAKE_RUN * r / LAKE_TURN) and leaves the walkable part.
const NEWEL_R := 2.2
## A tread's top over the highest ground under it, its block's foot under the
## lowest; the beach paving's slabs are longer and lower.
const LAKE_CLEAR := 0.15
const LAKE_FOUND := 1.0
const PAVE_RUN := 0.9
const PAVE_CLEAR := 0.08
## Each tread is a block of big weathered ashlar under a paler slab STAIR_CAP
## thick, overhanging the step below by STAIR_NOSE and the flanks by STAIR_LIP:
## the nosings' shadow lines and the light treads over darker risers read as
## steps from the shore.
const STAIR_CAP := 0.12
const STAIR_NOSE := 0.06
const STAIR_LIP := 0.06
## Parapets: thickness, height over the tread, the coping slab on top and its
## overhang; founded this far under the ground at their foot.
const PARAPET_T := 0.38
const PARAPET_H := 0.95
const COPING := 0.1
const COPING_LIP := 0.05
const PARAPET_FOUND := 0.6
## The gate over the head of the stair: pillars (square), arch.
const GATE_PILLAR := 0.8
const GATE_SPRING := 2.7
## The boathouse (VillageKit's kit building, built by build_village_kit.py) on
## the beach, its water gate and slip to the lake (+z); the jetty beside it.
const BOATHOUSE := "boathouse"
const BOATHOUSE_AT := Vector2(-192.0, 78.6)
const JETTY_X := -185.6
const JETTY_Z := Vector2(82.6, 101.0)
const JETTY_WIDTH := 2.4
const JETTY_TOP := 1.2
const SLIP_END := 91.0
const SLIP_FOOT := -0.9
const SLIP_WIDTH := 3.0

const QUAD_OVERLAP := 0.015

static var _lake_plan: Dictionary = {}


static func _boathouse(parent: Node3D) -> void:
	var plan := lake_plan()
	if plan.is_empty():
		return
	var kit := ArchKit.new()
	for t: Dictionary in plan["treads"]:
		_draw_tread(kit, t)
	for n: Dictionary in plan["newels"]:
		_draw_newel(kit, n)
	_draw_gate(kit, plan["gate"])
	for post: Dictionary in plan["posts"]:
		_draw_post(kit, post)
	var house: Array = VillageKit.found(kit, BOATHOUSE, BOATHOUSE_AT, 0.0)
	_draw_jetty(kit, plan)
	var mats := Mats.materials().duplicate()
	mats.merge(_stair_materials())
	var root := kit.finish(parent, mats, "Boathouse")
	if not house.is_empty():
		VillageKit.place(root, [house], mats)
	for at: Vector3 in plan["lamps"]:
		Mats.lamp_light(root, at, 0.9, 7.5)


## The lake stair, its beach paving, the jetty and the slip measured on the
## ground, once: {treads: [{q: corners (back left, back right, front right,
## front left), top, low, kind: "path" | "flight" | "turn", sides: the flanks
## with a parapet (1 left, -1 right), nose: [behind, ahead]}], newels: [{c,
## r, low, top}], gate: {at (the head's middle on the first tread), d, n,
## top, low}, posts: the foot's two lamp posts [{at, low}], lamps (light
## positions), jetty / slip floors}. {} with no ground to measure.
static func lake_plan() -> Dictionary:
	if not _lake_plan.is_empty():
		return _lake_plan
	if is_nan(Layout.height_at(LAKE_PATH[0][0], LAKE_PATH[0][1])):
		return {}
	var line := _walk_line(LAKE_PATH, LAKE_TURN, LAKE_RUN)
	var treads := _treads(line["samples"], LAKE_CLEAR, LAKE_RISE)
	var turn_treads := {}
	for t: Dictionary in treads:
		var turn: int = t["turn"]
		t["kind"] = "path" if int(t["leg"]) == 0 else ("turn" if turn >= 0 else "flight")
		if t["kind"] == "flight":
			t["sides"] = [1, -1]
		elif t["kind"] == "turn":
			# the outer flank: away from the newel (a left turn's middle is on
			# the left)
			t["sides"] = [-int(signf(float(line["turns"][turn][1])))]
			if not turn_treads.has(turn):
				turn_treads[turn] = []
			turn_treads[turn].append(t)
		else:
			t["sides"] = []
	var newels: Array = []
	for turn: int in turn_treads:
		var c: Vector2 = line["turns"][turn][0]
		var r := NEWEL_R
		var top := -INF
		for t: Dictionary in turn_treads[turn]:
			top = maxf(top, float(t["top"]))
		var low := INF
		for k in 12:
			var o := Vector2.from_angle(TAU * k / 12.0) * r
			low = minf(low, Layout.height_at(c.x + o.x, c.y + o.y))
		newels.append({"c": c, "r": r, "low": low - PARAPET_FOUND, "top": top + PARAPET_H + 0.35})
	# the gate over the first flight's first tread; lamp posts by the foot
	var first: Dictionary = {}
	for t: Dictionary in treads:
		if t["kind"] != "path":
			first = t
			break
	var fq: PackedVector2Array = first["q"]
	var gd := ((fq[2] + fq[3]) * 0.5 - (fq[0] + fq[1]) * 0.5).normalized()
	var gate_at := (fq[0] + fq[1]) * 0.5
	var gate := {"at": gate_at, "d": gd, "n": Vector2(-gd.y, gd.x), "top": float(first["top"])}
	var gate_low := INF
	for s: float in [-1.0, 1.0]:
		var p: Vector2 = gate_at + gate["n"] * s * (LAKE_WIDTH * 0.5 + GATE_PILLAR * 0.5)
		gate_low = minf(gate_low, _ground_min(p, GATE_PILLAR))
	gate["low"] = gate_low - PARAPET_FOUND
	var last: Dictionary = treads[-1]
	var lq: PackedVector2Array = last["q"]
	var posts: Array = []
	for corner: Vector2 in [lq[2] + (lq[2] - lq[3]).normalized() * 0.45, lq[3] + (lq[3] - lq[2]).normalized() * 0.45]:
		posts.append({"at": corner, "top": float(last["top"]), "low": _ground_min(corner, 0.6) - PARAPET_FOUND})
	# the beach paving to the boathouse's back door
	var beach := _treads(_walk_line(BEACH_PATH, 0.0, PAVE_RUN)["samples"], PAVE_CLEAR, LAKE_RISE)
	for t: Dictionary in beach:
		t["kind"] = "pave"
		t["sides"] = []
	treads.append_array(beach)
	var lamps: Array = []
	lamps.append(Vector3(gate_at.x, float(gate["top"]) + GATE_SPRING + 0.6, gate_at.y) + Vector3(gd.x, 0, gd.y) * 0.1)
	for i in newels.size():
		if i % 2 == 1:
			var n: Dictionary = newels[i]
			lamps.append(Vector3(n["c"].x, float(n["top"]) + 0.75, n["c"].y))
	for p: Dictionary in posts:
		lamps.append(Vector3(p["at"].x, float(p["top"]) + 1.75, p["at"].y))
	lamps.append(Vector3(JETTY_X, JETTY_TOP + 3.0, JETTY_Z.y - 0.6))
	_lake_plan = {"treads": treads, "newels": newels, "gate": gate, "posts": posts, "lamps": lamps}
	return _lake_plan


## The walking line of polyline `pts`, its turns (over 8 degrees) rounded to
## radius `turn` (0: sharp corners): {samples: [[position, direction, turn
## index or -1, leg]] about `run` apart along it (the end point last), turns:
## [[middle, deviation]]}.
static func _walk_line(pts: Array, turn: float, run: float) -> Dictionary:
	var out: Array = []
	var turns: Array = []
	var cur := _xz(pts[0])
	for i in range(1, pts.size()):
		var b := _xz(pts[i])
		var end := b
		var arc: Array = []
		if i < pts.size() - 1 and turn > 0.0:
			var u := (b - _xz(pts[i - 1])).normalized()
			var v := (_xz(pts[i + 1]) - b).normalized()
			var dev := atan2(u.cross(v), u.dot(v))
			if absf(dev) > deg_to_rad(8.0):
				end = b - u * turn * tan(absf(dev) * 0.5)
				var centre := end + Vector2(-u.y, u.x) * signf(dev) * turn
				arc = [centre, (end - centre).angle(), dev]
		var length := cur.distance_to(end)
		if length > 0.05:
			var d := (end - cur) / length
			var n := maxi(1, roundi(length / run))
			for k in n:
				out.append([cur + d * length * k / n, d, -1, i - 1])
		cur = end
		if not arc.is_empty():
			var centre: Vector2 = arc[0]
			var a0: float = arc[1]
			var dev: float = arc[2]
			var m := maxi(1, roundi(turn * absf(dev) / run))
			for k in m:
				var ang := a0 + dev * k / m
				out.append([centre + Vector2.from_angle(ang) * turn, Vector2(-sin(ang), cos(ang)) * signf(dev), turns.size(), i])
			turns.append([centre, dev])
			cur = centre + Vector2.from_angle(a0 + dev) * turn
	out.append([cur, (cur - _xz(pts[-2])).normalized(), -1, pts.size() - 2])
	return {"samples": out, "turns": turns}


## A tread between each two samples of a walking line: its corners, its top
## (`clear` over the highest ground under it, but never more than `rise` under
## the one before: where the ground falls faster the flight stands proud of
## it) and the lowest ground under it; the nosings where a neighbour is lower.
static func _treads(samples: Array, clear: float, rise: float) -> Array:
	var out: Array = []
	var prev := INF
	for k in samples.size() - 1:
		var p: Vector2 = samples[k][0]
		var q: Vector2 = samples[k + 1][0]
		var np: Vector2 = _left(samples[k][1]) * LAKE_WIDTH * 0.5
		var nq: Vector2 = _left(samples[k + 1][1]) * LAKE_WIDTH * 0.5
		var quad := PackedVector2Array([p + np, p - np, q - nq, q + nq])
		var lo := INF
		var hi := -INF
		for i in 4:
			for f: float in [0.0, 0.25, 0.5, 0.75]:
				var h := Layout.height_at(quad[i].lerp(quad[(i + 1) % 4], f).x, quad[i].lerp(quad[(i + 1) % 4], f).y)
				lo = minf(lo, h)
				hi = maxf(hi, h)
		var mid := (p + q) * 0.5
		var hm := Layout.height_at(mid.x, mid.y)
		lo = minf(lo, hm)
		hi = maxf(hi, hm)
		var top := hi + clear
		if prev != INF and prev - top > rise:
			top = prev - rise
		prev = top
		out.append({"q": quad, "top": top, "low": lo, "turn": samples[k][2], "leg": samples[k][3]})
	for i in out.size():
		var top: float = out[i]["top"]
		var behind := i > 0 and float(out[i - 1]["top"]) < top - 0.02
		var ahead := i + 1 < out.size() and float(out[i + 1]["top"]) < top - 0.02
		out[i]["nose"] = [STAIR_NOSE if behind else 0.0, STAIR_NOSE if ahead else 0.0]
	return out


## A tread: its block from under the ground to under the slab, the slab nosed
## over a lower neighbour and lipped over the flanks, and its parapets.
static func _draw_tread(kit: ArchKit, t: Dictionary) -> void:
	var q: PackedVector2Array = t["q"]
	var top: float = t["top"]
	var low: float = float(t["low"]) - (0.3 if t["kind"] == "pave" else LAKE_FOUND)
	var cap := STAIR_CAP if t["kind"] != "pave" else 0.1
	_prism(kit, q, low, top - cap, "ashlar")
	var back := ((q[0] + q[1]) * 0.5 - (q[2] + q[3]) * 0.5).normalized()
	var nose: Array = t["nose"]
	var slab := PackedVector2Array([
		q[0] + back * float(nose[0]) + (q[0] - q[1]).normalized() * STAIR_LIP,
		q[1] + back * float(nose[0]) + (q[1] - q[0]).normalized() * STAIR_LIP,
		q[2] - back * float(nose[1]) + (q[2] - q[3]).normalized() * STAIR_LIP,
		q[3] - back * float(nose[1]) + (q[3] - q[2]).normalized() * STAIR_LIP])
	_prism(kit, slab, top - cap, top, "tread")
	for side: int in t["sides"]:
		var wall := _parapet_quad(q, side)
		var foot := _ground_min((wall[0] + wall[2]) * 0.5, PARAPET_T) - PARAPET_FOUND
		_prism(kit, wall, foot, top + PARAPET_H, "ashlar")
		_prism(kit, _grow(wall, COPING_LIP), top + PARAPET_H, top + PARAPET_H + COPING, "tread")


## The parapet's footprint along one flank of tread corners `q` (1 left, -1
## right): the flank's edge and the same pushed PARAPET_T outwards.
static func _parapet_quad(q: PackedVector2Array, side: int) -> PackedVector2Array:
	var a := q[0] if side > 0 else q[1]
	var b := q[3] if side > 0 else q[2]
	var out_a := (q[0] - q[1]).normalized() * float(side)
	var out_b := (q[3] - q[2]).normalized() * float(side)
	return PackedVector2Array([a, b, b + out_b * PARAPET_T, a + out_a * PARAPET_T])


## A turn's newel: the round core the turn winds about, its coping and a
## lantern on top.
static func _draw_newel(kit: ArchKit, n: Dictionary) -> void:
	var c: Vector2 = n["c"]
	var r: float = n["r"]
	var low: float = n["low"]
	var top: float = n["top"]
	kit.cylinder(Vector3(c.x, low, c.y), r, top - low, "ashlar", 20)
	kit.cylinder(Vector3(c.x, top, c.y), r + COPING_LIP * 2.0, COPING, "tread", 20)
	_lantern(kit, Vector3(c.x, top + COPING, c.y))


## The head of the stair: two pillars at the parapets' start and a round arch
## of voussoirs between them, a lantern hung from the keystone.
static func _draw_gate(kit: ArchKit, g: Dictionary) -> void:
	var at: Vector2 = g["at"]
	var d: Vector2 = g["d"]
	var n: Vector2 = g["n"]
	var top: float = g["top"]
	var low: float = g["low"]
	var rot := atan2(-d.y, d.x)
	var half := LAKE_WIDTH * 0.5 + GATE_PILLAR * 0.5
	for s: float in [-1.0, 1.0]:
		var p := at + n * s * half
		kit.box(Vector3(p.x, (low + top + GATE_SPRING) * 0.5, p.y), Vector3(GATE_PILLAR, top + GATE_SPRING - low, GATE_PILLAR), rot, "ashlar")
		kit.box(Vector3(p.x, top + GATE_SPRING + 0.08, p.y), Vector3(GATE_PILLAR + 0.12, 0.16, GATE_PILLAR + 0.12), rot, "tread")
	# the arch: voussoirs round a half circle from pillar to pillar
	var across := Vector3(n.x, 0.0, n.y)
	var along := Vector3(d.x, 0.0, d.y)
	var centre := Vector3(at.x, top + GATE_SPRING + 0.16, at.y)
	var radius := half
	var count := 11
	for k in count:
		var a := PI * (k + 0.5) / count
		var radial := across * cos(a) + Vector3.UP * sin(a)
		var tangent := -across * sin(a) + Vector3.UP * cos(a)
		var depth := 0.62 if k == count / 2 else 0.5
		var size := Vector3(radius * PI / count + 0.03, 0.62 if k == count / 2 else 0.5, depth)
		kit.obox(centre + radial * (radius - 0.02), size, Basis(tangent, radial, along), "tread" if k == count / 2 else "ashlar")
	_lantern(kit, centre + Vector3.UP * (radius - 0.65), false)


## A lamp post at the stair's foot.
static func _draw_post(kit: ArchKit, p: Dictionary) -> void:
	var at: Vector2 = p["at"]
	var low: float = p["low"]
	var top: float = float(p["top"]) + 1.1
	kit.box(Vector3(at.x, (low + top) * 0.5, at.y), Vector3(0.6, top - low, 0.6), 0.0, "ashlar")
	kit.box(Vector3(at.x, top + 0.05, at.y), Vector3(0.72, 0.1, 0.72), 0.0, "tread")
	_lantern(kit, Vector3(at.x, top + 0.1, at.y))


## A small iron lantern standing on `base` (or hanging from it): glass box,
## pyramid cap, a finial.
static func _lantern(kit: ArchKit, base: Vector3, standing: bool = true) -> void:
	var foot := base if standing else base - Vector3.UP * 0.5
	kit.box(foot + Vector3(0, 0.04, 0), Vector3(0.36, 0.08, 0.36), 0.0, "metal")
	kit.box(foot + Vector3(0, 0.3, 0), Vector3(0.28, 0.44, 0.28), 0.0, "glass", false)
	kit.pyramid(foot + Vector3(0, 0.52, 0), Vector2(0.34, 0.34), 0.24, 0.0, "metal", 0.03)
	if not standing:
		kit.box(foot + Vector3(0, 0.66, 0), Vector3(0.04, 0.3, 0.04), 0.0, "metal")


## The jetty beside the boathouse out over the lake, on posts to the lake bed,
## bollards and a lamp at its end; the slip out of the water gate, its planks
## sloping into the water between two runners.
static func _draw_jetty(kit: ArchKit, _plan: Dictionary) -> void:
	var length := JETTY_Z.y - JETTY_Z.x
	var boards := int(length / 0.5)
	for k in boards:
		var z := JETTY_Z.x + (k + 0.5) * length / boards
		kit.box(Vector3(JETTY_X, JETTY_TOP - 0.06, z), Vector3(JETTY_WIDTH, 0.1, length / boards - 0.03), 0.0, "wood")
	for sx: float in [-1.0, 1.0]:
		kit.box(Vector3(JETTY_X + sx * (JETTY_WIDTH * 0.5 - 0.12), JETTY_TOP - 0.22, (JETTY_Z.x + JETTY_Z.y) * 0.5), Vector3(0.18, 0.22, length), 0.0, "timber")
	var z := JETTY_Z.x + 0.4
	while z < JETTY_Z.y:
		for sx: float in [-1.0, 1.0]:
			var x := JETTY_X + sx * (JETTY_WIDTH * 0.5 - 0.05)
			var bed := Layout.height_at(x, z)
			var foot := (bed if not is_nan(bed) else -16.0) - 0.5
			kit.box(Vector3(x, (foot + JETTY_TOP + 0.35) * 0.5, z), Vector3(0.24, JETTY_TOP + 0.35 - foot, 0.24), 0.0, "timber")
		z += 3.0
	var post := Vector3(JETTY_X, JETTY_TOP, JETTY_Z.y - 0.6)
	kit.box(post + Vector3(0.9, 1.5, 0), Vector3(0.14, 3.0, 0.14), 0.0, "metal")
	_lantern(kit, post + Vector3(0.9, 3.0, 0))
	# the slip
	var floor_y := _slip_top()
	var slip_from := BOATHOUSE_AT.y + VillageKit.size(BOATHOUSE).y * 0.5
	var run := SLIP_END - slip_from
	var pitch := atan2(floor_y - SLIP_FOOT, run)
	var mid := Vector3(BOATHOUSE_AT.x, (floor_y + SLIP_FOOT) * 0.5 - 0.06, (slip_from + SLIP_END) * 0.5)
	var basis := Basis(Vector3.RIGHT, pitch)
	kit.obox(mid, Vector3(SLIP_WIDTH, 0.12, run / cos(pitch)), basis, "wood")
	for sx: float in [-1.0, 1.0]:
		kit.obox(mid + Vector3(sx * (SLIP_WIDTH * 0.5 + 0.1), 0.05, 0), Vector3(0.2, 0.26, run / cos(pitch)), basis, "timber")


## The boathouse's floor, where its slip starts.
static func _slip_top() -> float:
	var sz := VillageKit.size(BOATHOUSE)
	return Layout.ground_span(BOATHOUSE_AT, sz + Vector2(1.0, 1.0)).y + 0.15


## The lake stair's surfaces (merged over the shared set for the boathouse
## batch): the treads' and copings' pale sandstone, the blocks' big ashlar.
static func _stair_materials() -> Dictionary:
	return {
		"tread": PBR.surface("medieval_blocks_03", Color(0.9, 0.88, 0.84), {"metres": 2.0}),
		"ashlar": PBR.surface("large_sandstone_blocks_01", Color(0.7, 0.68, 0.64), {"metres": 4.5}),
	}


## The server's colliders for all of it (the grounds' patch, map_solids.gd):
## {boxes, remove}. Treads and floors are ground; parapets, newels, the gate's
## pillars, posts and the boathouse are obstacles. `remove` takes out the old
## world's straight stair, boathouse and jetty. {} with no ground to measure.
static func lake_solids(box: Callable) -> Dictionary:
	var plan := lake_plan()
	if plan.is_empty():
		return {}
	var boxes: Array = []
	for t: Dictionary in plan["treads"]:
		var q: PackedVector2Array = t["q"]
		var top: float = t["top"]
		var low: float = float(t["low"]) - (0.3 if t["kind"] == "pave" else LAKE_FOUND)
		# a winding tread is a wedge: three strips across it, each boxed on
		# its own middle's length
		var strips := 3 if t["kind"] == "turn" else 1
		for j in strips:
			var f0 := float(j) / strips
			var f1 := float(j + 1) / strips
			var strip := PackedVector2Array([q[0].lerp(q[1], f0), q[0].lerp(q[1], f1), q[3].lerp(q[2], f1), q[3].lerp(q[2], f0)])
			boxes.append(_quad_box(box, strip, low, top, false, "lake stair %s" % t["kind"]))
		var sides: Array = t["sides"]
		for side: int in sides:
			var wall := _parapet_quad(q, side)
			var foot := _ground_min((wall[0] + wall[2]) * 0.5, PARAPET_T) - PARAPET_FOUND
			boxes.append(_quad_box(box, wall, foot, top + PARAPET_H + COPING, true, "lake stair parapet"))
	for n: Dictionary in plan["newels"]:
		var c: Vector2 = n["c"]
		# an octagon round the drawn drum (faces just inside it): four bars,
		# each two opposite faces long
		var a := float(n["r"]) * 0.97
		for k in 4:
			boxes.append(box.call(Vector3(c.x, (float(n["low"]) + float(n["top"])) * 0.5, c.y),
				Vector3(a, (float(n["top"]) - float(n["low"])) * 0.5, a * tan(PI / 8.0)), 45.0 * k, "lake stair newel", true))
	var g: Dictionary = plan["gate"]
	var gd: Vector2 = g["d"]
	for s: float in [-1.0, 1.0]:
		var p: Vector2 = g["at"] + g["n"] * s * (LAKE_WIDTH * 0.5 + GATE_PILLAR * 0.5)
		var hi := float(g["top"]) + GATE_SPRING + 0.16
		boxes.append(box.call(Vector3(p.x, (float(g["low"]) + hi) * 0.5, p.y), Vector3(GATE_PILLAR * 0.5, (hi - float(g["low"])) * 0.5, GATE_PILLAR * 0.5),
			rad_to_deg(atan2(-gd.y, gd.x)), "lake stair gate pillar", true))
	for p: Dictionary in plan["posts"]:
		var at: Vector2 = p["at"]
		var hi := float(p["top"]) + 1.2
		boxes.append(box.call(Vector3(at.x, (float(p["low"]) + hi) * 0.5, at.y), Vector3(0.3, (hi - float(p["low"])) * 0.5, 0.3), 0.0, "lake stair post", true))
	# the boathouse: its plinth and the kit's colliders (the walls' box, the
	# roof's and crates' hulls as their bounds)
	var m: Dictionary = VillageKit.manifest().get(BOATHOUSE, {})
	var sz := VillageKit.size(BOATHOUSE)
	var span := Layout.ground_span(BOATHOUSE_AT, sz + Vector2(1.0, 1.0))
	var floor_y := span.y + 0.15
	boxes.append(box.call(Vector3(BOATHOUSE_AT.x, (span.x - 1.0 + floor_y) * 0.5, BOATHOUSE_AT.y),
		Vector3(sz.x * 0.5 + 0.3, (floor_y - span.x + 1.0) * 0.5, sz.y * 0.5 + 0.3), 0.0, "boathouse plinth", false))
	var cols: Dictionary = m.get("colliders", {})
	for b: Array in cols.get("boxes", []):
		boxes.append(box.call(Vector3(BOATHOUSE_AT.x + float(b[0]), floor_y + float(b[1]), BOATHOUSE_AT.y + float(b[2])),
			Vector3(float(b[3]), float(b[4]), float(b[5])) * 0.5, 0.0, "boathouse", true))
	for hull: Array in cols.get("hulls", []):
		var lo := Vector3(INF, INF, INF)
		var hi := Vector3(-INF, -INF, -INF)
		for p: Array in hull:
			var v := Vector3(float(p[0]), float(p[1]), float(p[2]))
			lo = lo.min(v)
			hi = hi.max(v)
		boxes.append(box.call(Vector3(BOATHOUSE_AT.x, floor_y, BOATHOUSE_AT.y) + (lo + hi) * 0.5, (hi - lo) * 0.5, 0.0, "boathouse roof", true))
	# the jetty's deck (ground) and the slip, stepped
	var length := JETTY_Z.y - JETTY_Z.x
	boxes.append(box.call(Vector3(JETTY_X, JETTY_TOP - 0.2, (JETTY_Z.x + JETTY_Z.y) * 0.5), Vector3(JETTY_WIDTH * 0.5, 0.2, length * 0.5), 0.0, "jetty deck", false))
	var slip_top := _slip_top()
	var slip_from := BOATHOUSE_AT.y + sz.y * 0.5
	var steps := int((SLIP_END - slip_from) / 0.5)
	for k in steps:
		var z0 := slip_from + k * (SLIP_END - slip_from) / steps
		var z1 := slip_from + (k + 1) * (SLIP_END - slip_from) / steps
		var y := lerpf(slip_top, SLIP_FOOT, (z1 - slip_from) / (SLIP_END - slip_from))
		boxes.append(box.call(Vector3(BOATHOUSE_AT.x, y - 0.3, (z0 + z1) * 0.5), Vector3(SLIP_WIDTH * 0.5, 0.3, (z1 - z0) * 0.5), 0.0, "boathouse slip", false))
	var remove := [{"note": "the old world's straight lake stair, its boathouse and jetty (redrawn as the switchback, the kit boathouse and the new jetty)",
		"min": [-195.5, -1.0, 62.0], "max": [-109.0, 60.0, 94.0]}]
	return {"boxes": boxes, "remove": remove}


## A collider box over quad `q` (four corners in order) from y0 to y1: centred
## on it, its length the mean of the two long edges, turned along them, and
## QUAD_OVERLAP longer and wider each way: the patch rounds to 1 cm, and
## neighbouring treads' boxes rounded short left millimetre gaps a ray down
## fell through to the ground.
static func _quad_box(box: Callable, q: PackedVector2Array, y0: float, y1: float, obstacle: bool, note: String) -> Dictionary:
	var back := (q[0] + q[1]) * 0.5
	var front := (q[2] + q[3]) * 0.5
	var d := (front - back).normalized()
	var length := (q[0].distance_to(q[3]) + q[1].distance_to(q[2])) * 0.5
	var width := ((q[0].distance_to(q[1]) + q[3].distance_to(q[2])) * 0.5)
	var c := (back + front) * 0.5
	return box.call(Vector3(c.x, (y0 + y1) * 0.5, c.y), Vector3(length * 0.5 + QUAD_OVERLAP, (y1 - y0) * 0.5, width * 0.5 + QUAD_OVERLAP),
		rad_to_deg(atan2(-d.y, d.x)), note, obstacle)


## A prism standing on quad `q` (x, z corners in order) from y0 to y1.
static func _prism(kit: ArchKit, q: PackedVector2Array, y0: float, y1: float, key: String) -> void:
	var c := (q[0] + q[1] + q[2] + q[3]) * 0.25
	var inside := Vector3(c.x, (y0 + y1) * 0.5, c.y)
	var lo: Array[Vector3] = []
	var hi: Array[Vector3] = []
	for p in q:
		lo.append(Vector3(p.x, y0, p.y))
		hi.append(Vector3(p.x, y1, p.y))
	kit.quad(key, hi[0], hi[1], hi[2], hi[3], inside)
	for i in 4:
		var j := (i + 1) % 4
		kit.quad(key, lo[i], lo[j], hi[j], hi[i], inside)


## Quad `q` (near right-angled) grown by `by` on every side.
static func _grow(q: PackedVector2Array, by: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in 4:
		var a := (q[i] - q[(i + 3) % 4]).normalized()
		var b := (q[i] - q[(i + 1) % 4]).normalized()
		out.append(q[i] + (a + b).normalized() * by * sqrt(2.0))
	return out


## The lowest ground within `size` of `at` (a square's corners and middle).
static func _ground_min(at: Vector2, size: float) -> float:
	var lo := Layout.height_at(at.x, at.y)
	for o: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var p := at + o * size * 0.5
		lo = minf(lo, Layout.height_at(p.x, p.y))
	return lo


static func _xz(p: Array) -> Vector2:
	return Vector2(float(p[0]), float(p[1]))


## The left of direction d (x, z): the side a turn to the left winds about.
static func _left(d: Vector2) -> Vector2:
	return Vector2(-d.y, d.x)


# ------------------------------------------------------------------ station

static func _station(parent: Node3D) -> void:
	var s := Layout.landmark("station")
	if s == Vector3.INF:
		return
	var kit := ArchKit.new()
	var fy := s.y + 0.9
	kit.box(Vector3(s.x, fy - 1.5, s.z), Vector3(6.0, 3.0, 70.0), 0.0, "stone")
	kit.box(Vector3(s.x - 0.0, fy + 0.02, s.z), Vector3(5.6, 0.06, 69.6), 0.0, "cobble", false)
	for sx in [6.0, 7.5]:
		kit.box(Vector3(s.x + sx, s.y + 0.1, s.z), Vector3(0.12, 0.15, 220.0), 0.0, "metal", false)
	for k in 70:
		kit.box(Vector3(s.x + 6.75, s.y - 0.02, s.z - 108.0 + k * 3.1), Vector3(2.4, 0.16, 0.3), 0.0, "timber", false)
	cottage(kit, Vector2(s.x - 7.5, s.z), PI * 0.5, 14.0, 7.0, 1, "roof")
	for k in 3:
		kit.box(Vector3(s.x + 2.2, fy + 1.6, s.z - 20.0 + k * 20.0), Vector3(0.25, 3.2, 0.25), 0.0, "metal")
	kit.box(Vector3(s.x + 1.0, fy + 3.3, s.z), Vector3(3.4, 0.2, 46.0), 0.0, "roof")
	var root := kit.finish(parent, Mats.materials(), "OrvellStation")
	for k in 3:
		Mats.lamp_light(root, Vector3(s.x + 1.0, fy + 3.0, s.z - 20.0 + k * 20.0), 0.9, 9.0)


# ------------------------------------------------------- broom-sport pitch

## The broom-sport pitch as a stone arena (world overhaul step 7, the user's
## pick): an oval field (PITCH_SHORT x PITCH_LONG half-axes) ringed by ten
## stepped stone terraces with an arcaded back wall hung with banners in the
## four colours, three ring hoops at each end on carved stone pillars, and
## chalk lines: the oval, the centre circle and line, the scoring arcs.
const PITCH_LONG := 70.0
const PITCH_SHORT := 30.0
## Terraces: their depth, rows and the gap between the field and the first row.
const TERRACE_DEPTH := 12.0
const TERRACE_ROWS := 10
const TERRACE_GAP := 6.0
const PITCH_CLOTHS := ["cloth_red", "cloth_yellow", "cloth_blue", "cloth_green"]


static func _skyring(parent: Node3D) -> void:
	var q := Layout.landmark("skyring")
	if q == Vector3.INF:
		return
	var kit := ArchKit.new()
	_pitch_hoops(kit, q)
	_pitch_terraces(kit, q)
	var root := kit.finish(parent, Mats.materials(), "SkyringPitch")
	_pitch_lines(root, q)


## The point on the field's oval at angle a, pushed `out` metres beyond it.
static func _pitch_oval(q: Vector3, a: float, out: float) -> Vector2:
	return Vector2(q.x + cos(a) * (PITCH_SHORT + out), q.z + sin(a) * (PITCH_LONG + out))


## Three gilded ring hoops per end (14 / 17 / 14 m) on carved stone pillars.
static func _pitch_hoops(kit: ArchKit, q: Vector3) -> void:
	for end in [-1, 1]:
		for k in 3:
			var x: float = q.x + (k - 1) * 9.0
			var z: float = q.z + end * PITCH_LONG
			var g := Layout.ground(x, z)
			var hgt: float = [14.0, 17.0, 14.0][k]
			kit.box(g + Vector3(0, 0.4, 0), Vector3(2.4, 1.4, 2.4), 0.0, "trim")
			kit.cylinder(g + Vector3(0, 1.1, 0), 0.75, hgt - 2.0, "stone", 12, true, 0.5)
			kit.cylinder(g + Vector3(0, hgt - 1.0, 0), 0.7, 0.6, "trim", 12, false)
			_pitch_ring(kit, g + Vector3(0, hgt + 2.4, 0), Vector3(0, 0, 1), 2.4, 0.2, "gold")


## A torus: ring of radius R and tube radius r round `c`, its plane normal `axis`
## (drawn only: players fly through the hoops).
static func _pitch_ring(kit: ArchKit, c: Vector3, axis: Vector3, R: float, r: float, key: String, seg: int = 28, tseg: int = 8) -> void:
	var u := axis.cross(Vector3.UP).normalized()
	if u.length() < 0.5:
		u = Vector3.RIGHT
	var v := axis.cross(u).normalized()
	var pt := func(i: int, j: int) -> Vector3:
		var dir := u * cos(TAU * i / seg) + v * sin(TAU * i / seg)
		return c + dir * (R + r * cos(TAU * j / tseg)) + axis * (r * sin(TAU * j / tseg))
	# Smooth-shaded: each vertex takes the tube's own normal (from the nearest
	# point on the core circle), as Blender's Shade Smooth would. With a face
	# normal per quad the 28 x 8 facets showed as flat gold panels (2026-11-09).
	var tube_normal := func(p: Vector3) -> Vector3:
		var w := p - c
		var in_plane := w - axis * w.dot(axis)
		return (p - (c + in_plane.normalized() * R)).normalized()
	for i in seg:
		var core := c + (u * cos(TAU * (i + 0.5) / seg) + v * sin(TAU * (i + 0.5) / seg)) * R
		for j in tseg:
			kit.quad(key, pt.call(i, j), pt.call(i + 1, j), pt.call(i + 1, j + 1), pt.call(i, j + 1), core, tube_normal)


## Stone terraces all round the oval in straight segments tangent to it, each
## founded on the lowest ground under it, an arcaded back wall behind, a banner
## in every fifth bay.
static func _pitch_terraces(kit: ArchKit, q: Vector3) -> void:
	var n := 40
	for i in n:
		var p0 := _pitch_oval(q, TAU * i / n, TERRACE_GAP)
		var p1 := _pitch_oval(q, TAU * (i + 1) / n, TERRACE_GAP)
		var mid := (p0 + p1) * 0.5
		var along := p1 - p0
		var length := along.length() + 0.4
		var outward := Vector2(along.y, -along.x).normalized()
		if outward.dot(mid - Vector2(q.x, q.z)) < 0:
			outward = -outward
		var rot := atan2(-along.y, along.x)
		var span := Layout.ground_span(mid + outward * TERRACE_DEPTH * 0.5, Vector2(length, TERRACE_DEPTH), rot)
		var floor_y := span.y + 0.1
		var depth := TERRACE_DEPTH / TERRACE_ROWS
		for k in TERRACE_ROWS:
			var c2 := mid + outward * (depth * (k + 0.5))
			var hgt := 0.5 + k * 0.55
			kit.box(Vector3(c2.x, (span.x - 0.5 + floor_y + hgt) * 0.5, c2.y), Vector3(length, floor_y + hgt - span.x + 0.5, depth), rot, "stone")
		var back := mid + outward * (TERRACE_DEPTH + 0.3)
		var wall_top := floor_y + 0.5 + TERRACE_ROWS * 0.55 + 2.0
		kit.box(Vector3(back.x, (span.x - 0.5 + wall_top) * 0.5, back.y), Vector3(length, wall_top - span.x + 0.5, 0.6), rot, "stone")
		var n3 := Vector3(outward.x, 0, outward.y)
		kit.window(Vector3(back.x, wall_top - 2.6, back.y) - n3 * 0.32, -n3, 1.6, 2.4, "trim", "dark")
		kit.box(Vector3(back.x, wall_top + 0.5, back.y), Vector3(length, 1.0, 1.0), rot, "trim")
		if i % 5 == 0:
			var size := Vector3(1.4, 3.4, 0.05) if absf(n3.z) > absf(n3.x) else Vector3(0.05, 3.4, 1.4)
			kit.box(Vector3(back.x, wall_top - 2.0, back.y) - n3 * 0.36, size, 0.0, PITCH_CLOTHS[(i / 5) % 4], false)


## Chalk lines (the oval, the centre circle and line, the scoring arcs) drawn
## into one texture and projected onto the field by a Decal: a strip draped on
## the terrain dipped under the far terrain's coarser LOD and showed dashed.
const PITCH_LINE_PX := 14.0   # texels per metre


static func _pitch_lines(root: Node3D, q: Vector3) -> void:
	var size := Vector2(PITCH_SHORT * 2.0 + 2.0, PITCH_LONG * 2.0 + 2.0)
	var img := Image.create(int(size.x * PITCH_LINE_PX), int(size.y * PITCH_LINE_PX), false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 0))
	var lines: Array = []
	var oval: Array = []
	for i in 193:
		oval.append(_pitch_oval(Vector3.ZERO, TAU * i / 192.0, 0.0))
	lines.append([oval, 0.35])
	var circle: Array = []
	for i in 49:
		circle.append(Vector2(cos(TAU * i / 48.0), sin(TAU * i / 48.0)) * 6.0)
	lines.append([circle, 0.3])
	lines.append([[Vector2(-PITCH_SHORT, 0), Vector2(PITCH_SHORT, 0)], 0.3])
	for end in [-1.0, 1.0]:
		var arc: Array = []
		for i in 25:
			var a := PI * i / 24.0
			arc.append(Vector2(cos(a) * 16.0, end * (PITCH_LONG - sin(a) * 16.0)))
		lines.append([arc, 0.3])
	for line in lines:
		var pts: Array = line[0]
		var w := maxi(2, int(float(line[1]) * PITCH_LINE_PX))
		for k in pts.size() - 1:
			var a: Vector2 = pts[k]
			var b: Vector2 = pts[k + 1]
			var steps := maxi(1, int(a.distance_to(b) * PITCH_LINE_PX))
			for s in steps + 1:
				var p: Vector2 = (a.lerp(b, float(s) / steps) + size * 0.5) * PITCH_LINE_PX
				img.fill_rect(Rect2i(int(p.x) - w / 2, int(p.y) - w / 2, w, w), Color(0.95, 0.95, 0.9, 1))
	img.generate_mipmaps()
	var decal := Decal.new()
	decal.name = "PitchLines"
	decal.texture_albedo = ImageTexture.create_from_image(img)
	decal.size = Vector3(size.x, 30.0, size.y)
	decal.position = Layout.ground(q.x, q.z)
	decal.normal_fade = 0.5    # the floor only, not the hoop pillars' sides
	# The ground's render layer only: a decal paints everything inside its
	# 30 m box, and the chalk lay white across every player and creature that
	# walked over a line (2026-11-09).
	decal.cull_mask = GROUND_RENDER_BIT
	root.add_child(decal)


# -------------------------------------------------------- stone circle etc.

## The highland stone circle: thirteen standing stones and an altar slab, each
## the server's box (1.6 x 3.2-5.2 x 0.9 m, the altar 3.0 x 1.2 x 1.6) drawn
## as a weathered monolith inside it (_monolith: rounded arrises, a tapering
## crown, a chipped and pitted face) in the hills' own cliff rock, darker at
## its foot and greened where rain lies on it. One mesh, one draw.
const CLIFF_ALBEDO := "res://assets/terrain/textures/cliff_rock_alb_ht.png"
const CLIFF_NORMAL := "res://assets/terrain/textures/cliff_rock_nrm_rgh.png"
static func _stone_circle(parent: Node3D) -> void:
	var c := Layout.landmark("stone_circle")
	if c == Vector3.INF:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 7601
	var noise := FastNoiseLite.new()
	noise.seed = 7601
	noise.frequency = 1.6
	noise.fractal_octaves = 3
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 13:
		var a := TAU * i / 13.0
		var g := Layout.ground(c.x + cos(a) * 16.0, c.z + sin(a) * 16.0)
		var hgt := rng.randf_range(3.2, 5.2)
		_monolith(st, noise, g + Vector3(0, hgt * 0.5 - 0.6, 0), Vector3(1.6, hgt, 0.9), -a + rng.randf_range(-0.15, 0.15), 0.84, 0.6)
	_monolith(st, noise, c + Vector3(0, 0.4, 0), Vector3(3.0, 1.2, 1.6), 0.3, 0.97, 0.6)
	st.index()
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "StoneCircle"
	mi.mesh = st.commit()
	mi.material_override = _cliff_rock()
	parent.add_child(mi)


## A standing stone inside the box `size` centred at `centre` (yaw `rot`):
## a rounded box (arrises rounded to a radius, never outside the box), its
## crown narrowed to `taper` of its width, its faces pitted inward by noise;
## the part `buried` metres under its foot gets no bottom face. Vertex colour:
## a darker foot and a green cast on the faces the rain lies on.
static func _monolith(st: SurfaceTool, noise: FastNoiseLite, centre: Vector3, size: Vector3, rot: float, taper: float, buried: float) -> void:
	var h := size * 0.5
	var bevel := minf(0.16, minf(h.x, h.z) * 0.4)
	var inner := h - Vector3.ONE * bevel
	var basis := Basis(Vector3.UP, rot)
	var seed_off := centre * 0.37
	var cells := Vector3i(maxi(4, ceili(size.x / 0.22)), maxi(4, ceili(size.y / 0.25)), maxi(4, ceili(size.z / 0.22)))
	# faces: [axis (0 x, 1 y, 2 z), sign]; no bottom
	for face: Array in [[0, 1.0], [0, -1.0], [2, 1.0], [2, -1.0], [1, 1.0]]:
		var axis: int = face[0]
		var sgn: float = face[1]
		var ua := (axis + 1) % 3
		var va := (axis + 2) % 3
		var nu: int = cells[ua]
		var nv: int = cells[va]
		var grid: Array = []
		for iu in nu + 1:
			var row: Array = []
			for iv in nv + 1:
				var p := Vector3.ZERO
				p[axis] = h[axis] * sgn
				p[ua] = -h[ua] + size[ua] * iu / nu
				p[va] = -h[va] + size[va] * iv / nv
				row.append(_monolith_point(p, h, inner, bevel, taper, noise, seed_off))
			grid.append(row)
		for iu in nu:
			for iv in nv:
				var quad := [grid[iu][iv], grid[iu + 1][iv], grid[iu + 1][iv + 1], grid[iu][iv + 1]]
				# a quad entirely under the ground is never seen
				if (quad[0] as Vector3).y < -h.y + buried - 0.2 and (quad[2] as Vector3).y < -h.y + buried - 0.2:
					continue
				# Godot's front faces are clockwise seen from outside: for (a, b, c)
				# the outward normal is (c - a) x (b - a)
				var n := ((quad[2] as Vector3) - (quad[0] as Vector3)).cross((quad[1] as Vector3) - (quad[0] as Vector3))
				var outward := Vector3.ZERO
				outward[axis] = sgn
				var order := [0, 1, 2, 0, 2, 3] if n.dot(outward) > 0.0 else [0, 2, 1, 0, 3, 2]
				for k: int in order:
					var v: Vector3 = quad[k]
					var foot := clampf((v.y + h.y - buried) / 1.2, 0.0, 1.0)
					var shade := lerpf(0.55, 1.0, foot)
					var wet := clampf((v.y + h.y) / size.y, 0.0, 1.0) * (0.5 + 0.5 * noise.get_noise_3dv(v * 0.7 + seed_off))
					var tint := Color(shade, shade, shade).lerp(Color(shade * 0.78, shade * 0.92, shade * 0.66), clampf(wet, 0.0, 1.0) * 0.6)
					st.set_color(tint)
					st.add_vertex(centre + basis * v)


## One surface point of a monolith (box-local): pulled onto the rounded box,
## narrowed toward the crown, pitted inward.
static func _monolith_point(p: Vector3, h: Vector3, inner: Vector3, bevel: float, taper: float, noise: FastNoiseLite, seed_off: Vector3) -> Vector3:
	var q := p.clamp(-inner, inner)
	var d := p - q
	var v := q + d.normalized() * bevel if d.length_squared() > 1e-8 else p
	var t := clampf((v.y + h.y) / (h.y * 2.0), 0.0, 1.0)
	var s := lerpf(1.0, taper, t * t)
	v.x *= s
	v.z *= s
	# a crown broken off on a slant, lower on one side (by the stone's own
	# noise): still inside the box. The altar (barely tapered) stays level.
	if taper < 0.9:
		var slant := (0.18 + 0.3 * (0.5 + 0.5 * noise.get_noise_1d(seed_off.x * 3.1 + seed_off.z))) * minf(h.y, 1.2)
		v.y = minf(v.y, h.y - slant * (0.5 + 0.5 * v.x / maxf(h.x, 0.01)))
	var out := (v - Vector3(0, v.y, 0) * 0.3).normalized()
	var pit := 0.5 + 0.5 * noise.get_noise_3dv(p + seed_off)
	return v - out * pit * 0.06


static var _rock_mat: ShaderMaterial = null


## The hills' cliff rock (Terrain3D's packed albedo/normal; no roughness or
## AO maps), world-space triplanar like every other grounds surface; the
## vertex colour darkens and greens it.
static func _cliff_rock() -> ShaderMaterial:
	if _rock_mat != null:
		return _rock_mat
	var m := ShaderMaterial.new()
	m.shader = PBR.SHADER
	m.set_shader_parameter("albedo_tex", load(CLIFF_ALBEDO))
	m.set_shader_parameter("normal_tex", load(CLIFF_NORMAL))
	m.set_shader_parameter("tint", Color(0.86, 0.86, 0.82))
	m.set_shader_parameter("world_scale", 1.0 / 2.6)
	m.set_shader_parameter("normal_strength", 1.2)
	m.set_shader_parameter("rough_min", 0.75)
	m.set_shader_parameter("rough_max", 0.92)
	m.set_shader_parameter("lite", true)
	m.set_shader_parameter("lite_roughness", 0.86)
	m.set_shader_parameter("use_baked_instance_ao", true)
	_rock_mat = m
	return m


static func _smugglers_camp(parent: Node3D) -> void:
	var c := Layout.landmark("smugglers_camp")
	if c == Vector3.INF:
		return
	var kit := ArchKit.new()
	for i in 5:
		var a := TAU * i / 5.0 + 0.4
		var g := Layout.ground(c.x + cos(a) * 11.0, c.z + sin(a) * 11.0)
		kit.gable(g + Vector3(0, -0.1, 0), Vector2(4.4, 3.4), 2.5, -a, "canvas", "canvas", 0.0)
	for i in 8:
		var a := TAU * i / 8.0
		var g := Layout.ground(c.x + cos(a) * 5.0, c.z + sin(a) * 5.0)
		kit.box(g + Vector3(0, 0.45, 0), Vector3(0.9, 0.9, 0.9), a, "wood")
	# palisade
	for i in 40:
		var a := TAU * i / 40.0
		if absf(wrapf(a - PI * 0.5, -PI, PI)) < 0.25:
			continue
		var g := Layout.ground(c.x + cos(a) * 20.0, c.z + sin(a) * 20.0)
		kit.cylinder(g + Vector3(0, -0.5, 0), 0.22, 3.3, "timber", 6)
	var root := kit.finish(parent, Mats.materials(), "SmugglersCamp")
	Mats.lamp_light(root, c + Vector3(0, 1.0, 0), 2.0, 12.0)


## The old crypt of Crypt Hollow, now a roofless ruin: the walls stand broken
## to different heights, the roof lies in slabs on the floor and the doorway is
## walled up. The Drowned Ones climbed out through its split floor; the way
## down to the caverns is the cave mouth in Spider Hollow (GroundsPrecinct).
static func _crypt(parent: Node3D) -> void:
	var c := Layout.landmark("crypt")
	if c == Vector3.INF:
		return
	var kit := ArchKit.new()
	var span := Layout.ground_span(Vector2(c.x, c.z), Vector2(10, 14))
	var fy := span.y + 0.1
	var base := span.x - 1.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 640
	# the floor: a platform founded down the knoll's slope
	kit.box(Vector3(c.x, (base + fy) * 0.5, c.z), Vector3(9.0, fy - base, 13.0), 0.0, "mossy")
	# walls: [from, to] in local x/z, broken into stretches of uneven height
	var walls := [[Vector2(-4.5, -6.5), Vector2(4.5, -6.5)], [Vector2(4.5, -6.5), Vector2(4.5, 6.5)],
		[Vector2(4.5, 6.5), Vector2(-4.5, 6.5)], [Vector2(-4.5, 6.5), Vector2(-4.5, -6.5)]]
	for w in walls:
		var a: Vector2 = w[0]
		var b: Vector2 = w[1]
		var n := int(ceil(a.distance_to(b) / 1.6))
		for k in n:
			var p0 := a.lerp(b, float(k) / n)
			var p1 := a.lerp(b, float(k + 1) / n)
			var mid := (p0 + p1) * 0.5
			var hgt := rng.randf_range(0.6, 4.2) if rng.randf() > 0.15 else 0.0
			if hgt <= 0.0:
				continue
			var rot := atan2(p1.x - p0.x, p1.y - p0.y)
			kit.box(Vector3(c.x + mid.x, (base + fy + hgt) * 0.5, c.z + mid.y), Vector3(0.9, fy + hgt - base, p0.distance_to(p1) + 0.05), rot, "mossy")
	# the walled-up doorway in the south wall, between two pillars (one broken)
	kit.box(Vector3(c.x, (base + fy + 3.4) * 0.5, c.z + 6.6), Vector3(2.6, fy + 3.4 - base, 0.7), 0.0, "rubble")
	kit.cylinder(Vector3(c.x - 3.0, fy, c.z + 7.2), 0.45, 4.6, "trim", 10)
	kit.cylinder(Vector3(c.x + 3.0, fy, c.z + 7.2), 0.45, 1.7, "trim", 10)
	kit.cylinder(Layout.ground(c.x + 4.6, c.z + 9.4), 0.45, 0.9, "trim", 10, false)
	# fallen roof slabs inside
	for i in 4:
		var p := Vector3(c.x + rng.randf_range(-2.6, 2.6), fy, c.z + rng.randf_range(-4.5, 4.5))
		var tilt := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(0.15, 0.4))
		kit.obox(p + Vector3(0, 0.35, 0), Vector3(2.6, 0.4, 1.8), tilt, "mossy")
	for i in 16:
		var p := Vector2(c.x + rng.randf_range(-16, 16), c.z + rng.randf_range(9, 22))
		var g := Layout.ground(p.x, p.y)
		kit.box(g + Vector3(0, 0.5, 0), Vector3(0.7, 1.2, 0.18), rng.randf_range(-0.2, 0.2), "mossy")
	kit.finish(parent, Mats.materials(), "Crypt")


## The Matriarch's webs: the caverns' dew-beaded orb web (cobweb.gdshader over
## a silk photo) strung between the real trunks round the hollow, plus a few
## sagging over the open floor. (Flat translucent boxes read as white cards.)
static func _hollow_webs(root: Node3D, c: Vector3) -> void:
	var trunks: Array = []
	for variant in ["fir_a", "fir_b", "fir_c", "pine_a", "pine_b", "pine_c", "broadleaf_a", "broadleaf_b"]:
		var data := Scatter.instances(variant)
		for i in data.size() / 5:
			var p := Vector2(data[i * 5], data[i * 5 + 2])
			if p.distance_to(Vector2(c.x, c.z)) < 26.0:
				trunks.append(Vector3(p.x, data[i * 5 + 1], p.y))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7004
	var xforms: Array = []
	var used := {}
	for i in trunks.size():
		if xforms.size() >= 12:
			break
		for j in range(i + 1, trunks.size()):
			var a: Vector3 = trunks[i]
			var b: Vector3 = trunks[j]
			var span := Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))
			if span < 2.5 or span > 8.0 or used.has(i) or used.has(j):
				continue
			used[i] = true
			used[j] = true
			var mid := (a + b) * 0.5
			var across := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
			var s := span * 1.05
			var basis := Basis(across, Vector3.UP, across.cross(Vector3.UP)) * Basis(Vector3.RIGHT, rng.randf_range(-0.25, 0.25))
			var g := Layout.ground(mid.x, mid.z)
			xforms.append(Transform3D(basis.scaled_local(Vector3(s, s * 0.85, 1.0)), g + Vector3(0, s * 0.42 + rng.randf_range(0.6, 2.2), 0)))
			break
	# open-floor webs facing the hollow's heart, low and tilted back
	while xforms.size() < 16:
		var ang := rng.randf() * TAU
		var r := rng.randf_range(9.0, 19.0)
		var g := Layout.ground(c.x + cos(ang) * r, c.z + sin(ang) * r)
		var to_c := Vector3(c.x - g.x, 0.0, c.z - g.z).normalized()
		var basis := Basis.looking_at(-to_c, Vector3.UP) * Basis(Vector3.RIGHT, rng.randf_range(-0.5, -0.1)) * Basis(Vector3.FORWARD, rng.randf() * TAU)
		var s := rng.randf_range(3.0, 5.5)
		xforms.append(Transform3D(basis.scaled_local(Vector3(s, s, 1.0)), g + Vector3(0, s * 0.45 + 0.2, 0)))
	var mat := ShaderMaterial.new()
	mat.shader = load("res://assets/shaders/cobweb.gdshader")
	mat.set_shader_parameter("web", load("res://assets/vfx/tex/cobweb_1024.png"))
	mat.set_shader_parameter("tint", Color(0.6, 0.8, 0.55))
	mat.set_shader_parameter("opacity", 0.7)
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	quad.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = xforms.size()
	for k in xforms.size():
		mm.set_instance_transform(k, xforms[k])
		mm.set_instance_custom_data(k, Color(rng.randf(), 0, 0, 0))
	var inst := MultiMeshInstance3D.new()
	inst.name = "Webs"
	inst.multimesh = mm
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(inst)


static func _spider_hollow(parent: Node3D) -> void:
	var c := Layout.landmark("spider_hollow")
	if c == Vector3.INF:
		return
	var root := Node3D.new()
	root.name = "SpiderHollow"
	parent.add_child(root)
	_hollow_webs(root, c)
	var l := OmniLight3D.new()
	l.light_color = Color(0.5, 0.75, 0.45)
	l.light_energy = 1.4
	l.omni_range = 18.0
	l.position = c + Vector3(0, 3.0, 0)
	root.add_child(l)
