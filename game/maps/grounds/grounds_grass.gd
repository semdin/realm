extends Node3D

## Grass round the camera on the grounds: tufts of real blades (geometry, no
## alpha cards) wherever the terrain is painted with a grassy texture, placed
## and coloured on the GPU from Terrain3D's maps (assets/shaders/
## grass_particles.gdshader), drawn with assets/shaders/grass_tuft.gdshader.
##
## A square grid of GPUParticles3D cells (CELL metres, an odd count a side)
## follows the camera in whole metres; every particle is one tuft at a
## world-anchored spot, so moving the grid restarts the cells (the GPU
## recomputes every tuft, no CPU work) without a tuft shifting. Cells are
## culled by their own box. The tufts shrink to nothing toward the reach, so
## there is no edge, and cast no shadow (they take the sun's and the trees').
##
## Past FAR_RING the cells are a sparser band of wider tufts. No grass grows
## where paving, floors or platforms lie on the ground (MASK).
##
## The quality preset (QualityPreset "grass_reach", "grass_spacing") sets how
## far it reaches and how close the tufts stand; reach 0 turns it off. Costs
## measured on the Intel iGPU (1600x900) are in the preset's comment.

const PROCESS_SHADER := preload("res://assets/shaders/grass_particles.gdshader")
## Where no grass grows (paving, floors, platforms on the ground): baked by
## grounds_grass_bake.gd (`--bake-grass-mask`), 1 m cells over the whole map.
const MASK := "res://assets/terrain/grounds/grass_mask.png"
const DRAW_SHADER := preload("res://assets/shaders/grass_tuft.gdshader")
## A grid cell (m).
const CELL := 12.0
## The process rate of the wind's gusts.
const FIXED_FPS := 30
## How much grass each terrain texture carries, by its name in
## grounds_assets.tres; any other texture carries none.
const TEXTURE_GRASS := {
	"grass_meadow": 1.0,
	"grass_lush": 1.0,
	"moor_grass": 0.8,
	"forest_floor": 0.25,
}
## Blades in a tuft, and how far their roots spread (m, before the
## particle's width scale).
const BLADES := 9
const ROOT_SPREAD := 0.21
## Cells this many rings out from the camera's (past ~18 m) are the far band:
## their tufts stand FAR_SPACING times farther apart and FAR_WIDTH times
## wider, a quarter of the tufts for the same cover where the blades are
## already shrinking into the ground.
const FAR_RING := 2
const FAR_SPACING := 1.6
const FAR_WIDTH := 1.35

var terrain: Terrain3D
var reach := 0.0
var spacing := 0.4
var _cells: Array[GPUParticles3D] = []
var _offsets: Array[Vector2] = []
## The grid step of each cell's tufts (the near or the far spacing).
var _steps: Array[float] = []
var _near_mat: ShaderMaterial
var _far_mat: ShaderMaterial
var _draw_mat: ShaderMaterial
var _mesh: ArrayMesh
var _last := Vector3.INF


func _init() -> void:
	name = "Grass"


## Builds the materials once (the terrain's maps are bound here: they do not
## change while the map is up) and the grid for `preset`.
func setup(p_terrain: Terrain3D, preset: Dictionary) -> void:
	terrain = p_terrain
	if DisplayServer.get_name() == "headless":
		return
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.02
	noise.fractal_octaves = 3
	var tex := NoiseTexture2D.new()
	tex.noise = noise
	tex.seamless = true
	tex.width = 256
	tex.height = 256
	var mask: Texture2D = load(MASK) as Texture2D if ResourceLoader.exists(MASK) else null
	_near_mat = _place_material(tex, mask)
	_far_mat = _place_material(tex, mask)
	_far_mat.set_shader_parameter("width_scale", FAR_WIDTH)
	_draw_mat = ShaderMaterial.new()
	_draw_mat.shader = DRAW_SHADER
	_mesh = _tuft_mesh()
	apply_quality(preset)


## A placing material bound to the terrain's maps, the noise and the mask.
## The maps go straight to the RenderingServer (texture arrays by RID), so
## each material is bound on its own.
func _place_material(noise: Texture2D, mask: Texture2D) -> ShaderMaterial:
	var p := ShaderMaterial.new()
	p.shader = PROCESS_SHADER
	p.set_shader_parameter("patch_noise", noise)
	var span := float(terrain.region_size) * terrain.vertex_spacing
	if mask != null:
		p.set_shader_parameter("grass_mask", mask)
		var lo := Vector2i(1 << 20, 1 << 20)
		var hi := -lo
		for loc: Vector2i in terrain.data.get_region_locations():
			lo = Vector2i(mini(lo.x, loc.x), mini(lo.y, loc.y))
			hi = Vector2i(maxi(hi.x, loc.x), maxi(hi.y, loc.y))
		p.set_shader_parameter("mask_min", Vector2(lo) * span + Vector2(terrain.global_position.x, terrain.global_position.z))
		p.set_shader_parameter("mask_size", float(maxi(hi.x - lo.x, hi.y - lo.y) + 1) * span)
	var data := terrain.data
	var assets := terrain.assets
	p.set_shader_parameter("_vertex_spacing", terrain.vertex_spacing)
	p.set_shader_parameter("_vertex_density", 1.0 / terrain.vertex_spacing)
	p.set_shader_parameter("_region_size", float(terrain.region_size))
	p.set_shader_parameter("_region_texel_size", 1.0 / float(terrain.region_size))
	p.set_shader_parameter("_region_map_size", 32)
	p.set_shader_parameter("_region_map", data.get_region_map())
	p.set_shader_parameter("terrain_origin", terrain.global_position)
	var rid := p.get_rid()
	RenderingServer.material_set_param(rid, "_height_maps", data.get_height_maps_rid())
	RenderingServer.material_set_param(rid, "_control_maps", data.get_control_maps_rid())
	RenderingServer.material_set_param(rid, "_color_maps", data.get_color_maps_rid())
	RenderingServer.material_set_param(rid, "_texture_array_albedo", assets.get_albedo_array_rid())
	var colours := PackedColorArray()
	colours.resize(32)
	colours.fill(Color.WHITE)
	var given: PackedColorArray = assets.get_texture_colors()
	for i in mini(given.size(), 32):
		colours[i] = given[i]
	var scales := PackedFloat32Array()
	scales.resize(32)
	scales.fill(0.1)
	var given_scales: PackedFloat32Array = assets.get_texture_uv_scales()
	for i in mini(given_scales.size(), 32):
		scales[i] = given_scales[i]
	var density := PackedFloat32Array()
	density.resize(32)
	var names: PackedStringArray = terrain.get("texture_names")
	for i in mini(names.size(), 32):
		density[i] = float(TEXTURE_GRASS.get(names[i], 0.0))
	p.set_shader_parameter("_texture_color_array", colours)
	p.set_shader_parameter("_texture_uv_scale_array", scales)
	p.set_shader_parameter("id_density", density)
	return p


## The preset's reach and spacing: the grid is rebuilt only when they change.
func apply_quality(preset: Dictionary) -> void:
	if _near_mat == null:
		return
	var new_reach := float(preset.get("grass_reach", 0.0))
	var new_spacing := float(preset.get("grass_spacing", 0.4))
	if is_equal_approx(new_reach, reach) and is_equal_approx(new_spacing, spacing) and not _cells.is_empty():
		return
	reach = new_reach
	spacing = new_spacing
	_clear()
	if reach <= 0.0:
		set_process(false)
		return
	# an odd count of cells a side whose half covers the reach
	var grid := 2 * ceili(maxf(reach - CELL * 0.5, 0.0) / CELL) + 1
	var near_rows := maxi(int(CELL / spacing), 1)
	var far_rows := maxi(int(CELL / (spacing * FAR_SPACING)), 1)
	for pair: Array in [[_near_mat, near_rows], [_far_mat, far_rows]]:
		var mat: ShaderMaterial = pair[0]
		mat.set_shader_parameter("instance_rows", int(pair[1]))
		mat.set_shader_parameter("instance_spacing", CELL / float(pair[1]))
		mat.set_shader_parameter("max_dist", reach)
	var heights: Vector2 = terrain.data.get_height_range()
	var low := minf(heights.x, heights.y) + terrain.global_position.y
	var high := maxf(heights.x, heights.y) + terrain.global_position.y
	var box := AABB(Vector3(-CELL * 0.5 - 1.0, low - 2.0, -CELL * 0.5 - 1.0),
		Vector3(CELL + 2.0, high - low + 4.0, CELL + 2.0))
	var half := grid / 2
	for x in range(-half, half + 1):
		for z in range(-half, half + 1):
			var far := maxi(absi(x), absi(z)) >= FAR_RING
			var rows := far_rows if far else near_rows
			var cell := GPUParticles3D.new()
			cell.amount = rows * rows
			cell.lifetime = 600.0
			cell.explosiveness = 1.0
			cell.fixed_fps = FIXED_FPS
			cell.preprocess = 1.0 / float(FIXED_FPS)
			cell.interpolate = false
			cell.process_material = _far_mat if far else _near_mat
			cell.draw_pass_1 = _mesh
			cell.material_override = _draw_mat
			cell.visibility_aabb = box
			cell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			cell.use_fixed_seed = true
			cell.seed = 1
			add_child(cell)
			cell.emitting = true
			_cells.append(cell)
			_offsets.append(Vector2(x, z) * CELL)
			_steps.append(CELL / float(rows))
	_last = Vector3.INF
	set_process(true)


func _clear() -> void:
	for cell in _cells:
		cell.queue_free()
	_cells.clear()
	_offsets.clear()
	_steps.clear()


## The grid follows the camera in whole metres.
func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var at := camera.global_position
	if Vector2(at.x - _last.x, at.z - _last.z).length_squared() < 1.0:
		return
	_last = at
	var snap := Vector2(roundf(at.x), roundf(at.z))
	RenderingServer.material_set_param(_near_mat.get_rid(), "camera_position", at)
	RenderingServer.material_set_param(_far_mat.get_rid(), "camera_position", at)
	for i in _cells.size():
		var step := _steps[i]
		var p := ((snap + _offsets[i]) / step).round() * step
		_cells[i].global_position = Vector3(p.x, 0.0, p.y)
		_cells[i].restart(true)


## One tuft: BLADES tapering blades bent at their middle, their roots spread
## over a disc as wide as the grid spacing (so the cover reads as a sward,
## not as clumps), a unit high at most (the particle scales it), UV.y 0 at
## the root and 1 at the tip, normals leaning up so the tuft lights like the
## ground. Five vertices a blade. Seeded, so every run draws the same tuft.
static func _tuft_mesh() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7041
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	const ROWS := [0.0, 0.5]
	for b in BLADES:
		var around := TAU * (float(b) + rng.randf_range(-0.4, 0.4)) / BLADES
		var root := Vector3(cos(around), 0.0, sin(around)) * ROOT_SPREAD * sqrt(rng.randf_range(0.05, 1.0))
		var bend_to := around + rng.randf_range(-1.2, 1.2)
		var out := Vector3(cos(bend_to), 0.0, sin(bend_to))
		var tall := rng.randf_range(0.55, 1.0)
		var lean := rng.randf_range(0.1, 0.5)
		var face := bend_to + rng.randf_range(-0.6, 0.6) + PI * 0.5
		var side := Vector3(cos(face), 0.0, sin(face))
		var wide := rng.randf_range(0.022, 0.034)
		var centre := func(t: float) -> Vector3:
			return root + out * lean * tall * pow(t, 1.7) + Vector3.UP * tall * t * (1.0 - 0.18 * lean * t)
		var first := verts.size()
		for t: float in ROWS:
			var c: Vector3 = centre.call(t)
			var along: Vector3 = (centre.call(t + 0.05) - c).normalized()
			var n := side.cross(along).normalized()
			n = (n + Vector3.UP * 1.4).normalized()
			var w := wide * pow(1.0 - t, 0.8)
			for s in [-0.5, 0.5]:
				verts.append(c + side * w * s)
				normals.append(n)
				uvs.append(Vector2(s + 0.5, t))
		verts.append(centre.call(1.0))
		normals.append(Vector3.UP)
		uvs.append(Vector2(0.5, 1.0))
		for r in ROWS.size() - 1:
			var a := first + r * 2
			index.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
		var last := first + (ROWS.size() - 1) * 2
		index.append_array([last, last + 1, last + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
