extends Node3D
class_name FrostFX

## Frost Grip's ice, built as solids and not as glowing cards. A SpellEffect
## stage builds one through a `custom` layer ({"kind": "custom", "fx": part}):
##
##   cast    a small crystal grows on the wand tip, a cold glow in its heart,
##           as specks of frost are drawn into it; it is spent as the bolt
##           leaves;
##   flight  the bolt: a long double-pointed crystal spinning about its length
##           down the aim, a cold glow in its heart, chips of ice wheeling
##           round it, glinting frost and cold vapour left hanging behind;
##   nova    the blast, to the spell's exact radius: a wave of cold air that
##           bends the world as it runs out; the ground freezing behind it in
##           plates of ice under feathers of rime (frost_ground.gdshader);
##           clusters of quartz-like crystals bursting up out of it as the
##           front passes, each crystal a beat after the one before, snow
##           powder and chips thrown up where each erupts; a second later
##           veins of light open in them and they shatter into fragments that
##           tumble and skid, with a puff of powder; freezing fog rolling out
##           over the ground, frost glitter settling.
##
## The ice is ice_body.gdshader on faceted crystals built here (seeded, so
## every run builds the same pieces): it refracts the world behind it, its
## cut edges are lines of light, powder lies on its upper faces. The fog and
## powder are frost_fog.gdshader (cloud, lit from above, soft against the
## ground), not a smoke picture. A frozen body's crystals and the shards it
## bursts into when it thaws are the same (`crystal_ring`, `shatter`, used by
## StatusFX). Counts follow the effect quality. Presentation only.

const ICE_SHADER := preload("res://assets/shaders/ice_body.gdshader")
const BURST_PROCESS := preload("res://assets/shaders/ice_burst_particles.gdshader")
const SHARD_PROCESS := preload("res://assets/shaders/ice_shard_particles.gdshader")
const GROUND_SHADER := preload("res://assets/shaders/frost_ground.gdshader")
const FOG_SHADER := preload("res://assets/shaders/frost_fog.gdshader")
const SHOCK_SHADER := preload("res://assets/shaders/frost_shock.gdshader")
const NOISE := "res://assets/vfx/tex/noise_erosion_512.png"
## The ground's ice plates, a tileable cell pattern (frost_ground.gdshader).
const CELLS_TEX := "res://assets/vfx/tex/ice_cells_512.png"
const GLOW_TEX := "res://assets/vfx/tex/soft_glow_512.png"
const STAR_TEX := "res://assets/vfx/tex/star_flare_256.png"
const THAW_SOUND := "spell_frost_grip_end"
## The blast's rime runs out to the radius in this long (frost_ground's
## `spread`); the clusters burst up as it passes.
const SPREAD := 0.3
## Clusters stand this long after they erupt, then crack and shatter.
const STAND := 1.15
## How long a blast's parts live (the rime lingers and melts).
const NOVA_LIFE := 3.2
## Clusters and what each throws, by effect quality: chips and powder puffs
## per cluster as it erupts, fragments and puffs as it shatters.
const NOVA_COUNTS := {
	"low": {"clusters": 7, "chips": 3, "powder": 1, "fragments": 9, "sparks": 3, "puffs": 1, "mist": 4, "glitter": 8},
	"medium": {"clusters": 9, "chips": 4, "powder": 2, "fragments": 11, "sparks": 6, "puffs": 2, "mist": 8, "glitter": 16},
	"high": {"clusters": 12, "chips": 5, "powder": 3, "fragments": 13, "sparks": 8, "puffs": 2, "mist": 10, "glitter": 24},
}
const COLD := Color(0.8, 0.92, 1.0)
const CLUSTER_VARIANTS := 3

## Meshes and materials, built once per process.
static var _kept: Dictionary = {}

var part := "nova"
var quality := "low"
var direction := Vector3.FORWARD
var radius := 7.0
var floor_y := SpellEffect.NO_FLOOR
var floor_normal := Vector3.UP
## Finds the ground under a point (CombatView.floor_at), or null.
var floor_probe: Callable

var _age := 0.0
var _retired := false
var _crystal: MeshInstance3D = null
var _glow: MeshInstance3D = null
var _orbiters: Array = []
var _clusters: Array = []
var _ground: MeshInstance3D = null
var _shock: MeshInstance3D = null
var _bursts: Array = []      # process materials driven by the blast's age
## The blast's heart on the ground.
var _centre := Vector3.ZERO
var _emitters: Array = []
var _spin := 0.0


## The part a `custom` layer names, built under `effect` (which carries the
## stage's position, aim, floor and quality).
static func make(effect: SpellEffect, layer: Dictionary) -> FrostFX:
	var fx := FrostFX.new()
	fx.name = "Frost_" + String(layer.get("fx", "nova"))
	fx.part = String(layer.get("fx", "nova"))
	fx.quality = effect.quality
	fx.direction = effect.direction
	fx.radius = effect.aoe_radius if effect.aoe_radius > 0.0 else float(layer.get("radius", 7.0))
	fx.floor_y = effect.floor_y
	fx.floor_normal = effect.floor_normal
	var world := effect.get_parent()
	if world != null and world.has_method("floor_at"):
		fx.floor_probe = Callable(world, "floor_at")
	effect.add_child(fx)
	fx.position = Vector3.ZERO
	match fx.part:
		"cast":
			fx._build_cast()
		"flight":
			fx._build_flight()
		_:
			fx._build_nova(effect.global_position)
	return fx


func _process(delta: float) -> void:
	_age += delta
	match part:
		"cast":
			_tick_cast()
		"flight":
			_tick_flight(delta)
		_:
			_tick_nova()


## The bolt ended (SpellEffect.retire_travel): its crystal is spent on the
## blast, its trail stops and what is in the air drifts on.
func retire() -> void:
	_retired = true
	for node: Node3D in [_crystal, _glow] + _orbiters:
		if is_instance_valid(node):
			node.visible = false
	for emitter: GPUParticles3D in _emitters:
		if is_instance_valid(emitter):
			emitter.emitting = false


# ------------------------------------------------------------------ cast

func _build_cast() -> void:
	_crystal = _ice_node(crystal_mesh(4211, 0.36, 0.07, 6, true), 1.4)
	_crystal.scale = Vector3.ONE * 0.01
	_orient(_crystal, direction, 0.0)
	_glow = _glow_node(0.55, Color(0.55, 0.85, 1.0, 0.0))
	# specks of frost drawn in from all round into the tip
	var motes := GPUParticles3D.new()
	motes.amount = 12 if quality == "low" else 20
	motes.lifetime = 0.3
	motes.one_shot = true
	motes.explosiveness = 0.55
	motes.local_coords = true
	motes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE_SURFACE
	process.emission_sphere_radius = 0.55
	process.radial_velocity_min = -2.3
	process.radial_velocity_max = -1.6
	process.gravity = Vector3.ZERO
	process.scale_min = 0.5
	process.scale_max = 1.2
	process.color = Color(0.78, 0.94, 1.0)
	process.color_ramp = _fade_in_out()
	motes.process_material = process
	motes.draw_pass_1 = _star_quad(0.09)
	add_child(motes)
	motes.emitting = true


func _tick_cast() -> void:
	if not is_instance_valid(_crystal):
		return
	# grows over a fifth of a second, overshooting, and is spent as the bolt
	# leaves the wand
	var grow := _ease_out_back(clampf(_age / 0.2, 0.0, 1.0))
	var spent := 1.0 - smoothstep(0.26, 0.36, _age)
	_crystal.scale = Vector3.ONE * maxf(0.01, grow * spent)
	_orient(_crystal, direction, _age * 6.0)
	_set_glow(_glow, clampf(grow, 0.0, 1.0) * spent * 0.75)


# ------------------------------------------------------------------ flight

func _build_flight() -> void:
	_crystal = _ice_node(crystal_mesh(7703, 0.86, 0.15, 6, true), 1.6)
	_glow = _glow_node(1.1, Color(0.5, 0.85, 1.0, 0.55))
	var chips := 2 if quality == "low" else 3
	for i in chips:
		var chip := _ice_node(crystal_mesh(9100 + i, 0.2, 0.045, 5, true), 1.2)
		chip.set_meta("phase", TAU * float(i) / float(chips))
		_orbiters.append(chip)
	# frost glinting in the air behind it
	var glints := GPUParticles3D.new()
	glints.name = "Glints"
	glints.amount = 16 if quality == "low" else 28
	glints.lifetime = 0.7
	glints.local_coords = false
	glints.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glints.visibility_aabb = AABB(Vector3(-20, -6, -20), Vector3(40, 12, 40))
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 0.18
	process.spread = 180.0
	process.initial_velocity_min = 0.1
	process.initial_velocity_max = 0.6
	process.gravity = Vector3(0.0, -0.7, 0.0)
	process.damping_min = 0.6
	process.damping_max = 1.2
	process.scale_min = 0.5
	process.scale_max = 1.2
	process.scale_curve = _grow_curve(1.0, 0.2)
	process.color = Color(0.85, 0.96, 1.0)
	process.color_ramp = _fade_in_out()
	glints.process_material = process
	glints.draw_pass_1 = _star_quad(0.09)
	add_child(glints)
	glints.emitting = true
	_emitters.append(glints)
	# cold vapour left hanging behind it
	var vapour := _fog_emitter(10 if quality == "low" else 16, 0.8, 0.75)
	var vp := vapour.process_material as ParticleProcessMaterial
	vp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	vp.emission_sphere_radius = 0.12
	vp.spread = 180.0
	vp.initial_velocity_min = 0.1
	vp.initial_velocity_max = 0.4
	vp.gravity = Vector3(0.0, -0.2, 0.0)
	vp.scale_curve = _grow_curve(0.45, 1.5)
	vp.color = Color(0.8, 0.9, 1.0, 0.55)
	vapour.emitting = true
	_emitters.append(vapour)


func _tick_flight(delta: float) -> void:
	if _retired:
		return
	var effect := get_parent() as SpellEffect
	if effect != null:
		direction = effect.direction
	_spin += delta * 11.0
	_orient(_crystal, direction, _spin)
	var basis := _aim_basis(direction)
	for chip: MeshInstance3D in _orbiters:
		var a := float(chip.get_meta("phase")) + _age * 9.0
		chip.position = basis * Vector3(cos(a) * 0.3, 0.0, sin(a) * 0.3) - direction * 0.14
		_orient(chip, direction, -_spin * 1.7 + a)
	# the heart's glow breathes
	_set_glow(_glow, 0.5 + 0.12 * sin(_age * 23.0))


# ------------------------------------------------------------------ nova

func _build_nova(at: Vector3) -> void:
	var counts: Dictionary = NOVA_COUNTS.get(quality, NOVA_COUNTS["low"])
	var ground := floor_y if floor_y > SpellEffect.NO_FLOOR else at.y
	var centre := Vector3(at.x, ground, at.z)
	_centre = centre
	var seed := randf() * 100.0
	_build_rime(centre, seed)
	_build_shock(centre, seed)
	var spots := _build_clusters(centre, int(counts["clusters"]))
	_build_eruptions(spots, ground, counts)
	_build_mist(centre, int(counts["mist"]))
	_build_glitter(centre, int(counts["glitter"]))


func _tick_nova() -> void:
	if is_instance_valid(_ground):
		_ground.set_instance_shader_parameter("age", _age)
	for cluster: MultiMeshInstance3D in _clusters:
		cluster.set_instance_shader_parameter("age", _age)
	for process: ShaderMaterial in _bursts:
		process.set_shader_parameter("age", _age)
	if is_instance_valid(_shock):
		# the cold wave runs out with the rime's front and is gone
		var k := clampf(_age / (SPREAD * 1.15), 0.0, 1.0)
		var r := maxf(0.2, radius * (1.0 - pow(1.0 - k, 3.0)))
		_shock.scale = Vector3(r, lerpf(0.6, 1.0, k), r)
		_shock.set_instance_shader_parameter("strength", (1.0 - k) * smoothstep(0.0, 0.04, _age))
		_shock.visible = k < 1.0


func _build_rime(centre: Vector3, seed: float) -> void:
	_ground = MeshInstance3D.new()
	_ground.name = "Rime"
	var box := BoxMesh.new()
	box.size = Vector3(radius * 2.0 + 3.0, 4.0, radius * 2.0 + 3.0)
	_ground.mesh = box
	_ground.material_override = _ground_material()
	_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ground.top_level = true
	add_child(_ground)
	_ground.global_position = centre
	_ground.set_instance_shader_parameter("reach", radius)
	_ground.set_instance_shader_parameter("seed", seed)
	_ground.set_instance_shader_parameter("plane", floor_normal)
	_ground.set_instance_shader_parameter("age", 0.0)


func _build_shock(centre: Vector3, seed: float) -> void:
	_shock = MeshInstance3D.new()
	_shock.name = "ColdWave"
	_shock.mesh = _shock_mesh()
	_shock.material_override = _shock_material()
	_shock.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shock.top_level = true
	add_child(_shock)
	_shock.global_position = centre + Vector3.UP * 0.05
	_shock.scale = Vector3(0.2, 0.6, 0.2)
	_shock.set_instance_shader_parameter("seed", seed)
	_shock.set_instance_shader_parameter("strength", 0.0)


## Clusters of crystals: a big one at the heart, the rest round the blast,
## each leaning out from the heart, bursting up as the rime's front reaches
## them and shattering STAND seconds later. Returns where each one stands,
## when it erupts and when it breaks: [Vector4(x, y, z, erupt), break, size].
func _build_clusters(centre: Vector3, clusters: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var spots: Array = []
	var placed: Array = []
	for v in CLUSTER_VARIANTS:
		placed.append([])
	for c in clusters:
		var spot := Vector2.ZERO
		if c > 0:
			var a := TAU * (float(c) + rng.randf_range(-0.3, 0.3)) / float(clusters - 1)
			spot = Vector2(cos(a), sin(a)) * radius * rng.randf_range(0.32, 0.8)
		var foot := centre + Vector3(spot.x, 0.0, spot.y)
		foot.y = _ground_at(foot, centre)
		var out := Vector3(spot.x, 0.0, spot.y).normalized() if spot.length() > 0.01 else Vector3.ZERO
		var near := 1.0 - spot.length() / radius
		# leaning out from the heart, a little at random
		var lean_dir := out + Vector3(rng.randf_range(-0.35, 0.35), 0.0, rng.randf_range(-0.35, 0.35))
		var lean := rng.randf_range(0.1, 0.35) if c > 0 else 0.0
		var tilt := Basis()
		if lean > 0.0 and lean_dir.length_squared() > 0.0001:
			tilt = Basis(Vector3.UP.cross(lean_dir.normalized()).normalized(), lean)
		var size := rng.randf_range(0.85, 1.15) * lerpf(0.8, 1.15, near)
		var basis := tilt * Basis(Vector3.UP, rng.randf_range(0.0, TAU)) * Basis().scaled(Vector3.ONE * size)
		var reach_k := 1.0 - pow(1.0 - clampf(spot.length() / radius, 0.0, 1.0), 1.0 / 3.0)
		var erupt := SPREAD * reach_k + rng.randf_range(0.0, 0.04)
		var breaks := erupt + STAND + rng.randf_range(0.0, 0.3)
		var variant := 0 if c == 0 else 1 + c % (CLUSTER_VARIANTS - 1)
		placed[variant].append([Transform3D(basis, foot - Vector3.UP * 0.04), Color(erupt, breaks, rng.randf(), 0.0)])
		spots.append([Vector4(foot.x, foot.y, foot.z, erupt), breaks, size])
	for v in CLUSTER_VARIANTS:
		var list: Array = placed[v]
		if list.is_empty():
			continue
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.use_custom_data = true
		multimesh.mesh = cluster_mesh(v)
		multimesh.instance_count = list.size()
		for i in list.size():
			multimesh.set_instance_transform(i, list[i][0])
			multimesh.set_instance_custom_data(i, list[i][1])
		var node := MultiMeshInstance3D.new()
		node.name = "Crystals_%d" % v
		node.multimesh = multimesh
		node.material_override = _ice_material(2)
		# no shadows: 40 crystals in the sun's cascades cost a 25 ms frame on
		# the iGPU at high (measured 2026-12-03); the rime reads as their shade
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.top_level = true
		add_child(node)
		node.global_transform = Transform3D.IDENTITY
		node.set_instance_shader_parameter("age", 0.0)
		_clusters.append(node)
	return spots


## What the clusters throw: chips and powder as each erupts, fragments and a
## puff as each shatters, all from one emitter per kind (ice_burst_particles:
## every particle waits at its cluster for that cluster's moment).
func _build_eruptions(spots: Array, ground: float, counts: Dictionary) -> void:
	var erupt := PackedVector4Array()
	var shatter := PackedVector4Array()
	for s: Array in spots:
		var at: Vector4 = s[0]
		erupt.append(at)
		shatter.append(Vector4(at.x, at.y + 0.45 * float(s[2]), at.z, float(s[1])))
	var n := spots.size()
	# chips of ice thrown up as a cluster bursts out of the ground
	_burst(erupt, ground, n * int(counts["chips"]), false, {
		"speed_min": 3.0, "speed_max": 7.0, "spread_deg": 40.0, "size_min": 0.04, "size_max": 0.1,
		"life_min": 0.5, "life_max": 0.9, "spot_radius": 0.3, "spot_height": 0.1})
	# snow powder bursting up round its foot
	_burst(erupt, ground, n * int(counts["powder"]), true, {
		"speed_min": 0.8, "speed_max": 2.4, "spread_deg": 75.0, "size_min": 0.7, "size_max": 1.2,
		"life_min": 0.6, "life_max": 1.0, "gravity": 0.6, "drag": 2.5, "grow": 2.0,
		"spot_radius": 0.35, "spot_height": 0.15})
	# fragments flung out as it shatters
	_burst(shatter, ground, n * int(counts["fragments"]), false, {
		"speed_min": 3.0, "speed_max": 8.0, "spread_deg": 85.0, "size_min": 0.1, "size_max": 0.28,
		"life_min": 0.9, "life_max": 1.5, "spot_radius": 0.35, "spot_height": 1.0, "spin_max": 18.0})
	# the light it gathered bursting out of it as glints
	_burst(shatter, ground, n * int(counts["sparks"]), false, {
		"speed_min": 2.0, "speed_max": 5.5, "spread_deg": 90.0, "size_min": 0.07, "size_max": 0.13,
		"life_min": 0.25, "life_max": 0.45, "gravity": 2.0, "drag": 3.0, "spot_radius": 0.3, "spot_height": 1.0,
		"spin_max": 0.0}, _star_quad(1.0))
	# and a puff of powder where it stood
	_burst(shatter, ground, n * int(counts["puffs"]), true, {
		"speed_min": 0.3, "speed_max": 1.2, "spread_deg": 80.0, "size_min": 0.9, "size_max": 1.5,
		"life_min": 0.8, "life_max": 1.2, "gravity": 0.3, "drag": 2.0, "grow": 1.7,
		"spot_radius": 0.3, "spot_height": 0.6})


func _burst(spots: PackedVector4Array, ground: float, amount: int, powder: bool, params: Dictionary,
		draw: Mesh = null) -> void:
	if amount <= 0 or spots.is_empty():
		return
	var emitter := GPUParticles3D.new()
	emitter.name = "Powder" if powder else "Chips"
	emitter.amount = amount
	emitter.lifetime = NOVA_LIFE
	emitter.one_shot = true
	emitter.explosiveness = 1.0
	emitter.local_coords = false
	emitter.fixed_fps = 0
	emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	emitter.visibility_aabb = AABB(Vector3(-radius - 6.0, -6.0, -radius - 6.0), Vector3(radius * 2.0 + 12.0, 16.0, radius * 2.0 + 12.0))
	var process := ShaderMaterial.new()
	process.shader = BURST_PROCESS
	var padded := spots.duplicate()
	while padded.size() < 16:
		padded.append(Vector4(0, 0, 0, 1.0e6))
	process.set_shader_parameter("spots", padded)
	process.set_shader_parameter("spot_count", spots.size())
	process.set_shader_parameter("floor_y", ground)
	process.set_shader_parameter("upright", powder)
	for key: String in params:
		process.set_shader_parameter(key, params[key])
	emitter.process_material = process
	emitter.draw_pass_1 = draw if draw != null else (_fog_quad(1.0) if powder else _fragment_draw())
	add_child(emitter)
	# the particles live in world space; the node stands at the blast so its
	# visibility box (and so its drawing and processing) is there
	emitter.top_level = true
	emitter.global_transform = Transform3D(Basis(), _centre)
	emitter.emitting = true
	_bursts.append(process)


## Freezing fog rolling out over the ground from the heart.
func _build_mist(centre: Vector3, amount: int) -> void:
	var mist := _fog_emitter(amount, 2.0, radius * 0.42)
	mist.name = "Mist"
	mist.one_shot = true
	mist.explosiveness = 0.85
	mist.visibility_aabb = AABB(Vector3(-radius - 4.0, -2.0, -radius - 4.0), Vector3(radius * 2.0 + 8.0, 6.0, radius * 2.0 + 8.0))
	var process := mist.process_material as ParticleProcessMaterial
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	process.emission_ring_axis = Vector3.UP
	process.emission_ring_radius = radius * 0.35
	process.emission_ring_inner_radius = 0.0
	process.emission_ring_height = 0.2
	process.direction = Vector3.UP
	process.spread = 0.0
	process.radial_velocity_min = radius * 0.45
	process.radial_velocity_max = radius * 0.75
	process.damping_min = radius * 0.3
	process.damping_max = radius * 0.45
	process.gravity = Vector3.ZERO
	process.scale_curve = _grow_curve(0.5, 1.4)
	process.color = Color(0.82, 0.9, 1.0, 0.7)
	mist.top_level = true
	mist.global_position = centre + Vector3.UP * 0.45
	mist.emitting = true


## Frost glitter drifting down over the blast.
func _build_glitter(centre: Vector3, amount: int) -> void:
	if amount <= 0:
		return
	var glitter := GPUParticles3D.new()
	glitter.name = "Glitter"
	glitter.amount = amount
	glitter.lifetime = 2.0
	glitter.one_shot = true
	glitter.explosiveness = 0.5
	glitter.local_coords = false
	glitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(radius * 0.7, 0.8, radius * 0.7)
	process.direction = Vector3.UP
	process.spread = 60.0
	process.initial_velocity_min = 0.3
	process.initial_velocity_max = 1.4
	process.gravity = Vector3(0.0, -0.8, 0.0)
	process.damping_min = 0.4
	process.damping_max = 0.8
	process.scale_min = 0.5
	process.scale_max = 1.3
	process.color = Color(0.88, 0.97, 1.0)
	process.color_ramp = _fade_in_out()
	glitter.process_material = process
	glitter.draw_pass_1 = _star_quad(0.12)
	add_child(glitter)
	glitter.top_level = true
	glitter.global_position = centre + Vector3.UP * 1.5
	glitter.emitting = true


## The ground under a point near the blast: the world's (CombatView), else
## the blast's own plane.
func _ground_at(p: Vector3, centre: Vector3) -> float:
	if floor_probe.is_valid():
		var y := float(floor_probe.call(p))
		if y > SpellEffect.NO_FLOOR and absf(y - centre.y) < 3.0:
			return y
	var n := floor_normal if floor_normal.y > 0.2 else Vector3.UP
	var d := p - centre
	return centre.y - (n.x * d.x + n.z * d.z) / n.y


# ------------------------------------------------------------------ freeze / thaw

## Crystals grown round a frozen body's feet (StatusFX): small clusters of
## the blast's crystals, growing in one after another.
static func crystal_ring(holder: Node3D, body_radius: float, head: float) -> void:
	var grow := clampf(head / 1.9, 0.8, 2.0)
	var count := 5
	for i in count:
		var node := MeshInstance3D.new()
		node.mesh = cluster_mesh(1 + i % (CLUSTER_VARIANTS - 1))
		node.material_override = _ice_material(0)
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.set_instance_shader_parameter("glow", 0.9)
		var a := TAU * float(i) / float(count) + randf_range(-0.3, 0.3)
		var r := body_radius * randf_range(0.7, 1.05)
		node.position = Vector3(cos(a) * r, -0.04, sin(a) * r)
		var out := Vector3(cos(a), 0.0, sin(a))
		node.basis = Basis(Vector3.UP.cross(out).normalized(), randf_range(0.2, 0.5)) * Basis(Vector3.UP, randf_range(0.0, TAU))
		var size := randf_range(0.3, 0.45) * grow
		node.scale = Vector3.ONE * 0.01
		holder.add_child(node)
		var tween := node.create_tween()
		tween.tween_interval(float(i) * 0.03)
		tween.tween_property(node, "scale", Vector3.ONE * size, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## A frozen body thaws: its ice bursts into fragments that tumble to the
## ground, a puff of powder, the cracking sound.
static func shatter(world: Node, feet: Vector3, body_radius: float, head: float) -> void:
	if world == null or not is_instance_valid(world):
		return
	var shards := GPUParticles3D.new()
	shards.name = "ThawShards"
	shards.amount = 22
	shards.lifetime = 1.3
	shards.one_shot = true
	shards.explosiveness = 0.95
	shards.local_coords = false
	shards.fixed_fps = 0
	shards.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shards.visibility_aabb = AABB(Vector3(-8, -4, -8), Vector3(16, 10, 16))
	var process := ShaderMaterial.new()
	process.shader = SHARD_PROCESS
	process.set_shader_parameter("dir", Vector3.UP)
	process.set_shader_parameter("spread_deg", 80.0)
	process.set_shader_parameter("speed_min", 1.8)
	process.set_shader_parameter("speed_max", 5.0)
	process.set_shader_parameter("emit_radius", body_radius * 0.8)
	process.set_shader_parameter("floor_y", feet.y)
	process.set_shader_parameter("size_min", 0.06)
	process.set_shader_parameter("size_max", 0.17 * clampf(head / 1.9, 0.8, 1.6))
	shards.process_material = process
	shards.draw_pass_1 = _fragment_draw()
	world.add_child(shards)
	shards.global_position = feet + Vector3.UP * head * 0.45
	shards.emitting = true
	shards.finished.connect(shards.queue_free)
	# a puff of powder off the body
	var puff := GPUParticles3D.new()
	puff.name = "ThawPowder"
	puff.amount = 4
	puff.lifetime = 1.1
	puff.one_shot = true
	puff.explosiveness = 0.9
	puff.local_coords = false
	puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pp := ParticleProcessMaterial.new()
	pp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pp.emission_sphere_radius = body_radius * 0.6
	pp.direction = Vector3.UP
	pp.spread = 70.0
	pp.initial_velocity_min = 0.3
	pp.initial_velocity_max = 1.0
	pp.gravity = Vector3(0.0, -0.3, 0.0)
	pp.damping_min = 1.0
	pp.damping_max = 1.5
	pp.angle_min = -180.0
	pp.angle_max = 180.0
	pp.scale_curve = _grow_curve(0.6, 1.4)
	pp.color = Color(0.85, 0.92, 1.0, 0.65)
	pp.color_ramp = _fade_in_out()
	puff.process_material = pp
	puff.draw_pass_1 = _fog_quad(clampf(body_radius * 1.8, 0.9, 2.6))
	world.add_child(puff)
	puff.global_position = feet + Vector3.UP * head * 0.45
	puff.emitting = true
	puff.finished.connect(puff.queue_free)
	var audio := world.get_node_or_null("/root/AudioManager")
	if audio != null:
		audio.call("play_sound_at", THAW_SOUND, feet + Vector3.UP * head * 0.5)


# ------------------------------------------------------------------ meshes

## One crystal along +Y (centred on the origin when pointed at both ends,
## else standing on it, its foot a little below), `length` long and `width`
## across: a ring of `sides` faces, a pointed cap (and a second one under it
## when `both`).
static func crystal_mesh(seed: int, length: float, width: float, sides: int, both: bool) -> ArrayMesh:
	var key := "crystal|%d|%.3f|%.3f|%d|%s" % [seed, length, width, sides, both]
	if _kept.has(key):
		return _kept[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var b := _Crystals.new()
	var foot := Vector3(0.0, -length * 0.5, 0.0) if both else Vector3(0.0, -0.06, 0.0)
	b.crystal(foot, Vector3.UP, length if both else length + 0.06, width, sides, rng, 0.0, both)
	var mesh := b.commit()
	_kept[key] = mesh
	return mesh


## A cluster of crystals (variant 0: the big one at a blast's heart): one tall
## crystal and several smaller ones round its foot leaning out, each with its
## own delay (the shader bursts them up one after another). About 1.4 m high
## (2 m for the heart's), standing on the origin.
static func cluster_mesh(variant: int) -> ArrayMesh:
	var key := "cluster|%d" % variant
	if _kept.has(key):
		return _kept[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = 6100 + variant * 131
	var b := _Crystals.new()
	var big := variant == 0
	var main_len := rng.randf_range(1.75, 2.1) if big else rng.randf_range(1.15, 1.45)
	var main_axis := Vector3(rng.randf_range(-0.12, 0.12), 1.0, rng.randf_range(-0.12, 0.12)).normalized()
	b.crystal(Vector3(0.0, -0.1, 0.0), main_axis, main_len, rng.randf_range(0.16, 0.2) * (1.25 if big else 1.0), 6, rng, 0.0, false)
	var others := rng.randi_range(6, 8) if big else rng.randi_range(4, 6)
	for i in others:
		var a := TAU * (float(i) + rng.randf_range(-0.3, 0.3)) / float(others)
		var out := Vector3(cos(a), 0.0, sin(a))
		var foot := out * rng.randf_range(0.08, 0.3) * (1.3 if big else 1.0) + Vector3(0.0, -0.1, 0.0)
		var lean := rng.randf_range(0.35, 0.95)
		var axis := (Vector3.UP * cos(lean) + out * sin(lean)).normalized()
		var len := rng.randf_range(0.3, 0.85) * (1.3 if big else 1.0)
		var width := len * rng.randf_range(0.11, 0.17)
		b.crystal(foot, axis, len, width, 5 + rng.randi() % 2, rng, 0.03 + float(i) * rng.randf_range(0.012, 0.028), false)
	var mesh := b.commit()
	_kept[key] = mesh
	return mesh


## A fragment of ice: a short, broken double-pointed crystal.
static func fragment_mesh() -> ArrayMesh:
	if _kept.has("fragment"):
		return _kept["fragment"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 8821
	var b := _Crystals.new()
	b.crystal(Vector3(0.0, -0.5, 0.0), Vector3(0.12, 1.0, -0.08).normalized(), 1.0, 0.26, 5, rng, 0.0, true)
	var mesh := b.commit()
	_kept["fragment"] = mesh
	return mesh


## Faceted crystals: every triangle its own three vertices (flat normals),
## wound to face out from its crystal's axis (Godot's front faces wind
## clockwise seen from outside), its barycentric corner in COLOR (the
## diagonal of a quad lifted out, so only the cut edges show as lines) and
## its crystal's foot + delay (CUSTOM0) and axis + length (CUSTOM1).
class _Crystals:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var custom0 := PackedFloat32Array()
	var custom1 := PackedFloat32Array()
	var _foot := Vector3.ZERO
	var _axis := Vector3.UP
	var _len := 1.0
	var _delay := 0.0

	func crystal(foot: Vector3, axis: Vector3, length: float, width: float, sides: int,
			rng: RandomNumberGenerator, delay: float, both: bool) -> void:
		_foot = foot
		_axis = axis.normalized()
		_len = length
		_delay = delay
		var side := _axis.cross(Vector3.FORWARD if absf(_axis.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
		var other := _axis.cross(side)
		var cap := length * rng.randf_range(0.2, 0.3)
		var base_cap := length * rng.randf_range(0.14, 0.22) if both else 0.0
		var lo: Array = []
		var hi: Array = []
		for i in sides:
			var a := TAU * (float(i) + rng.randf_range(-0.15, 0.15)) / float(sides)
			var dir := side * cos(a) + other * sin(a)
			var r0 := width * rng.randf_range(0.82, 1.0)
			var r1 := width * rng.randf_range(0.86, 1.05)
			lo.append(foot + _axis * (base_cap + rng.randf_range(-0.03, 0.03) * length) + dir * r0)
			hi.append(foot + _axis * (length - cap + rng.randf_range(-0.04, 0.04) * length) + dir * r1)
		var tip := foot + _axis * length + (side * rng.randf_range(-0.12, 0.12) + other * rng.randf_range(-0.12, 0.12)) * width
		var bottom := foot + (side * rng.randf_range(-0.1, 0.1) + other * rng.randf_range(-0.1, 0.1)) * width
		for i in sides:
			var j := (i + 1) % sides
			_quad(lo[i], lo[j], hi[j], hi[i])
			_tri(hi[i], hi[j], tip, -1)
			if both:
				_tri(lo[j], lo[i], bottom, -1)

	func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
		# the diagonal a-c lies inside the face: lifted out of both halves
		_tri(a, b, c, 1)
		_tri(a, c, d, 2)

	func _tri(a: Vector3, b: Vector3, c: Vector3, hide: int) -> void:
		var cols := [Color(1, 0, 0), Color(0, 1, 0), Color(0, 0, 1)]
		if hide >= 0:
			for k in 3:
				var col: Color = cols[k]
				col[hide] += 1.0
				cols[k] = col
		var n := (b - a).cross(c - a)
		var mid := (a + b + c) / 3.0
		var along := (mid - _foot).dot(_axis)
		var out := mid - (_foot + _axis * along)
		if out.length_squared() < 0.000001:
			out = _axis * signf(along - _len * 0.5)
		if n.dot(out) > 0.0:
			var t := b
			b = c
			c = t
			var tc: Color = cols[1]
			cols[1] = cols[2]
			cols[2] = tc
			n = -n
		var face := -n.normalized()
		var p := [a, b, c]
		for k in 3:
			verts.append(p[k])
			normals.append(face)
			colors.append(cols[k])
			custom0.append_array([_foot.x, _foot.y, _foot.z, _delay])
			custom1.append_array([_axis.x, _axis.y, _axis.z, _len])

	func commit() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_CUSTOM0] = custom0
		arrays[Mesh.ARRAY_CUSTOM1] = custom1
		var flags := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
			| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		return mesh


## The cold wave's wall: an open cylinder of radius 1 standing on the ground.
static func _shock_mesh() -> Mesh:
	if _kept.has("shock_mesh"):
		return _kept["shock_mesh"]
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 1.0
	cylinder.bottom_radius = 1.0
	cylinder.height = 1.8
	cylinder.radial_segments = 48
	cylinder.rings = 1
	cylinder.cap_top = false
	cylinder.cap_bottom = false
	var arrays := cylinder.get_mesh_arrays()
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in points.size():
		points[i].y += 0.9
	arrays[Mesh.ARRAY_VERTEX] = points
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_kept["shock_mesh"] = mesh
	return mesh


# ------------------------------------------------------------------ pieces

func _ice_node(mesh: Mesh, glow: float) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _ice_material(0)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.set_instance_shader_parameter("glow", glow)
	return node


## A soft cold glow (the heart of a crystal: with no bloom at low, the light
## has to be drawn).
func _glow_node(size: float, colour: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.albedo_texture = SpellEffect.asset(GLOW_TEX)
	material.albedo_color = colour
	material.render_priority = 1
	quad.material = material
	node.mesh = quad
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node


static func _set_glow(node: MeshInstance3D, alpha: float) -> void:
	if node == null or not is_instance_valid(node):
		return
	var material := (node.mesh as QuadMesh).material as StandardMaterial3D
	material.albedo_color.a = alpha


## The ice material of a mode (ice_body.gdshader), one per process.
static func _ice_material(mode: int) -> ShaderMaterial:
	var key := "ice|%d" % mode
	if _kept.has(key):
		return _kept[key]
	var material := ShaderMaterial.new()
	material.shader = ICE_SHADER
	material.set_shader_parameter("mode", mode)
	material.set_shader_parameter("noise", SpellEffect.asset(NOISE))
	_kept[key] = material
	return material


## The fragment mesh drawn by particles (ice_body mode 1).
static func _fragment_draw() -> Mesh:
	if _kept.has("fragment_draw"):
		return _kept["fragment_draw"]
	var draw := fragment_mesh().duplicate() as Mesh
	draw.surface_set_material(0, _ice_material(1))
	_kept["fragment_draw"] = draw
	return draw


static func _ground_material() -> ShaderMaterial:
	if _kept.has("ground"):
		return _kept["ground"]
	var material := ShaderMaterial.new()
	material.shader = GROUND_SHADER
	material.set_shader_parameter("noise", SpellEffect.asset(NOISE))
	material.set_shader_parameter("cells_tex", SpellEffect.asset(CELLS_TEX))
	material.set_shader_parameter("spread", SPREAD)
	_kept["ground"] = material
	return material


static func _shock_material() -> ShaderMaterial:
	if _kept.has("shock"):
		return _kept["shock"]
	var material := ShaderMaterial.new()
	material.shader = SHOCK_SHADER
	material.set_shader_parameter("noise", SpellEffect.asset(NOISE))
	_kept["shock"] = material
	return material


## A quad of freezing fog (frost_fog.gdshader), `size` metres.
static func _fog_quad(size: float) -> QuadMesh:
	var key := "fog|%.2f" % size
	if _kept.has(key):
		return _kept[key]
	var material: ShaderMaterial = _kept.get("fog_material")
	if material == null:
		material = ShaderMaterial.new()
		material.shader = FOG_SHADER
		material.set_shader_parameter("noise", SpellEffect.asset(NOISE))
		_kept["fog_material"] = material
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.material = material
	_kept[key] = quad
	return quad


## Fog puffs from a ParticleProcessMaterial, fading in and out.
func _fog_emitter(amount: int, life: float, size: float) -> GPUParticles3D:
	var fog := GPUParticles3D.new()
	fog.amount = amount
	fog.lifetime = life
	fog.local_coords = false
	fog.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fog.visibility_aabb = AABB(Vector3(-20, -6, -20), Vector3(40, 12, 40))
	var process := ParticleProcessMaterial.new()
	process.scale_min = 0.8
	process.scale_max = 1.25
	process.angle_min = -180.0
	process.angle_max = 180.0
	process.color_ramp = _fade_in_out()
	fog.process_material = process
	fog.draw_pass_1 = _fog_quad(size)
	add_child(fog)
	return fog


static func _star_quad(size: float) -> QuadMesh:
	var key := "star|%.3f" % size
	if _kept.has(key):
		return _kept[key]
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	# without it a particle billboard drops the particle's own scale: every
	# glint drew at the quad's full size
	material.billboard_keep_scale = true
	material.albedo_texture = SpellEffect.asset(STAR_TEX)
	material.vertex_color_use_as_albedo = true
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	# a glint drifting past the lens would fill the screen (the camera is
	# often inside the blast): gone within a metre, whole from 2.5 m
	material.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	material.distance_fade_min_distance = 1.0
	material.distance_fade_max_distance = 2.5
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.material = material
	_kept[key] = quad
	return quad


static func _fade_in_out() -> GradientTexture1D:
	if _kept.has("fade_in_out"):
		return _kept["fade_in_out"]
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.15, 0.6, 1.0])
	gradient.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0.7), Color(1, 1, 1, 0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = gradient
	_kept["fade_in_out"] = ramp
	return ramp


static func _grow_curve(from: float, to: float) -> CurveTexture:
	var key := "grow|%.2f|%.2f" % [from, to]
	if _kept.has(key):
		return _kept[key]
	var curve := Curve.new()
	curve.max_value = maxf(from, to)
	curve.add_point(Vector2(0.0, from), 0.0, (to - from) * 2.0)
	curve.add_point(Vector2(1.0, to))
	var texture := CurveTexture.new()
	texture.curve = curve
	_kept[key] = texture
	return texture


## The basis that turns +Y down `dir` (the crystals are built along +Y).
static func _aim_basis(dir: Vector3) -> Basis:
	var d := dir.normalized() if dir.length_squared() > 0.0001 else Vector3.FORWARD
	var up := Vector3.UP if absf(d.y) < 0.98 else Vector3.RIGHT
	return Basis.looking_at(d, up) * Basis(Vector3.RIGHT, -PI * 0.5)


static func _orient(node: Node3D, dir: Vector3, spin: float) -> void:
	if not is_instance_valid(node):
		return
	var s := node.scale
	node.basis = _aim_basis(dir) * Basis(Vector3.UP, spin)
	node.scale = s


static func _ease_out_back(x: float) -> float:
	var c1 := 1.9
	var c3 := c1 + 1.0
	return 1.0 + c3 * pow(x - 1.0, 3.0) + c1 * pow(x - 1.0, 2.0)
