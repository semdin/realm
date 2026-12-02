extends "res://maps/dng_common/dungeon_view.gd"

## The Morhal Well drawn (maps.json "dng_morhal_well"), under the Morhal
## Warden's barrow: a round shaft dug into the earth, six ring galleries
## around an open void, ramps winding down the wall. Every solid comes from
## well_layout.gd, the description the server's pack was built from too, so
## what is drawn is what bodies stand on.
##
## Greybox stage: the shaft, its galleries, ramps, falls, pillars and the
## barrow chamber in cold wet stone, the lifts' cages hung where they will
## run, the Gaze as a pale lantern on its chain, the pool at the bottom.
## Positions are local to the copy (the scene stands at the copy's offset).

const Layout := preload("res://maps/dng_morhal_well/well_layout.gd")
const Machinery := preload("res://maps/dng_morhal_well/well_machinery.gd")
const COLD := Color(0.62, 0.8, 1.0)
const WARM := Color(1.0, 0.66, 0.36)

var _cage_mat: Material
var _pool_mat: StandardMaterial3D
## The cages and the Gaze, drawn from the server's schedule.
var machinery: Node3D

func _materials() -> void:
	# cold, damp stone: dark blocks, the floors flagged and wet
	var damp := {"grime": 0.25, "grime_height": 1.2, "streaks": 0.55, "macro": 0.35, "moss": 0.12,
		"moss_color": Color(0.16, 0.2, 0.18), "moss_height": 0.8}
	_stone = surf("castle_wall_varriation", Color(0.58, 0.62, 0.66), 2.8, damp)
	_floor_mat = surf("floor_flagstone_01", Color(0.44, 0.46, 0.48), 3.0,
		{"macro": 0.3, "grime": 0.35, "rough": 0.8})
	_trim = surf("medieval_blocks_03", Color(0.6, 0.64, 0.68), 2.0, {"wear": 0.8, "grime": 0.2})
	_vault = _stone
	_vault_uv = _stone
	_trim_uv = _trim
	_base = _stone
	_rubble_mat = surf("castle_wall_varriation", Color(0.5, 0.53, 0.56), 1.4, {"grime": 0.2, "streaks": 0.0})
	_cage_mat = _mat(Color(0.12, 0.12, 0.13), 0.45, 0.75)
	_pool_mat = StandardMaterial3D.new()
	_pool_mat.albedo_color = Color(0.03, 0.05, 0.07)
	_pool_mat.roughness = 0.04
	_pool_mat.metallic = 0.35
	fill_color = Color(0.55, 0.72, 0.95)
	fill_energy = 0.3

func _build() -> void:
	map_id = "dng_morhal_well"
	atmosphere = "cavern"
	floor_y = Layout.TOP
	bay = 0.0
	rock_walls = false
	ambient_scale = 0.95
	for s: Dictionary in Layout.solids():
		_solid_box(s)
	_dress()

## One of the layout's solids, drawn where the server holds it.
func _solid_box(s: Dictionary) -> void:
	var kind := String(s["kind"])
	var xform: Transform3D = s["xform"]
	var size: Vector3 = s["size"]
	var mat: Material = _stone
	match kind:
		"floor", "ramp":
			mat = _floor_mat
		"parapet":
			mat = _trim
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = xform
	structure.add_child(mi)
	if kind == "wall" and size.y >= 3.0:
		_occluder_at(xform, size)

func _occluder_at(xform: Transform3D, size: Vector3) -> void:
	var occ := OccluderInstance3D.new()
	var box := BoxOccluder3D.new()
	box.size = Vector3(maxf(size.x - 0.1, 0.05), maxf(size.y - 0.1, 0.05), maxf(size.z - 0.1, 0.05))
	occ.occluder = box
	occ.transform = xform
	structure.add_child(occ)
	_occluders += 1

func _dress() -> void:
	var top := Layout.TOP
	# The barrow's vault over the shaft and the chamber's roof (above every
	# head: drawn only).
	var cap := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = Layout.R_WALL + Layout.WALL_T
	cm.bottom_radius = Layout.R_WALL + Layout.WALL_T
	cm.height = 1.2
	cm.radial_segments = Layout.SEGMENTS
	cm.material = _stone
	cap.mesh = cm
	cap.position = Vector3(0, top + Layout.WALL_OVER + 0.6, 0)
	trim.add_child(cap)
	_deco(Vector3(0, top + Layout.CHAMBER_H + 0.5, (Layout.R_WALL + Layout.CHAMBER_Z.y) * 0.5),
		Vector3(Layout.CHAMBER_HALF_X * 2.0 + 2.0, 1.0, Layout.CHAMBER_Z.y - Layout.R_WALL + 2.0), _stone)
	# Torches: the chamber, then two per gallery on the wall, alternating
	# sides so every ring shows its depth; braziers round the pool.
	_torch(Vector3(-5.6, top + 2.6, 30.0), WARM, 1.4)
	_torch(Vector3(5.6, top + 2.6, 30.0), WARM, 1.4)
	for i in Layout.GALLERIES:
		var y := Layout.ring_y(i)
		for a in [60.0 + 90.0 * (i % 2), 240.0 + 90.0 * (i % 2)]:
			_wall_torch(a, y + 2.8, COLD if i >= 2 else WARM)
	var by := Layout.bottom_y()
	for a in [45.0, 135.0, 225.0, 315.0]:
		_brazier(Layout.at(11.0, a, by), COLD, 1.5, 13.0)
	# The pool: the gate of Morhal itself, a black mirror under the shaft.
	var pool := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 7.5
	pm.bottom_radius = 7.5
	pm.height = 0.04
	pm.radial_segments = 40
	pm.material = _pool_mat
	pool.mesh = pm
	pool.position = Vector3(0, by + 0.03, 0)
	dressing.add_child(pool)
	# The Gaze and the cages are drawn by the machinery (setup).

## A torch on the shaft wall at `degrees`, `y`.
func _wall_torch(degrees: float, y: float, color: Color) -> void:
	_torch(Layout.at(Layout.R_WALL - 0.4, degrees, y), color, 1.1, 11.0)

func setup(session: Node, main: Node) -> void:
	super.setup(session, main)
	if machinery == null and DisplayServer.get_name() != "headless":
		machinery = Machinery.new()
		machinery.name = "Machinery"
		add_child(machinery)
		machinery.setup(session, main, _iron, _floor_mat, _rubble_mat)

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
