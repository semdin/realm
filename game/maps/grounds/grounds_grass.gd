extends Node3D

## Grass round the camera on the grounds: tufts of real blades (geometry, no
## alpha cards) wherever the terrain is painted with a grassy texture, placed
## and coloured on the GPU from Terrain3D's maps (assets/shaders/
## grass_particles.gdshader), drawn with assets/shaders/grass_tuft.gdshader.
##
## Four layers, each a square grid of GPUParticles3D cells that follows the
## camera in whole lattice steps (LAYERS):
##   detail   dense, fine blades by the camera, gone by a few metres out;
##   field    wider tufts out to its reach, widening and flattening into the
##            ground's colour as they go;
##   far      a quarter as many, wider tufts taking over in the field's fade
##            band and going on to the far reach;
##   flowers  a scatter of wildflower clumps (white, yellow, violet).
## Every particle is one tuft at a point of its layer's world lattice, its
## randoms hashed from the lattice coordinate, so moving the grid (the GPU
## re-places every tuft, no CPU work) never changes a tuft. The fade with
## distance is the draw shader's, every frame, so nothing steps as you walk:
## each tuft ends at a distance of its own, so the cover thins out toward a
## layer's reach instead of sinking (which read as grass sprouting ahead of
## you on a broom).
## Cells are culled by their own box. No shadows cast (they take the sun's
## and the trees'). Bodies walking through part it (`actors`, the nearest
## ACTORS within ACTOR_REACH of the camera).
##
## No grass grows where paving, floors or platforms lie on the ground (MASK).
##
## The quality preset sets each layer's reach and spacing (QualityPreset
## "grass_reach"/"grass_spacing", "grass_detail_reach"/"grass_detail_spacing",
## "grass_far_reach"/"grass_far_spacing", "grass_flower_reach"); a reach of 0
## leaves the layer out. Costs measured on
## the Intel iGPU (1600x900) are in the preset's comment.

const PROCESS_SHADER := preload("res://assets/shaders/grass_particles.gdshader")
const DRAW_SHADER := preload("res://assets/shaders/grass_tuft.gdshader")
## Where no grass grows (paving, floors, platforms on the ground): baked by
## grounds_grass_bake.gd (`--bake-grass-mask`), 1 m cells over the whole map.
const MASK := "res://assets/terrain/grounds/grass_mask.png"
## The field layer's cell (m); the detail and flower layers' are sized to
## make their grids 3 x 3.
const CELL := 8.0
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
## ... and how many wildflowers (a scatter, not a carpet: the owner asked for
## far fewer on 2026-12-03).
const TEXTURE_FLOWERS := {
	"grass_meadow": 0.16,
	"grass_lush": 0.22,
	"moor_grass": 0.07,
}
## Bodies that part the grass: at most this many, within this of the camera.
const ACTORS := 8
const ACTOR_REACH := 24.0
const ACTOR_RADIUS := 0.95

## Each layer: its preset keys, the placing and drawing parameters, its mesh.
## A layer with "inner" takes over beyond that layer: it places nothing inside
## it and grows in over the inner layer's fade band as the inner one thins
## out there (so the grass goes on to the far reach at a quarter of the
## tufts, each wider).
const LAYERS := {
	"detail": {
		"reach_key": "grass_detail_reach", "spacing_key": "grass_detail_spacing",
		"salt": 11, "grid": 3, "densities": TEXTURE_GRASS,
		"place": {"height_min": 0.26, "height_max": 0.5, "width_scale": 1.0},
		"draw": {"fade_start": 0.5, "shrink": 0.25, "widen": 0.25, "widen_from": 3.0, "flatten": 0.2},
		"mesh": {"blades": 10, "spread": 0.2, "wide": [0.016, 0.026], "tall": [0.55, 1.0], "seed": 9311},
	},
	"field": {
		"reach_key": "grass_reach", "spacing_key": "grass_spacing",
		"salt": 23, "grid": 0, "densities": TEXTURE_GRASS,
		"place": {"height_min": 0.3, "height_max": 0.58, "width_scale": 1.0},
		"draw": {"fade_start": 0.55, "shrink": 0.2, "widen": 1.1, "widen_from": 5.0, "flatten": 0.7},
		"mesh": {"blades": 9, "spread": 0.3, "wide": [0.03, 0.045], "tall": [0.55, 1.0], "seed": 7041},
	},
	"far": {
		"reach_key": "grass_far_reach", "spacing_key": "grass_far_spacing", "inner": "field",
		"salt": 41, "grid": 5, "densities": TEXTURE_GRASS,
		"place": {"height_min": 0.32, "height_max": 0.58, "width_scale": 1.0},
		"draw": {"fade_start": 0.6, "shrink": 0.25, "widen": 0.8, "flatten": 0.75},
		"mesh": {"blades": 14, "spread": 0.55, "wide": [0.055, 0.085], "tall": [0.55, 1.0], "seed": 4417},
	},
	"flowers": {
		"reach_key": "grass_flower_reach", "spacing": 1.0,
		"salt": 37, "grid": 3, "densities": TEXTURE_FLOWERS,
		"place": {"height_min": 0.34, "height_max": 0.56, "width_scale": 1.0, "random_spacing": 1.7,
			"patch_low": 0.55, "patch_high": 0.72, "patch_bias": 0.0, "patch_scale": 0.06},
		"draw": {"fade_start": 0.55, "shrink": 0.2, "widen": 0.5, "widen_from": 4.0, "flatten": 0.15, "flowers": true},
		"mesh": {"flowers": 3, "seed": 5127},
	},
}

var terrain: Terrain3D
## The preset last applied, by layer: [reach, spacing].
var _applied := {}
## Layer name -> {"place": ShaderMaterial, "draw": ShaderMaterial,
## "mesh": Mesh, "cells": Array of GPUParticles3D, "offsets": Array of
## Vector2, "step": float}
var _layers := {}
var _noise: Texture2D
var _mask: Texture2D
var _last := Vector3.INF
var _actors := PackedVector4Array()


func _init() -> void:
	name = "Grass"


## Builds each layer's materials and mesh once (the terrain's maps are bound
## here: they do not change while the map is up), then the grids for
## `preset`.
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
	_noise = tex
	_mask = load(MASK) as Texture2D if ResourceLoader.exists(MASK) else null
	_actors.resize(ACTORS)
	for layer_name: String in LAYERS:
		var spec: Dictionary = LAYERS[layer_name]
		var place := _place_material(spec)
		var draw := ShaderMaterial.new()
		draw.shader = DRAW_SHADER
		var draw_params: Dictionary = spec["draw"]
		for key: String in draw_params:
			draw.set_shader_parameter(key, draw_params[key])
		var mesh_spec: Dictionary = spec["mesh"]
		var mesh: Mesh = _flower_mesh(mesh_spec) if mesh_spec.has("flowers") else _tuft_mesh(mesh_spec)
		_layers[layer_name] = {"place": place, "draw": draw, "mesh": mesh, "cells": [], "offsets": [], "step": 1.0}
	apply_quality(preset)


## A placing material bound to the terrain's maps, the noise and the mask.
## The maps go straight to the RenderingServer (texture arrays by RID), so
## each material is bound on its own.
func _place_material(spec: Dictionary) -> ShaderMaterial:
	var p := ShaderMaterial.new()
	p.shader = PROCESS_SHADER
	p.set_shader_parameter("patch_noise", _noise)
	p.set_shader_parameter("salt", int(spec["salt"]))
	var place_params: Dictionary = spec["place"]
	for key: String in place_params:
		p.set_shader_parameter(key, place_params[key])
	var span := float(terrain.region_size) * terrain.vertex_spacing
	if _mask != null:
		p.set_shader_parameter("grass_mask", _mask)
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
	var table: Dictionary = spec["densities"]
	for i in mini(names.size(), 32):
		density[i] = float(table.get(names[i], 0.0))
	p.set_shader_parameter("_texture_color_array", colours)
	p.set_shader_parameter("_texture_uv_scale_array", scales)
	p.set_shader_parameter("id_density", density)
	return p


## The preset's reach and spacing per layer: a layer's grid is rebuilt only
## when they change.
func apply_quality(preset: Dictionary) -> void:
	if _layers.is_empty():
		return
	var any := false
	for layer_name: String in LAYERS:
		var spec: Dictionary = LAYERS[layer_name]
		var reach := float(preset.get(spec["reach_key"], 0.0))
		var spacing := float(spec["spacing"]) if spec.has("spacing") else float(preset.get(spec["spacing_key"], 0.4))
		# a layer beyond another: the inner one's fade band (none: from the camera)
		var inner := Vector2.ZERO
		if spec.has("inner"):
			var inner_spec: Dictionary = LAYERS[spec["inner"]]
			var inner_reach := float(preset.get(inner_spec["reach_key"], 0.0))
			if inner_reach >= reach:
				reach = 0.0
			inner = Vector2(inner_reach * float(inner_spec["draw"]["fade_start"]), inner_reach)
		any = any or reach > 0.0
		var key := [reach, spacing, inner]
		if _applied.get(layer_name) == key:
			continue
		_applied[layer_name] = key
		_build_layer(layer_name, reach, spacing, inner)
	_last = Vector3.INF
	set_process(any)


func _build_layer(layer_name: String, reach: float, spacing: float, inner: Vector2) -> void:
	var layer: Dictionary = _layers[layer_name]
	var spec: Dictionary = LAYERS[layer_name]
	for old: GPUParticles3D in layer["cells"]:
		old.queue_free()
	layer["cells"] = []
	layer["offsets"] = []
	if reach <= 0.0:
		return
	# the grid: a fixed 3 x 3 sized to the reach, or CELL cells, an odd count
	# a side whose half covers the reach (and the placing's slack)
	var grid: int = spec["grid"]
	var cell_size := CELL
	if grid > 0:
		cell_size = 2.0 * (reach + 1.5) / float(grid)
	else:
		grid = 2 * ceili(maxf(reach + 1.5 - CELL * 0.5, 0.0) / CELL) + 1
	var rows := maxi(int(cell_size / spacing), 1)
	var step := cell_size / float(rows)
	layer["step"] = step
	var place: ShaderMaterial = layer["place"]
	place.set_shader_parameter("instance_rows", rows)
	place.set_shader_parameter("instance_spacing", step)
	place.set_shader_parameter("max_dist", reach)
	place.set_shader_parameter("min_dist", inner.x)
	var draw := layer["draw"] as ShaderMaterial
	draw.set_shader_parameter("reach", reach)
	if inner.y > 0.0:
		draw.set_shader_parameter("fade_in_from", inner.x)
		draw.set_shader_parameter("fade_in_to", inner.y)
		draw.set_shader_parameter("widen_from", inner.x)
	var heights: Vector2 = terrain.data.get_height_range()
	var low := minf(heights.x, heights.y) + terrain.global_position.y
	var high := maxf(heights.x, heights.y) + terrain.global_position.y
	var box := AABB(Vector3(-cell_size * 0.5 - 1.5, low - 2.0, -cell_size * 0.5 - 1.5),
		Vector3(cell_size + 3.0, high - low + 4.0, cell_size + 3.0))
	var half := grid / 2
	var cells: Array = layer["cells"]
	var offsets: Array = layer["offsets"]
	for x in range(-half, half + 1):
		for z in range(-half, half + 1):
			var cell := GPUParticles3D.new()
			cell.name = "%s_%d_%d" % [layer_name, x, z]
			cell.amount = rows * rows
			cell.lifetime = 600.0
			cell.explosiveness = 1.0
			cell.fixed_fps = FIXED_FPS
			cell.preprocess = 1.0 / float(FIXED_FPS)
			cell.interpolate = false
			cell.process_material = place
			cell.draw_pass_1 = layer["mesh"]
			cell.material_override = layer["draw"]
			cell.visibility_aabb = box
			cell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			cell.use_fixed_seed = true
			cell.seed = 1
			add_child(cell)
			cell.emitting = true
			cells.append(cell)
			offsets.append(Vector2(x, z) * cell_size)


## The grids follow the camera in whole lattice steps once it has moved a
## metre; the bodies that part the grass are gathered every frame.
func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var at := camera.global_position
	_gather_actors(at)
	if Vector2(at.x - _last.x, at.z - _last.z).length_squared() < 1.0:
		return
	_last = at
	var snap := Vector2(roundf(at.x), roundf(at.z))
	for layer_name: String in _layers:
		var layer: Dictionary = _layers[layer_name]
		var cells: Array = layer["cells"]
		if cells.is_empty():
			continue
		RenderingServer.material_set_param((layer["place"] as ShaderMaterial).get_rid(), "camera_position", at)
		var step: float = layer["step"]
		var offsets: Array = layer["offsets"]
		for i in cells.size():
			var p: Vector2 = ((snap + offsets[i]) / step).round() * step
			var cell: GPUParticles3D = cells[i]
			cell.global_position = Vector3(p.x, 0.0, p.y)
			cell.restart(true)


## The player and the nearest other bodies within ACTOR_REACH of the camera.
func _gather_actors(at: Vector3) -> void:
	var main := get_tree().current_scene
	var found: Array = []
	var me: Variant = main.get("player") if main != null else null
	if me is Node3D and is_instance_valid(me):
		found.append([0.0, (me as Node3D).global_position])
	var others: Variant = main.get("others") if main != null else null
	if others is Dictionary and (others as Dictionary).has("positions"):
		var positions: PackedVector3Array = others["positions"]
		var reach2 := ACTOR_REACH * ACTOR_REACH
		for p: Vector3 in positions:
			var d2 := Vector2(p.x - at.x, p.z - at.z).length_squared()
			if d2 < reach2:
				found.append([d2, p])
	if found.size() > ACTORS:
		found.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for i in ACTORS:
		if i < found.size():
			var p: Vector3 = found[i][1]
			_actors[i] = Vector4(p.x, p.y, p.z, ACTOR_RADIUS)
		else:
			_actors[i] = Vector4.ZERO
	for layer_name: String in _layers:
		var layer: Dictionary = _layers[layer_name]
		if not (layer["cells"] as Array).is_empty():
			RenderingServer.material_set_param((layer["place"] as ShaderMaterial).get_rid(), "actors", _actors)


## One tuft: spec["blades"] tapering blades bent at their middle, their roots
## spread over a disc of spec["spread"] (as wide as the lattice step, so the
## cover reads as a sward, not as clumps), a unit high at most (the particle
## scales it), UV.y 0 at the root and 1 at the tip, normals leaning up so the
## tuft lights like the ground. Five vertices a blade. Seeded, so every run
## draws the same tuft.
static func _tuft_mesh(spec: Dictionary) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(spec["seed"])
	var blades: int = spec["blades"]
	var spread: float = spec["spread"]
	var wide_range: Array = spec["wide"]
	var tall_range: Array = spec["tall"]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	for b in blades:
		var around := TAU * (float(b) + rng.randf_range(-0.4, 0.4)) / blades
		var root := Vector3(cos(around), 0.0, sin(around)) * spread * sqrt(rng.randf_range(0.05, 1.0))
		var bend_to := around + rng.randf_range(-1.2, 1.2)
		var out := Vector3(cos(bend_to), 0.0, sin(bend_to))
		var tall := rng.randf_range(float(tall_range[0]), float(tall_range[1]))
		var lean := rng.randf_range(0.1, 0.5)
		var face := bend_to + rng.randf_range(-0.6, 0.6) + PI * 0.5
		var side := Vector3(cos(face), 0.0, sin(face))
		var wide := rng.randf_range(float(wide_range[0]), float(wide_range[1]))
		_blade(verts, normals, uvs, index, root, out, side, tall, lean, wide)
	return _mesh(verts, normals, uvs, index)


## One blade: two pairs of vertices (root, middle) and the tip.
static func _blade(verts: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array,
		index: PackedInt32Array, root: Vector3, out: Vector3, side: Vector3, tall: float, lean: float,
		wide: float) -> void:
	var centre := func(t: float) -> Vector3:
		return root + out * lean * tall * pow(t, 1.7) + Vector3.UP * tall * t * (1.0 - 0.18 * lean * t)
	var first := verts.size()
	for t: float in [0.0, 0.5]:
		var c: Vector3 = centre.call(t)
		var along: Vector3 = (centre.call(t + 0.05) - c).normalized()
		var n := side.cross(along).normalized()
		n = (n + Vector3.UP * 1.4).normalized()
		var w := wide * pow(1.0 - t, 0.8)
		for s: float in [-0.5, 0.5]:
			verts.append(c + side * w * s)
			normals.append(n)
			uvs.append(Vector2(s + 0.5, t))
	verts.append(centre.call(1.0))
	normals.append(Vector3.UP)
	uvs.append(Vector2(0.5, 1.0))
	index.append_array([first, first + 1, first + 2, first + 1, first + 3, first + 2, first + 2, first + 3, first + 4])


## A wildflower clump: spec["flowers"] thin stems, each topped by a small
## cup of five rounded petals tilted up (UV.x >= 2: the draw shader colours
## them by the tuft's random, UV2.x running 0 at the heart to 1 at the petal
## tip for the yellow eye), a unit high at most. The petals carry UV.y 1 so
## they bend with the stem's tip.
static func _flower_mesh(spec: Dictionary) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(spec["seed"])
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	var count: int = spec["flowers"]
	for f in count:
		var around := TAU * float(f) / float(count) + rng.randf_range(-0.5, 0.5)
		var root := Vector3(cos(around), 0.0, sin(around)) * rng.randf_range(0.04, 0.16)
		var tall := rng.randf_range(0.65, 1.0)
		var out := Vector3(cos(around), 0.0, sin(around))
		var lean := rng.randf_range(0.05, 0.2)
		var side := Vector3(-sin(around), 0.0, cos(around))
		_blade(verts, normals, uvs, index, root, out, side, tall, lean, 0.012)
		var top: Vector3 = root + out * lean * tall + Vector3.UP * tall * (1.0 - 0.18 * lean)
		var tilt := Basis(side, rng.randf_range(-0.3, 0.3))
		var r := rng.randf_range(0.045, 0.065)
		var cup := deg_to_rad(rng.randf_range(20.0, 38.0))
		var spin := rng.randf_range(0.0, TAU)
		for k in 5:
			var a := spin + TAU * float(k) / 5.0
			var flat := Vector3(cos(a), 0.0, sin(a))
			var dir: Vector3 = tilt * (flat * cos(cup) + Vector3.UP * sin(cup))
			var across: Vector3 = tilt * Vector3(-sin(a), 0.0, cos(a))
			var n: Vector3 = (dir.cross(across) * -1.0).normalized()
			if n.y < 0.0:
				n = -n
			n = (n + Vector3.UP).normalized()
			var first := verts.size()
			for p: Array in [[0.0, 0.0], [0.55, 0.24], [0.55, -0.24], [1.0, 0.0]]:
				verts.append(top + dir * r * float(p[0]) + across * r * float(p[1]))
				normals.append(n)
				uvs.append(Vector2(2.0, 1.0))
			index.append_array([first, first + 1, first + 3, first, first + 3, first + 2])
	var uv2 := PackedVector2Array()
	uv2.resize(verts.size())
	# the petals' own run, heart (0) to tip (1); the stems 0
	var petal_t := [0.0, 0.55, 0.55, 1.0]
	var k2 := 0
	for v in verts.size():
		if uvs[v].x >= 2.0:
			uv2[v] = Vector2(float(petal_t[k2 % 4]), 0.0)
			k2 += 1
	return _mesh(verts, normals, uvs, index, uv2)


static func _mesh(verts: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array,
		index: PackedInt32Array, uv2: PackedVector2Array = PackedVector2Array()) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	if not uv2.is_empty():
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
