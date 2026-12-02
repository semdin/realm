extends RefCounted

## What fills the Morhal Well beyond its stone (dng_morhal_well.gd calls
## `dress(view)` after the architecture): nothing here has a collider, so
## everything is out of reach (in the void, in the wall's cells, overhead)
## or low enough to walk through.
##
##   cells     iron grates over the wall's cells; in most a soul the Pallids
##             took, a pale wisp turning in the dark; in the rest bones, and
##             candles some mourner left on the sill
##   void      chains slung across the shaft from gallery to gallery, gibbet
##             cages hung on chains, pale rags hanging from the rails, layers
##             of mist turning slowly against each other, dust drifting in
##             the air
##   stone     roots through the dome and the upper wall, webs in the
##             arcade's corners, bones by the wall, rubble on broken edges
##   bottom    the black pool (morhal_pool.gdshader) in a ring of candles,
##             ground mist over the floor

const Layout := preload("res://maps/dng_morhal_well/well_layout.gd")
const Arch := preload("res://maps/dng_morhal_well/well_architecture.gd")
const CastleFire = preload("res://maps/castle_interior/castle_fire.gd")
const Shapes = preload("res://maps/dng_common/dungeon_shapes.gd")
const MIST := preload("res://assets/shaders/well_mist.gdshader")
const POOL := preload("res://assets/shaders/morhal_pool.gdshader")
const BANNER := preload("res://assets/shaders/dungeon_banner.gdshader")
const NOISE := "res://assets/vfx/tex/noise_erosion_512.png"
## Soft tileable clouds (three octaves: r middle, g fine, b broad).
const CLOUD := "res://assets/vfx/tex/cloud_noise_512.png"
const GLOW := "res://assets/vfx/tex/soft_glow_512.png"
const SMOKE := "res://assets/vfx/atlases/smoke_puff_8x8_1k.png"
const HESSIAN := "res://assets/textures/pbr/hessian_230/hessian_230_%s_1k.jpg"
const BONES := "res://assets/dungeons/sealed_wing/fc_bones.glb"
const SOUL := Color(0.66, 0.84, 1.0)
const CANDLE := Color(1.0, 0.72, 0.42)

static func dress(view: Node3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7741
	var headless := DisplayServer.get_name() == "headless"
	_cells(view, rng, headless)
	_chains(view, rng)
	_gibbets(view, rng)
	_roots(view, rng)
	_webs(view)
	_bones(view, rng)
	_rubble(view)
	_rags(view, rng)
	_pool(view, rng, headless)
	if not headless:
		_mist(view)
		_dust(view)

# ------------------------------------------------------------------ cells

## The soul cells' spots (dungeons.json morhal_well `souls.cells`: in front
## of each grate on its floor), as the server opens them.
static func soul_spots() -> Array:
	var d: Variant = RealmContent.table("dungeons")
	var out: Array = []
	if d is Dictionary:
		var w: Dictionary = (d as Dictionary).get("dungeons", {}).get("morhal_well", {})
		for c: Array in w.get("souls", {}).get("cells", []):
			out.append(Vector3(float(c[0]), float(c[1]), float(c[2])))
	return out

## The grates, the souls, the bones and candles in the cells. A soul cell's
## grate and soul are nodes of their own (`view.soul_cells[index]`: {grate,
## soul, at}) so the cell can open; every other grate is one multimesh.
static func _cells(view: Node3D, rng: RandomNumberGenerator, headless: bool) -> void:
	var bars: Array = []
	var R := Layout.R_WALL
	var cells := Arch.cells()
	var spots := soul_spots()
	var soul_cells: Array = []
	soul_cells.resize(spots.size())
	var cm := CylinderMesh.new()
	cm.top_radius = 0.022
	cm.bottom_radius = 0.022
	cm.height = Arch.CELL_H
	cm.radial_segments = 5
	cm.rings = 1
	cm.material = view._iron
	for i in cells.size():
		var c: Dictionary = cells[i]
		var deg := float(c["deg"])
		var sill := float(c["sill"])
		var top := float(c["top"])
		var half := Arch.CELL_HALF
		var front: Vector3 = Layout.at(R - 0.9, deg, sill - Arch.CELL_SILL)
		var soul := -1
		for k in spots.size():
			if (spots[k] as Vector3).distance_to(front) < 0.6:
				soul = k
		var n := 13
		var grate: Array = []
		for k in n:
			var across := -half + 0.08 + (half * 2.0 - 0.16) * float(k) / (n - 1)
			var d := deg + rad_to_deg(across / R)
			grate.append(Transform3D(Basis(), Layout.at(R + 0.08, d, (sill + top) * 0.5)))
		var inside := Layout.at(R + Arch.CELL_DEEP * 0.55, deg, sill)
		if soul >= 0:
			# the grate and its straps rise into the wall when the cell opens
			var gate := Node3D.new()
			gate.name = "CellGrate%d" % soul
			view.dressing.add_child(gate)
			var local: Array = []
			for xf: Transform3D in grate:
				local.append(xf)
			var mm := _multimesh(view, "Bars", cm, local)
			mm.reparent(gate, false)
			var strap := Node3D.new()
			gate.add_child(strap)
			for y in [sill + 0.35, top - 0.3]:
				_strap(view, strap, Layout.at(R + 0.06, deg - rad_to_deg(half / R), y), Layout.at(R + 0.06, deg + rad_to_deg(half / R), y))
			var held := Node3D.new()
			held.name = "CellSoul%d" % soul
			view.dressing.add_child(held)
			if not headless:
				_soul(view, inside + Vector3(0, 1.1, 0), rng, held)
			_candles(view, Layout.at(R - 0.1, deg + rad_to_deg(0.55 / R), sill), rng, 3, false)
			soul_cells[soul] = {"grate": gate, "soul": held, "at": spots[soul], "inside": inside + Vector3(0, 1.1, 0)}
			continue
		bars.append_array(grate)
		for y in [sill + 0.35, top - 0.3]:
			_iron_strip(view, Layout.at(R + 0.06, deg - rad_to_deg(half / R), y), Layout.at(R + 0.06, deg + rad_to_deg(half / R), y))
		# the rest hold what is left of those the Pallids emptied
		if i % 2 == 0:
			var b: Node3D = view._prop(BONES, inside + Vector3(0, 0.02, 0), deg + 90.0 + rng.randf_range(-20, 20), 0.36)
			if b != null:
				b.rotation.y = deg_to_rad(deg + 90.0)
	_multimesh(view, "CellBars", cm, bars)
	view.set("soul_cells", soul_cells)

## An iron strap from `a` to `b` under `parent` (a grate that moves).
static func _strap(view: Node3D, parent: Node3D, a: Vector3, b: Vector3) -> void:
	var length := a.distance_to(b)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.05, 0.05, length)
	bm.material = view._iron
	mi.mesh = bm
	var dir := (b - a) / length
	mi.transform = Transform3D(Basis.looking_at(dir, Vector3.UP), (a + b) * 0.5)
	parent.add_child(mi)

## A trapped soul: a pale glow and a slow wisp of mist curling in it.
static func _soul(view: Node3D, at: Vector3, rng: RandomNumberGenerator, parent: Node3D = null) -> void:
	if parent == null:
		parent = view.dressing
	var glow := Sprite3D.new()
	glow.name = "Soul"
	glow.texture = load(GLOW)
	glow.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	glow.shaded = false
	glow.modulate = Color(SOUL.r, SOUL.g, SOUL.b, 0.55)
	glow.pixel_size = 0.0034
	glow.position = at
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(glow)
	var core := Sprite3D.new()
	core.texture = glow.texture
	core.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	core.shaded = false
	core.modulate = Color(0.9, 0.97, 1.0, 0.9)
	core.pixel_size = 0.0009
	core.position = at + Vector3(0, -0.15, 0)
	parent.add_child(core)
	var wisp := CPUParticles3D.new()
	wisp.name = "SoulWisp"
	var quad := QuadMesh.new()
	quad.size = Vector2(0.9, 0.9)
	quad.material = _smoke_mat()
	wisp.mesh = quad
	wisp.amount = 5
	wisp.lifetime = 3.2
	wisp.preprocess = 3.0
	wisp.local_coords = false
	wisp.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	wisp.emission_sphere_radius = 0.25
	wisp.direction = Vector3.UP
	wisp.spread = 25.0
	wisp.initial_velocity_min = 0.05
	wisp.initial_velocity_max = 0.18
	wisp.gravity = Vector3.ZERO
	wisp.angular_velocity_min = -25.0
	wisp.angular_velocity_max = 25.0
	wisp.angle_min = -180.0
	wisp.angle_max = 180.0
	wisp.anim_speed_min = 0.5
	wisp.anim_speed_max = 0.7
	wisp.scale_amount_min = 0.6
	wisp.scale_amount_max = 1.1
	wisp.color = Color(SOUL.r, SOUL.g, SOUL.b, 1.0)
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0.0)])
	wisp.color_ramp = fade
	wisp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	wisp.position = at - Vector3(0, 0.4, 0)
	wisp.speed_scale = rng.randf_range(0.8, 1.15)
	parent.add_child(wisp)

static var _smoke: StandardMaterial3D

static func _smoke_mat() -> StandardMaterial3D:
	if _smoke == null:
		_smoke = StandardMaterial3D.new()
		_smoke.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_smoke.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_smoke.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_smoke.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_smoke.billboard_keep_scale = true
		_smoke.particles_anim_h_frames = 8
		_smoke.particles_anim_v_frames = 8
		_smoke.particles_anim_loop = true
		_smoke.albedo_texture = load(SMOKE)
		_smoke.vertex_color_use_as_albedo = true
		_smoke.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_smoke.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _smoke

## A few candles of wax gone yellow, standing near `at`, a flame on each and
## one small light for them all.
static func _candles(view: Node3D, at: Vector3, rng: RandomNumberGenerator, count: int, light: bool) -> void:
	var wax := _wax(view)
	for k in count:
		var off := Vector3(rng.randf_range(-0.22, 0.22), 0.0, rng.randf_range(-0.22, 0.22))
		var h := rng.randf_range(0.12, 0.42)
		var r := rng.randf_range(0.035, 0.06)
		var cm := CylinderMesh.new()
		cm.top_radius = r * 0.92
		cm.bottom_radius = r * 1.1
		cm.height = h
		cm.radial_segments = 7
		cm.rings = 1
		cm.material = wax
		var mi := MeshInstance3D.new()
		mi.name = "Cup"
		mi.mesh = cm
		mi.position = at + off + Vector3(0, h * 0.5, 0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		view.dressing.add_child(mi)
		CastleFire.make(view.dressing, at + off + Vector3(0, h + 0.02, 0), Vector2(0.07, 0.13), Color(1, 1, 1), 1.6)
	if light:
		var l: OmniLight3D = view._light(at + Vector3(0, 0.6, 0), CANDLE, 0.7, 4.5)
		view._flicker.append([l, l.light_energy, at.x + at.z])

static var _wax_mat: StandardMaterial3D

static func _wax(_view: Node3D) -> StandardMaterial3D:
	if _wax_mat == null:
		_wax_mat = StandardMaterial3D.new()
		_wax_mat.albedo_color = Color(0.82, 0.76, 0.6)
		_wax_mat.roughness = 0.55
		_wax_mat.subsurf_scatter_enabled = false
		_wax_mat.emission_enabled = true
		_wax_mat.emission = Color(0.35, 0.2, 0.06)
		_wax_mat.emission_energy_multiplier = 0.25
	return _wax_mat

## A flat iron strap from `a` to `b` (batched with the cups).
static func _iron_strip(view: Node3D, a: Vector3, b: Vector3) -> void:
	view._iron_bar(a, b, 0.05)

static func _multimesh(view: Node3D, node_name: String, mesh: Mesh, xforms: Array) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	view.dressing.add_child(mmi)
	return mmi

# ------------------------------------------------------------------ void

## A chain's links along `points`, as one multimesh (low on triangles: a
## chain a dozen metres long is a hundred links).
static func _chain_links(view: Node3D, points: PackedVector3Array, link: float) -> void:
	var total := 0.0
	var lengths: Array = [0.0]
	for i in range(1, points.size()):
		total += points[i].distance_to(points[i - 1])
		lengths.append(total)
	var pitch := link * 0.74
	var count := maxi(1, floori(total / pitch))
	var xforms: Array = []
	var seg := 0
	for k in count:
		var s := (float(k) + 0.5) * pitch
		while seg < points.size() - 2 and float(lengths[seg + 1]) < s:
			seg += 1
		var a := points[seg]
		var b := points[seg + 1]
		var t := (s - float(lengths[seg])) / maxf(float(lengths[seg + 1]) - float(lengths[seg]), 0.001)
		var dir := (b - a).normalized()
		var side := dir.cross(Vector3.UP)
		if side.length() < 0.1:
			side = dir.cross(Vector3.RIGHT)
		side = side.normalized()
		if k % 2 == 1:
			side = side.rotated(dir, PI * 0.5)
		var basis := Basis(dir * 1.4, side.cross(dir).normalized(), side)
		xforms.append(Transform3D(basis, a.lerp(b, t)))
	var tm := TorusMesh.new()
	tm.inner_radius = link * 0.24
	tm.outer_radius = link * 0.44
	tm.rings = 6
	tm.ring_segments = 4
	tm.material = view._iron
	_multimesh(view, "Chain", tm, xforms)

## Chains slung across the shaft from one gallery's edge to another's.
static func _chains(view: Node3D, rng: RandomNumberGenerator) -> void:
	var spans := [[0, 20.0, 1, 170.0, 3.5], [1, 200.0, 1, 330.0, 2.6], [2, 60.0, 3, 215.0, 4.0],
		[3, 120.0, 3, 300.0, 3.2], [0, 250.0, 2, 40.0, 5.0], [4, 10.0, 4, 160.0, 2.8]]
	for s: Array in spans:
		var a := Layout.at(Layout.R_VOID - 0.12, float(s[1]), Layout.ring_y(int(s[0])) - Layout.FLOOR_T - 0.1)
		var b := Layout.at(Layout.R_VOID - 0.12, float(s[3]), Layout.ring_y(int(s[2])) - Layout.FLOOR_T - 0.1)
		_chain_links(view, Shapes.sag_points(a, b, float(s[4]), 24), 0.24)
	# from the crown ring of the dome, eight chains down to the top gallery's edge
	var crown := Layout.TOP + Layout.WALL_OVER + 8.3
	for q in 8:
		var deg := q * 45.0 + 22.5
		var a := Layout.at(1.0, deg, crown)
		var b := Layout.at(Layout.R_VOID - 0.1, deg, Layout.TOP - Layout.FLOOR_T - 0.1)
		_chain_links(view, Shapes.sag_points(a, b, 1.8 + rng.randf() * 1.2, 20), 0.2)

## Gibbet cages hung on chains in the void, a body's bones in each.
static func _gibbets(view: Node3D, rng: RandomNumberGenerator) -> void:
	var hangs := [[0, 150.0, 4.5], [1, 35.0, 6.0], [2, 330.0, 3.5], [3, 200.0, 5.0], [1, 250.0, 7.5]]
	for h: Array in hangs:
		var deg := float(h[1])
		var under := Layout.ring_y(int(h[0])) - Layout.FLOOR_T
		var hook := Layout.at(Layout.R_VOID + 0.6, deg, under - 0.3)
		var top := Layout.at(10.6, deg, under - float(h[2]))
		_chain_links(view, PackedVector3Array([hook, hook.lerp(top, 0.5) + Vector3(0, -0.4, 0), top]), 0.18)
		var cage := Node3D.new()
		cage.name = "Gibbet"
		cage.position = top
		cage.rotation.y = rng.randf() * TAU
		cage.rotation.z = rng.randf_range(-0.06, 0.06)
		view.dressing.add_child(cage)
		var xforms: Array = []
		for k in 10:
			var a := TAU * float(k) / 10.0
			xforms.append(Transform3D(Basis(), Vector3(sin(a) * 0.45, -0.9, cos(a) * 0.45)))
		var cm := CylinderMesh.new()
		cm.top_radius = 0.02
		cm.bottom_radius = 0.02
		cm.height = 1.7
		cm.radial_segments = 5
		cm.rings = 1
		cm.material = view._iron
		var bars := _multimesh(view, "GibbetBars", cm, xforms)
		bars.reparent(cage, false)
		for y in [-0.05, -1.75]:
			var ring := MeshInstance3D.new()
			var tm := TorusMesh.new()
			tm.inner_radius = 0.42
			tm.outer_radius = 0.5
			tm.rings = 14
			tm.ring_segments = 4
			tm.material = view._iron
			ring.mesh = tm
			ring.position.y = y
			cage.add_child(ring)
		var floor_disc := MeshInstance3D.new()
		var fm := CylinderMesh.new()
		fm.top_radius = 0.48
		fm.bottom_radius = 0.48
		fm.height = 0.04
		fm.radial_segments = 10
		fm.material = view._iron
		floor_disc.mesh = fm
		floor_disc.position.y = -1.77
		cage.add_child(floor_disc)
		var bones: Node3D = view._prop(BONES, Vector3.ZERO, 0.0, 0.17)
		if bones != null:
			bones.reparent(cage, false)
			bones.position = Vector3(0, -1.74, 0)

## Pale rags hung over the void from the balustrades' rails.
static func _rags(view: Node3D, rng: RandomNumberGenerator) -> void:
	var spots := [[0, 61.0], [1, 141.0], [1, 307.0], [2, 38.0], [3, 172.0], [4, 254.0], [2, 222.0]]
	for sp: Array in spots:
		var ring := int(sp[0])
		var deg := float(sp[1])
		if Layout.dock_gap(ring, roundf(deg / 11.25) * 11.25):
			continue
		var size := Vector2(rng.randf_range(0.9, 1.4), rng.randf_range(2.6, 4.2))
		var quad := QuadMesh.new()
		quad.size = size
		quad.subdivide_width = 8
		quad.subdivide_depth = 12
		var m := ShaderMaterial.new()
		m.shader = BANNER
		m.set_shader_parameter("folds", maxf(2.0, roundf(size.x * 1.6)))
		m.set_shader_parameter("weave_tex", load(HESSIAN % "diff"))
		m.set_shader_parameter("weave_normal", load(HESSIAN % "nor_gl"))
		m.set_shader_parameter("noise_tex", load(NOISE))
		m.set_shader_parameter("dye", Color(0.56, 0.6, 0.64))
		m.set_shader_parameter("band", Color(0.56, 0.6, 0.64))
		m.set_shader_parameter("band_at", Vector2.ZERO)
		m.set_shader_parameter("size", size)
		m.set_shader_parameter("seed", rng.randf())
		m.set_shader_parameter("sway", 0.09)
		quad.material = m
		var cloth := MeshInstance3D.new()
		cloth.name = "Rag"
		cloth.mesh = quad
		cloth.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var out := Arch.out_dir(deg)
		var rail := Layout.at(Layout.R_VOID - 0.1, deg, Layout.ring_y(ring) + Layout.PARAPET_H - 0.05)
		cloth.basis = Basis.looking_at(out, Vector3.UP)
		cloth.position = rail - Vector3(0, size.y * 0.5, 0)
		view.dressing.add_child(cloth)

## Layers of mist in the void, turning against each other; a bank of it
## over the floor of the well.
static func _mist(view: Node3D) -> void:
	for b in Layout.GALLERIES + 1:
		var y := Arch.band_span(b).x
		for layer in 2:
			var lift := 4.0 + layer * 3.5 if b < Layout.GALLERIES else 0.5 + layer * 1.4
			var radius := Layout.R_VOID - 0.2 if b < Layout.GALLERIES else Layout.R_WALL - 0.2
			_mist_sheet(view, Vector3(0, y + lift, 0), radius, 0.05 + 0.02 * b + (0.1 if b == Layout.GALLERIES else 0.0),
				1.0 if (b + layer) % 2 == 0 else -1.0)

static func _mist_sheet(view: Node3D, at: Vector3, radius: float, strength: float, turn: float) -> void:
	var pm := PlaneMesh.new()
	pm.size = Vector2(radius * 2.0, radius * 2.0)
	var m := ShaderMaterial.new()
	m.shader = MIST
	m.set_shader_parameter("noise", load(CLOUD))
	m.set_shader_parameter("strength", strength)
	m.set_shader_parameter("turn", turn)
	m.set_shader_parameter("size", radius * 2.0)
	pm.material = m
	var mi := MeshInstance3D.new()
	mi.name = "Mist"
	mi.mesh = pm
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	view.dressing.add_child(mi)

## Dust drifting in the shaft's air, catching the light.
static func _dust(view: Node3D) -> void:
	var p := GPUParticles3D.new()
	p.name = "Dust"
	p.amount = 260
	p.lifetime = 14.0
	p.preprocess = 14.0
	p.local_coords = false
	var h := Layout.TOP + Layout.WALL_OVER - Layout.bottom_y()
	p.visibility_aabb = AABB(Vector3(-22, -2, -22), Vector3(44, h + 4, 44))
	p.position = Vector3(0, Layout.bottom_y(), 0)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_height = h
	pm.emission_ring_radius = 19.0
	pm.emission_ring_inner_radius = 0.0
	pm.emission_ring_cone_angle = 90.0
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	pm.initial_velocity_min = 0.02
	pm.initial_velocity_max = 0.12
	pm.gravity = Vector3(0, -0.01, 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 6.0
	pm.turbulence_influence_min = 0.05
	pm.turbulence_influence_max = 0.15
	pm.scale_min = 0.5
	pm.scale_max = 1.2
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.2, 0.8, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.05, 0.05)
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.albedo_texture = load(GLOW)
	m.albedo_color = Color(0.7, 0.8, 0.95, 0.55)
	m.vertex_color_use_as_albedo = true
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	quad.material = m
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	view.dressing.add_child(p)

# ------------------------------------------------------------------ stone

## Roots through the dome and the upper wall: tapering, wandering strands.
static func _roots(view: Node3D, rng: RandomNumberGenerator) -> void:
	var mat: Material = view.surf("medieval_wood", Color(0.24, 0.2, 0.17), 1.0,
		{"mapping": 1, "grime": 0.0, "streaks": 0.0, "macro": 0.4, "rough": 0.9})
	var y0 := Layout.TOP + Layout.WALL_OVER
	for k in 22:
		var deg := rng.randf() * 360.0
		var start: Vector3
		var length := rng.randf_range(2.5, 7.5)
		if k < 14:
			# out of the dome's joints
			var t := rng.randf_range(0.15, 0.85)
			var ang := t * PI * 0.5
			start = Layout.at(Layout.R_WALL * cos(ang) - 0.2, deg, y0 + 8.5 * sin(ang) - 0.2)
		else:
			# out of the wall high over the top gallery
			start = Layout.at(Layout.R_WALL - 0.05, deg, y0 - rng.randf_range(0.5, 3.0))
		_root(view, mat, start, length, rng.randf_range(0.05, 0.12), rng)

static func _root(view: Node3D, mat: Material, start: Vector3, length: float, girth: float, rng: RandomNumberGenerator) -> void:
	var p := Arch.Piece.new(start)
	var n := 12
	var sides := 6
	var pts: Array = [start]
	var drift := Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized() * 0.25
	for j in range(1, n + 1):
		var prev: Vector3 = pts[j - 1]
		var step := length / n
		var wob := Vector3(rng.randf_range(-0.15, 0.15), 0, rng.randf_range(-0.15, 0.15))
		pts.append(prev + Vector3(0, -step, 0) + (drift + wob) * step)
	for j in n:
		var a: Vector3 = pts[j]
		var b: Vector3 = pts[j + 1]
		var ra := girth * (1.0 - float(j) / n) + 0.006
		var rb := girth * (1.0 - float(j + 1) / n) + 0.004
		var dir := (b - a).normalized()
		var s1 := dir.cross(Vector3.RIGHT).normalized()
		var s2 := dir.cross(s1).normalized()
		for k in sides:
			var t0 := TAU * float(k) / sides
			var t1 := TAU * float(k + 1) / sides
			var o0 := s1 * cos(t0) + s2 * sin(t0)
			var o1 := s1 * cos(t1) + s2 * sin(t1)
			var q := [a + o0 * ra, a + o1 * ra, b + o1 * rb, b + o0 * rb]
			var v0 := float(j) * length / n
			var v1 := float(j + 1) * length / n
			p.quad(q, [o0, o1, o1, o0], [Vector2(t0 * 0.1, v0), Vector2(t1 * 0.1, v0), Vector2(t1 * 0.1, v1), Vector2(t0 * 0.1, v1)], o0 + o1)
	view._batch(view.dressing, "Root", mat, Transform3D(Basis(), p.origin), p.arrays())

## Webs in the arcade's corners, high up where the arch meets the pilaster.
static func _webs(view: Node3D) -> void:
	var webs: Array = []
	for b in Layout.GALLERIES + 1:
		var span := Arch.band_span(b)
		for k in Layout.SEGMENTS:
			if k % 2 != 0 or (k + b * 3) % 5 != 0:
				continue
			var deg := k * 360.0 / Layout.SEGMENTS
			for side: float in [-1.0, 1.0]:
				if (k + int(side)) % 3 == 0:
					continue
				var at := Layout.at(Layout.R_WALL - 0.5, deg + side * 3.2, span.y - 0.9)
				var facing := -Arch.out_dir(deg) + Vector3(0, -0.4, 0)
				webs.append([at, facing, 1.6])
	view._webs(webs, Color(0.62, 0.68, 0.74), 0.55)

## Heaps of bones against the wall, one on each gallery and two below.
static func _bones(view: Node3D, rng: RandomNumberGenerator) -> void:
	for i in Layout.GALLERIES + 1:
		for q in (2 if i == Layout.GALLERIES else 1):
			var deg := 0.0
			for tries in 12:
				var k := rng.randi_range(0, 7) * 4 + 3
				deg = k * 360.0 / Layout.SEGMENTS
				if i == Layout.GALLERIES or (not Arch.ramp_at(i, deg, 10.0) and not Arch.dropped(i, deg) and not (i >= 1 and Arch.ramp_at(i - 1, deg, 10.0))):
					break
			var y := Arch.band_span(i).x
			view._prop(BONES, Layout.at(19.6, deg, y + 0.01), deg + 90.0 + rng.randf_range(-15, 15), 0.5)

## Fallen stone on the edges where a gallery broke away.
static func _rubble(view: Node3D) -> void:
	for d: Array in Layout.DROPS:
		var ring := int(d[0])
		var first := float(d[1])
		for k in int(d[2]) * 2:
			var deg := first + 360.0 / Layout.SEGMENTS * (float(k) + 0.5) * 0.5
			view._rubble(Layout.at(16.2, deg, Layout.ring_y(ring)), 0.7, 5, 0.3)

# ------------------------------------------------------------------ bottom

## The pool's surface (the gate), and the candles round it.
static func _pool(view: Node3D, rng: RandomNumberGenerator, headless: bool) -> void:
	var by := Layout.bottom_y()
	var disc := PlaneMesh.new()
	disc.size = Vector2(15.0, 15.0)
	var m := ShaderMaterial.new()
	m.shader = POOL
	m.set_shader_parameter("noise", load(NOISE))
	disc.material = m
	var mi := MeshInstance3D.new()
	mi.name = "Pool"
	mi.mesh = disc
	mi.position = Vector3(0, by + 0.012, 0)
	# a disc: the plane's corners lie under the dark band and the floor
	view.dressing.add_child(mi)
	for q in 12:
		var deg := q * 30.0 + 15.0
		_candles(view, Layout.at(8.7, deg, by), rng, 4 if q % 3 == 0 else 2, q % 4 == 0)
	if not headless:
		var glow := Sprite3D.new()
		glow.texture = load(GLOW)
		glow.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		glow.shaded = false
		glow.modulate = Color(SOUL.r, SOUL.g, SOUL.b, 0.12)
		glow.pixel_size = 0.03
		glow.position = Vector3(0, by + 1.5, 0)
		view.dressing.add_child(glow)
