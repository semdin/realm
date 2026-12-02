extends "res://maps/dng_common/dungeon_view.gd"

## The Morhal Well drawn (maps.json "dng_morhal_well"), under the Morhal
## Warden's barrow: a round shaft dug deep into the earth by a people long
## gone, five ring galleries round an open void, stairs winding down its
## wall, the black pool at the bottom that is the gate itself.
##
## Every floor comes from well_layout.gd, the description the server's pack
## was built from too, so what is drawn is what bodies stand on; the stone
## round them is architecture built from the same numbers
## (well_architecture.gd): a blind arcade round every band of the wall with
## barred cells cut into it, galleries of slate on radial ribs with a
## balustrade over the void, stone stairs, columns, a ribbed dome. The cages
## and the Gaze move with the server's schedule (well_machinery.gd).
## Positions are local to the copy (the scene stands at the copy's offset).

const Layout := preload("res://maps/dng_morhal_well/well_layout.gd")
const Arch := preload("res://maps/dng_morhal_well/well_architecture.gd")
const Machinery := preload("res://maps/dng_morhal_well/well_machinery.gd")
const Dressing := preload("res://maps/dng_morhal_well/well_dressing.gd")
const Barrow := preload("res://maps/grounds/grounds_barrow.gd")
const Souls := preload("res://maps/dng_morhal_well/well_souls.gd")
const Mirror := preload("res://maps/dng_morhal_well/well_mirror.gd")
const COLD := Color(0.62, 0.8, 1.0)
const WARM := Color(1.0, 0.64, 0.34)

var _pool_mat: StandardMaterial3D
var _wall_mat: Material
var _trim2: Material
var _dark: Material
## The cages and the Gaze, drawn from the server's schedule.
var machinery: Node3D
## The soul cells (well_dressing.gd: {grate, soul, at, inside} by the
## dungeon's cell index), and their souls and the Choir on the client.
var soul_cells: Array = []
var souls_view: Node3D
## The well's floor (it gives way under the Warden) and the mirror under it.
var bottom: Node3D
var mirror: Node3D

func _materials() -> void:
	# The shaft: great weathered blocks gone dark with damp, seep stains down
	# them, moss at every gallery's foot; dressed ashlar for the arcade, the
	# ribs and the rails; slate slabs underfoot, puddled.
	var repeat := {"floor_repeat": Layout.RING_STEP}
	_wall_mat = surf("medieval_blocks_03", Color(0.5, 0.53, 0.58), 3.2, _with(repeat, {"mapping": 1,
		"second": "large_sandstone_blocks_01", "tint2": Color(0.34, 0.36, 0.38), "metres2": 3.6, "cover": 0.2,
		"grime": 0.45, "grime_height": 1.5, "streaks": 0.7, "macro": 0.4, "moss": 0.22,
		"moss_color": Color(0.13, 0.17, 0.14), "moss_height": 0.9, "normal": 1.3}))
	_trim = surf("stone_ashlar_01", Color(0.44, 0.46, 0.5), 1.6, _with(repeat, {"mapping": 1,
		"second": "medieval_blocks_03", "tint2": Color(0.4, 0.42, 0.46), "metres2": 2.2, "cover": 0.3,
		"grime": 0.35, "grime_height": 1.2, "streaks": 0.55, "macro": 0.25, "normal": 1.2, "rough": 0.8}))
	_trim2 = surf("stone_ashlar_01", Color(0.4, 0.42, 0.46), 1.6, _with(repeat, {"mapping": 1,
		"second": "medieval_blocks_03", "tint2": Color(0.36, 0.38, 0.42), "metres2": 2.0, "cover": 0.35,
		"grime": 0.3, "streaks": 0.4, "macro": 0.3, "normal": 1.2, "rough": 0.78, "wet": 0.35}))
	_floor_mat = surf("large_floor_tiles_02", Color(0.6, 0.63, 0.68), 2.6, _with(repeat, {
		"second": "floor_flagstone_01", "tint2": Color(0.34, 0.36, 0.38), "metres2": 2.2, "cover": 0.35,
		"macro": 0.38, "grime": 0.0, "rough": 0.72, "wet": 0.65, "moss": 0.08,
		"moss_color": Color(0.12, 0.15, 0.12)}))
	_dark = surf("castle_wall_varriation", Color(0.2, 0.21, 0.23), 1.6, _with(repeat, {"mapping": 1,
		"grime": 0.6, "streaks": 0.6, "macro": 0.3}))
	_stone = _wall_mat
	_vault = _wall_mat
	_vault_uv = _wall_mat
	_trim_uv = _trim
	_base = _wall_mat
	_rubble_mat = surf("castle_wall_varriation", Color(0.42, 0.44, 0.47), 1.4, {"grime": 0.2, "streaks": 0.0})
	_pool_mat = StandardMaterial3D.new()
	_pool_mat.albedo_color = Color(0.02, 0.03, 0.04)
	_pool_mat.roughness = 0.03
	_pool_mat.metallic = 0.6
	fill_color = Color(0.55, 0.72, 0.95)
	fill_energy = 0.3

static func _with(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := a.duplicate()
	out.merge(b, true)
	return out

## The well's air: near black overhead, a cold dim fill so the stone reads
## between the torches, depth fog that swallows the far side of the shaft
## and a mist that thickens toward the bottom (height fog under the lowest
## galleries).
func dungeon_environment() -> Environment:
	var env := environment_for("cavern")
	env.background_color = Color(0.01, 0.014, 0.02)
	env.ambient_light_color = Color(0.36, 0.44, 0.56)
	env.ambient_light_energy = 1.4
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.25
	# the air is mist lit from within: it veils the far side in pale blue
	# rather than black, thicker toward the pool
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.19, 0.25, 0.33)
	env.fog_light_energy = 1.0
	env.fog_density = 0.011
	env.fog_sky_affect = 1.0
	env.fog_height = Layout.bottom_y() + 12.0
	env.fog_height_density = 0.025
	env.glow_intensity = 0.8
	env.glow_bloom = 0.08
	env.glow_hdr_threshold = 0.85
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.1
	env.adjustment_saturation = 0.95
	return env

func _build() -> void:
	map_id = "dng_morhal_well"
	atmosphere = "cavern"
	floor_y = Layout.TOP
	bay = 0.0
	rock_walls = false
	ambient_scale = 0.95
	_architecture()
	for s: Dictionary in Layout.chamber():
		_solid_box(s)
	_chamber()
	_occluders_round()
	_dress()

## The barrow chamber the way in opens from: worn flags, its walls faced
## with great standing slabs, corbelled courses stepping in over them to the
## capstones, a niche in the far wall where the dead were laid. Every stone
## stands within a body's radius of the server's wall (the chamber's boxes).
func _chamber() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2300
	var top := Layout.TOP
	var hx := Layout.CHAMBER_HALF_X
	var z0 := Layout.R_WALL - 0.4
	var z1 := Layout.CHAMBER_Z.y
	var flags: Array = []
	var z := z0
	while z < z1 - 0.3:
		var depth := rng.randf_range(0.8, 1.2)
		var x := -hx + 0.1
		while x < hx - 0.3:
			var w := minf(rng.randf_range(1.0, 1.6), hx - 0.1 - x)
			flags.append([Barrow.rock(Vector3(w - 0.04, 0.16, depth - 0.04), rng.randi(), 0.04, 0.2),
				Transform3D(Basis(Vector3.UP, rng.randf_range(-0.03, 0.03)), Vector3(x + w * 0.5, top - 0.05, z + depth * 0.5))])
			x += w
		z += depth
	Barrow._stones(structure, flags, _floor_mat, "ChamberFlags")
	var walls: Array = []
	for side: float in [-1.0, 1.0]:
		z = Layout.CHAMBER_Z.x - 0.8
		while z < z1 - 0.4:
			var len := rng.randf_range(1.5, 2.3)
			var h := rng.randf_range(2.7, 3.3)
			walls.append([Barrow.rock(Vector3(0.55, h, len - 0.06), rng.randi(), 0.08, 0.25),
				Transform3D(Basis(Vector3.FORWARD, side * rng.randf_range(0.0, 0.04)), Vector3(side * (hx - 0.18), top + h * 0.5 - 0.1, z + len * 0.5))])
			z += len
		# corbelled courses stepping in, then the capstones
		for row in 3:
			z = Layout.CHAMBER_Z.x - 0.6 + rng.randf_range(0.0, 0.6)
			while z < z1 - 0.3:
				var len := rng.randf_range(1.8, 2.8)
				walls.append([Barrow.rock(Vector3(1.1, 0.85, len - 0.05), rng.randi(), 0.07, 0.3),
					Transform3D(Basis(), Vector3(side * (hx - 0.15 - row * 0.55), top + 3.5 + row * 0.85, z + len * 0.5))])
				z += len
	z = Layout.CHAMBER_Z.x - 0.5
	while z < z1:
		var len := rng.randf_range(1.6, 2.2)
		walls.append([Barrow.rock(Vector3(hx * 2.0 - 2.4, 0.8, len - 0.08), rng.randi(), 0.06, 0.3),
			Transform3D(Basis(Vector3.FORWARD, rng.randf_range(-0.03, 0.03)), Vector3(0, top + 6.35, z + len * 0.5))])
		z += len
	# the far wall: slabs round a niche where the dead were laid
	for k in 5:
		var x := -hx + 0.4 + k * 2.5
		if absf(x + 1.25) < 1.4:
			continue
		var h := rng.randf_range(3.0, 3.4)
		walls.append([Barrow.rock(Vector3(2.4, h, 0.55), rng.randi(), 0.08, 0.25),
			Transform3D(Basis(), Vector3(x + 1.2, top + h * 0.5 - 0.1, z1 - 0.15))])
	walls.append([Barrow.rock(Vector3(3.8, 0.7, 1.0), 4401, 0.06, 0.3), Transform3D(Basis(), Vector3(0, top + 2.6, z1 + 0.1))])
	walls.append([Barrow.rock(Vector3(hx * 2.0 - 1.0, 2.9, 0.6), 4402, 0.07, 0.3), Transform3D(Basis(), Vector3(0, top + 4.6, z1 - 0.1))])
	Barrow._stones(structure, walls, _wall_mat, "ChamberWalls")
	# the niche: a stone bier with what is left on it, candles
	var bier: Array = [[Barrow.rock(Vector3(2.6, 0.8, 0.9), 4403, 0.05, 0.25), Transform3D(Basis(), Vector3(0, top + 0.4, z1 + 0.35))]]
	Barrow._stones(structure, bier, _trim, "Bier")
	var bones := _prop(Dressing.BONES, Vector3(0, top + 0.82, z1 + 0.35), 0.0, 0.45)
	if bones != null:
		bones.rotation.y = PI * 0.5
	var dark := MeshInstance3D.new()
	var dm := BoxMesh.new()
	dm.size = Vector3(2.6, 2.4, 0.1)
	dm.material = _dark
	dark.mesh = dm
	dark.position = Vector3(0, top + 1.2, z1 + 0.85)
	structure.add_child(dark)
	var crng := RandomNumberGenerator.new()
	crng.seed = 77
	Dressing._candles(self, Vector3(-1.1, top + 0.8, z1 + 0.3), crng, 3, true)
	Dressing._candles(self, Vector3(1.1, top + 0.8, z1 + 0.3), crng, 2, false)

## The stone (well_architecture.gd), batched per cell and material.
func _architecture() -> void:
	var built := Arch.build()
	var mats := {"wall": _wall_mat, "trim": _trim, "trim2": _trim2, "floor": _floor_mat, "dark": _dark}
	bottom = Node3D.new()
	bottom.name = "Bottom"
	add_child(bottom)
	for p: Dictionary in built["pieces"]:
		var key := String(p["key"])
		var parent := structure if key in ["wall", "floor", "dark"] else trim
		if key.begins_with("bottom_"):
			# the floor that gives way under the Warden
			key = key.trim_prefix("bottom_")
			parent = bottom
		_batch(parent, key.capitalize(), mats[key], Transform3D(Basis(), p["origin"]), p["arrays"])
	# the balusters, one multimesh per gallery (culled with it)
	var mesh := Arch.baluster_mesh(_trim)
	var by_ring := {}
	for xf: Transform3D in built["balusters"]:
		var ring := roundi((Layout.TOP - xf.origin.y) / Layout.RING_STEP)
		if not by_ring.has(ring):
			by_ring[ring] = []
		(by_ring[ring] as Array).append(xf)
	for ring: int in by_ring:
		var list: Array = by_ring[ring]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Balusters%d" % ring
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		dressing.add_child(mmi)
	built_stats["arch_pieces"] = (built["pieces"] as Array).size()
	built_stats["balusters"] = (built["balusters"] as Array).size()

## One of the layout's solids drawn as a plain box (the barrow chamber).
func _solid_box(s: Dictionary) -> void:
	var kind := String(s["kind"])
	var xform: Transform3D = s["xform"]
	var size: Vector3 = s["size"]
	var mesh := BoxMesh.new()
	mesh.size = size
	# behind the chamber's facing stones: what shows between them is shadow
	mesh.material = _floor_mat if kind == "floor" else _dark
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = xform
	structure.add_child(mi)

## Occluders in the shaft wall's stone, a ring of them per band: what lies
## behind the wall (the chamber, the next copy) is never drawn through it.
func _occluders_round() -> void:
	var seg := 360.0 / Layout.SEGMENTS
	for k in Layout.SEGMENTS:
		var a := k * seg
		var r := Layout.R_WALL + Layout.WALL_T + 0.7
		var occ := OccluderInstance3D.new()
		var box := BoxOccluder3D.new()
		var h := Layout.TOP + Layout.WALL_OVER - Layout.bottom_y()
		box.size = Vector3(2.0 * r * tan(PI / Layout.SEGMENTS) - 0.1, h, 0.8)
		occ.occluder = box
		occ.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(a)), Layout.at(r, a, Layout.bottom_y() + h * 0.5))
		if k == 0:
			# the doorway: only over it
			box.size.y = Layout.WALL_OVER - Layout.DOOR_H - 0.2
			occ.transform.origin.y = Layout.TOP + Layout.DOOR_H + box.size.y * 0.5 + 0.1
		structure.add_child(occ)
		_occluders += 1

func _dress() -> void:
	var top := Layout.TOP
	# Torches on the pilasters, three to a band, turning round the shaft band
	# by band so every ring shows its depth; braziers round the pool.
	for x in [-5.15, 5.15]:
		_torch(Vector3(x, top + 2.7, 30.0), WARM, 1.6)
		_halo(Vector3(x, top + 3.0, 30.0), WARM, 0.0105)
	for b in Layout.GALLERIES + 1:
		var y := Arch.band_span(b).x
		for q in 4:
			var deg := fposmod(45.0 * b + 90.0 * q + 22.5, 360.0)
			if b >= 1 and Arch.ramp_at(b - 1, deg, 6.0):
				deg = fposmod(deg + 45.0, 360.0)
			_sconce(deg, y + 3.1, WARM if (b + q) % 4 != 3 else COLD)
	# a broad cold glow in the middle of every band, as if the mist itself
	# held the light: the far side of the shaft reads, darker below
	for b in Layout.GALLERIES + 1:
		var y := Arch.band_span(b).x + 5.0
		var fill := _light(Vector3(0, y, 0), Color(0.55, 0.68, 0.9), 0.55 - 0.05 * b, 30.0)
		fill.omni_attenuation = 0.7
	var by := Layout.bottom_y()
	for a in [45.0, 135.0, 225.0, 315.0]:
		_brazier(Layout.at(11.0, a, by), COLD, 1.6, 13.0)
	# Cells, chains, cages, rags, roots, webs, bones, mist, dust, the pool.
	Dressing.dress(self)
	_gather_bottom()

## What stands on the well's floor away from the wall (the pool, its candles,
## the braziers, the ground mist, bones) goes with the floor when it gives
## way: under `bottom`.
func _gather_bottom() -> void:
	var by := Layout.bottom_y()
	for child in dressing.get_children():
		var n := child as Node3D
		if n == null or n is MultiMeshInstance3D:
			continue
		var p := n.position
		if p.y > by - 1.0 and p.y < by + 3.5 and Vector2(p.x, p.z).length() < 19.0:
			n.reparent(bottom)

## A torch in an iron sconce on the pilaster at `deg`, `y`.
func _sconce(deg: float, y: float, color: Color) -> void:
	var n := -Arch.out_dir(deg)
	var face := Layout.at(Layout.R_WALL - Arch.PIL_D, deg, y)
	var cup := face + n * 0.42
	var light := _light(cup + Vector3(0, 0.3, 0) + n * 0.15, color, 3.2 if color.r > 0.9 else 2.2, 12.5)
	light.omni_attenuation = 1.5
	_flicker.append([light, light.light_energy, deg * 0.13 + y * 0.07])
	var warm := color.r > 0.9 and color.g < 0.8
	CastleFire.make(dressing, cup + Vector3(0, 0.12, 0), Vector2(0.42, 0.68), Color(1, 1, 1) if warm else color, 1.5)
	_halo(cup + Vector3(0, 0.35, 0), color, 0.0105)
	var c := MeshInstance3D.new()
	c.name = "Cup"
	var cm := CylinderMesh.new()
	cm.top_radius = 0.2
	cm.bottom_radius = 0.08
	cm.height = 0.3
	cm.radial_segments = 10
	cm.material = _iron
	c.mesh = cm
	c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	c.position = cup - Vector3(0, 0.25, 0)
	dressing.add_child(c)
	_iron_bar(face - Vector3(0, 0.36, 0), cup - Vector3(0, 0.36, 0), 0.05)
	_iron_bar(face - Vector3(0, 0.95, 0), cup - Vector3(0, 0.4, 0) - n * 0.12, 0.04)
	_iron_bar(face - Vector3(0, 0.55, 0) + n * 0.02, face - Vector3(0, 0.12, 0) + n * 0.02, 0.09)

## A soft glow round a flame (the low preset draws no bloom): one billboard.
func _halo(at: Vector3, color: Color, size: float) -> void:
	var h := Sprite3D.new()
	h.name = "Halo"
	h.texture = load(Dressing.GLOW)
	h.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	h.shaded = false
	h.modulate = Color(color.r, color.g * 0.9, color.b * 0.8, 0.32)
	h.pixel_size = size
	h.position = at
	h.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	dressing.add_child(h)

func setup(session: Node, main: Node) -> void:
	super.setup(session, main)
	if machinery == null and DisplayServer.get_name() != "headless":
		machinery = Machinery.new()
		machinery.name = "Machinery"
		add_child(machinery)
		machinery.setup(session, main, _iron, _trim2, _rubble_mat)
		souls_view = Souls.new()
		souls_view.name = "Souls"
		add_child(souls_view)
		souls_view.setup(session, main, self)
		mirror = Mirror.new()
		mirror.name = "Mirror"
		add_child(mirror)
		mirror.setup(session, main, self)

## The run's view (MapDungeon, every "state"): the cells, the Choir.
func on_run_state(v: Dictionary) -> void:
	if souls_view != null:
		souls_view.on_run_state(v)
	if mirror != null:
		mirror.on_run_state(v)

## Every way out as its pool of light, on the floor it stands on (the base
## puts them all on floor_y; this map has floors at six heights).
func _portal_sigils() -> void:
	var maps: Variant = RealmContent.table("maps")
	if not (maps is Dictionary):
		return
	for portal: Dictionary in (maps as Dictionary).get("portals", []):
		if String(portal.get("map_id", "")) != map_id:
			continue
		var trigger: Dictionary = portal.get("trigger", {})
		var c: Array = trigger.get("center", [])
		if c.size() != 3:
			continue
		_portal_ring(Vector3(float(c[0]), float(c[1]) - 0.45, float(c[2])), float(trigger.get("radius", 2.5)) * 0.92)
