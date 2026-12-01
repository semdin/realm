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
const COLD := Color(0.62, 0.8, 1.0)
const WARM := Color(1.0, 0.66, 0.36)

var _cage_mat: Material
var _pool_mat: StandardMaterial3D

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
	# The Gaze: a pale lantern on a chain, hung over the void.
	var chain := MeshInstance3D.new()
	var ch := CylinderMesh.new()
	ch.top_radius = 0.06
	ch.bottom_radius = 0.06
	ch.height = Layout.WALL_OVER + Layout.RING_STEP * 1.5
	ch.material = _cage_mat
	chain.mesh = ch
	chain.position = Vector3(0, top + Layout.WALL_OVER - ch.height * 0.5, 0)
	dressing.add_child(chain)
	var eye_y := top - Layout.RING_STEP * 1.5
	var eye := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.8
	sm.height = 1.6
	var glow := StandardMaterial3D.new()
	glow.albedo_color = COLD.darkened(0.5)
	glow.emission_enabled = true
	glow.emission = COLD
	glow.emission_energy_multiplier = 0.8
	sm.material = glow
	eye.mesh = sm
	eye.position = Vector3(0, eye_y, 0)
	dressing.add_child(eye)
	_light(Vector3(0, eye_y, 0), COLD, 1.4, 20.0)
	# The lifts' cages where they will run (no collider yet).
	for c: Array in Layout.CAGES:
		_cage(float(c[0]), Layout.ring_y(int(c[1])), Layout.ring_y(int(c[2])))

## A torch on the shaft wall at `degrees`, `y`.
func _wall_torch(degrees: float, y: float, color: Color) -> void:
	_torch(Layout.at(Layout.R_WALL - 0.4, degrees, y), color, 1.1, 11.0)

## A lift's cage hung in its shaft at the upper ring, its rails down to the
## lower one.
func _cage(degrees: float, y_hi: float, y_lo: float) -> void:
	var basis := Basis(Vector3.UP, deg_to_rad(degrees))
	var center := Layout.at(19.0, degrees, 0.0)
	for corner in [Vector2(-1.4, -1.4), Vector2(1.4, -1.4), Vector2(-1.4, 1.4), Vector2(1.4, 1.4)]:
		var p := center + basis * Vector3(corner.x, 0, corner.y)
		_deco(Vector3(p.x, (y_hi + 3.0 + y_lo) * 0.5, p.z), Vector3(0.12, y_hi + 3.0 - y_lo, 0.12), _cage_mat)
	_deco(Vector3(center.x, y_hi + 3.0, center.z), Vector3(3.0, 0.2, 3.0), _cage_mat)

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
