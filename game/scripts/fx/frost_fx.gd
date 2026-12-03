extends Node3D
class_name FrostFX

## Frost Grip's ice, built as solids and not as glowing cards (the cards it
## replaced read as a blue glow with nothing cold in it). A SpellEffect stage
## builds one through a `custom` layer ({"kind": "custom", "fx": part}):
##
##   cast    a small crystal grows on the wand tip as cold motes are drawn
##           into it, and is spent as the bolt leaves;
##   flight  the bolt: a long faceted crystal spinning about its length down
##           the aim, two or three chips of ice wheeling round it, cold
##           vapour left hanging behind (the stage's own trail and light ride
##           with it);
##   nova    the blast, to the spell's exact radius: rime racing out over the
##           ground (frost_ground.gdshader, projected on whatever ground is
##           there), clusters of ice spikes bursting up out of it as the
##           front passes and cracking away a second later, shards of ice
##           flung out to skid and bounce, a ring of freezing mist rolling
##           out over the ground and frost glitter settling.
##
## The ice is ice_body.gdshader on faceted meshes built here (seeded, so every
## run builds the same pieces); a frozen body's crystals and the shards it
## bursts into when it thaws are the same (`crystal_ring`, `shatter`, used by
## StatusFX). Counts follow the effect quality. Presentation only.

const ICE_SHADER := preload("res://assets/shaders/ice_body.gdshader")
const SHARD_PROCESS := preload("res://assets/shaders/ice_shard_particles.gdshader")
const GROUND_SHADER := preload("res://assets/shaders/frost_ground.gdshader")
const NOISE := "res://assets/vfx/tex/noise_erosion_512.png"
const SMOKE_ATLAS := "res://assets/vfx/atlases/smoke_puff_8x8_1k.png"
const GLOW_TEX := "res://assets/vfx/tex/soft_glow_512.png"
const STAR_TEX := "res://assets/vfx/tex/star_flare_256.png"
const THAW_SOUND := "spell_frost_grip_end"
## The blast's rime runs out to the radius in this long (frost_ground's
## `spread`); spikes burst up as it passes.
const SPREAD := 0.3
## How long a blast's parts live (the rime lingers and melts).
const NOVA_LIFE := 2.8
## Spikes, shards, mist puffs and glitter of one blast, by effect quality.
const NOVA_COUNTS := {
	"low": {"clusters": 6, "shards": 16, "mist": 5, "glitter": 0},
	"medium": {"clusters": 9, "shards": 26, "mist": 8, "glitter": 14},
	"high": {"clusters": 12, "shards": 36, "mist": 10, "glitter": 22},
}
const COLD := Color(0.8, 0.92, 1.0)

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
var _orbiters: Array = []
var _spikes: Array = []
var _ground: MeshInstance3D = null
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
## blast, its vapour stops and what is in the air drifts on.
func retire() -> void:
	_retired = true
	for node: Node3D in [_crystal] + _orbiters:
		if is_instance_valid(node):
			node.visible = false
	for emitter: GPUParticles3D in _emitters:
		if is_instance_valid(emitter):
			emitter.emitting = false


# ------------------------------------------------------------------ cast

func _build_cast() -> void:
	_crystal = _ice_node(crystal_mesh(4211, 6, 0.34, 0.075), 1.6)
	_crystal.scale = Vector3.ONE * 0.01
	_orient(_crystal, direction, 0.0)
	# cold drawn in from all round into the tip
	var motes := GPUParticles3D.new()
	motes.amount = 10 if quality == "low" else 18
	motes.lifetime = 0.32
	motes.one_shot = true
	motes.explosiveness = 0.5
	motes.local_coords = true
	motes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE_SURFACE
	process.emission_sphere_radius = 0.55
	process.radial_velocity_min = -2.2
	process.radial_velocity_max = -1.5
	process.gravity = Vector3.ZERO
	process.scale_min = 0.6
	process.scale_max = 1.2
	process.color = Color(0.75, 0.93, 1.0)
	process.color_ramp = _fade_in_out()
	motes.process_material = process
	motes.draw_pass_1 = _glow_quad(0.06)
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


# ------------------------------------------------------------------ flight

func _build_flight() -> void:
	_crystal = _ice_node(crystal_mesh(7703, 6, 0.62, 0.12), 1.4)
	var chips := 2 if quality == "low" else 3
	for i in chips:
		var chip := _ice_node(crystal_mesh(9100 + i, 5, 0.15, 0.035), 1.2)
		chip.set_meta("phase", TAU * float(i) / float(chips))
		_orbiters.append(chip)
	# cold vapour left hanging in the air behind the bolt
	var vapour := GPUParticles3D.new()
	vapour.amount = 10 if quality == "low" else 18
	vapour.lifetime = 0.75
	vapour.local_coords = false
	vapour.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	vapour.visibility_aabb = AABB(Vector3(-20, -6, -20), Vector3(40, 12, 40))
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 0.12
	process.spread = 180.0
	process.initial_velocity_min = 0.1
	process.initial_velocity_max = 0.4
	process.gravity = Vector3(0.0, -0.25, 0.0)
	process.damping_min = 0.5
	process.damping_max = 1.0
	process.scale_min = 0.7
	process.scale_max = 1.2
	process.scale_curve = _grow_curve(0.5, 1.6)
	process.color = Color(COLD.r, COLD.g, COLD.b, 0.38)
	process.color_ramp = _fade_in_out()
	process.anim_speed_min = 1.0
	process.anim_speed_max = 1.0
	vapour.process_material = process
	vapour.draw_pass_1 = _smoke_quad(0.6)
	add_child(vapour)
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
		var round_axis := basis * Vector3(cos(a) * 0.26, 0.0, sin(a) * 0.26)
		chip.position = round_axis - direction * 0.12
		_orient(chip, direction, -_spin * 1.7 + a)


# ------------------------------------------------------------------ nova

func _build_nova(at: Vector3) -> void:
	var counts: Dictionary = NOVA_COUNTS.get(quality, NOVA_COUNTS["low"])
	var ground := floor_y if floor_y > SpellEffect.NO_FLOOR else at.y
	var centre := Vector3(at.x, ground, at.z)
	var seed := randf() * 100.0
	# the rime on the ground
	_ground = MeshInstance3D.new()
	_ground.name = "Rime"
	var box := BoxMesh.new()
	box.size = Vector3(radius * 2.0 + 2.0, 4.0, radius * 2.0 + 2.0)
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
	_build_spikes(centre, int(counts["clusters"]))
	_build_shards(centre, ground, int(counts["shards"]))
	_build_mist(centre, int(counts["mist"]))
	if int(counts["glitter"]) > 0:
		_build_glitter(centre, int(counts["glitter"]))


func _tick_nova() -> void:
	if is_instance_valid(_ground):
		_ground.set_instance_shader_parameter("age", _age)
	for spikes: MultiMeshInstance3D in _spikes:
		spikes.set_instance_shader_parameter("age", _age)


## Clusters of spikes: one at the heart, the rest round the blast, each of a
## few spikes leaning out from the heart; taller near the heart, bursting up
## as the rime's front reaches them.
func _build_spikes(centre: Vector3, clusters: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var placed: Array = [[], []]   # per mesh variant: [transform, custom]
	for c in clusters:
		var spot := Vector2.ZERO
		if c > 0:
			var a := TAU * (float(c) + rng.randf_range(-0.35, 0.35)) / float(clusters - 1)
			spot = Vector2(cos(a), sin(a)) * radius * rng.randf_range(0.3, 0.82)
		var base := centre + Vector3(spot.x, 0.0, spot.y)
		base.y = _ground_at(base, centre)
		var out := Vector3(spot.x, 0.0, spot.y).normalized() if spot.length() > 0.01 else Vector3.ZERO
		var near := 1.0 - spot.length() / radius
		var count := rng.randi_range(4, 6) if c == 0 else rng.randi_range(3, 5)
		for s in count:
			var off := Vector3(rng.randf_range(-0.38, 0.38), 0.0, rng.randf_range(-0.38, 0.38))
			var foot := base + off
			var lean_dir := (out + off * 1.6 + Vector3(rng.randf_range(-0.3, 0.3), 0.0, rng.randf_range(-0.3, 0.3)))
			lean_dir.y = 0.0
			lean_dir = lean_dir.normalized() if lean_dir.length_squared() > 0.0001 else Vector3.RIGHT
			var lean := rng.randf_range(0.15, 0.6) if c > 0 else rng.randf_range(0.05, 0.45)
			var tilt := Basis(lean_dir.cross(Vector3.UP).normalized() * -1.0, lean) if lean > 0.0 else Basis()
			var basis := tilt * Basis(Vector3.UP, rng.randf_range(0.0, TAU))
			var height := rng.randf_range(0.7, 1.5) * lerpf(0.75, 1.35, near) * (1.25 if s == 0 else 1.0)
			var reach_k := 1.0 - pow(1.0 - clampf(spot.length() / radius, 0.0, 1.0), 1.0 / 3.0)
			var delay := SPREAD * reach_k + rng.randf_range(0.0, 0.05) + float(s) * 0.012
			var xform := Transform3D(basis, foot - Vector3.UP * 0.08)
			placed[s % 2].append([xform, Color(delay, height, rng.randf(), 0.0)])
	for v in 2:
		var list: Array = placed[v]
		if list.is_empty():
			continue
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.use_custom_data = true
		multimesh.mesh = spike_mesh(310 + v * 17, 6 - v)
		multimesh.instance_count = list.size()
		for i in list.size():
			multimesh.set_instance_transform(i, list[i][0])
			multimesh.set_instance_custom_data(i, list[i][1])
		var node := MultiMeshInstance3D.new()
		node.name = "Spikes_%d" % v
		node.multimesh = multimesh
		node.material_override = _ice_material(2)
		# no shadows: 40 spikes in the sun's cascades cost a 25 ms frame on the
		# iGPU at high (measured 2026-12-03), and the rime under them reads
		# as their shade
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.top_level = true
		add_child(node)
		node.global_transform = Transform3D.IDENTITY
		node.set_instance_shader_parameter("age", 0.0)
		_spikes.append(node)


## Shards flung out over the blast from where the spikes burst.
func _build_shards(centre: Vector3, ground: float, amount: int) -> void:
	var shards := _shard_emitter(amount, 1.5)
	var process := shards.process_material as ShaderMaterial
	process.set_shader_parameter("ring", radius * 0.75)
	process.set_shader_parameter("speed_min", 2.5)
	process.set_shader_parameter("speed_max", 7.5)
	process.set_shader_parameter("floor_y", ground)
	process.set_shader_parameter("size_min", 0.06)
	process.set_shader_parameter("size_max", 0.18)
	add_child(shards)
	shards.top_level = true
	shards.global_position = centre + Vector3.UP * 0.1
	shards.emitting = true


## Freezing mist rolling out over the ground from the heart.
func _build_mist(centre: Vector3, amount: int) -> void:
	var mist := GPUParticles3D.new()
	mist.name = "Mist"
	mist.amount = amount
	mist.lifetime = 1.9
	mist.one_shot = true
	mist.explosiveness = 0.85
	mist.local_coords = false
	mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mist.visibility_aabb = AABB(Vector3(-radius - 4.0, -2.0, -radius - 4.0), Vector3(radius * 2.0 + 8.0, 6.0, radius * 2.0 + 8.0))
	var process := ParticleProcessMaterial.new()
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
	process.angle_min = -180.0
	process.angle_max = 180.0
	process.scale_min = 0.8
	process.scale_max = 1.25
	process.scale_curve = _grow_curve(0.55, 1.5)
	process.color = Color(0.7, 0.82, 0.92, 0.26)
	process.color_ramp = _fade_in_out()
	process.anim_speed_min = 0.8
	process.anim_speed_max = 1.0
	mist.process_material = process
	mist.draw_pass_1 = _smoke_quad(radius * 0.52)
	add_child(mist)
	mist.top_level = true
	mist.global_position = centre + Vector3.UP * 0.55
	mist.emitting = true


## Frost glitter drifting down over the blast.
func _build_glitter(centre: Vector3, amount: int) -> void:
	var glitter := GPUParticles3D.new()
	glitter.name = "Glitter"
	glitter.amount = amount
	glitter.lifetime = 1.8
	glitter.one_shot = true
	glitter.explosiveness = 0.6
	glitter.local_coords = false
	glitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(radius * 0.7, 0.6, radius * 0.7)
	process.direction = Vector3.UP
	process.spread = 60.0
	process.initial_velocity_min = 0.3
	process.initial_velocity_max = 1.4
	process.gravity = Vector3(0.0, -0.9, 0.0)
	process.damping_min = 0.4
	process.damping_max = 0.8
	process.scale_min = 0.5
	process.scale_max = 1.3
	process.color = Color(0.85, 0.96, 1.0)
	process.color_ramp = _fade_in_out()
	glitter.process_material = process
	glitter.draw_pass_1 = _star_quad(0.1)
	add_child(glitter)
	glitter.top_level = true
	glitter.global_position = centre + Vector3.UP * 1.4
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

## Crystals grown round a frozen body's feet (StatusFX): a ring of leaning
## ones and a few small ones between, growing in one after another.
static func crystal_ring(holder: Node3D, body_radius: float, head: float) -> void:
	var grow := clampf(head / 1.9, 0.8, 2.0)
	var count := 9
	for i in count:
		var small := i % 3 == 2
		var length := (randf_range(0.22, 0.34) if small else randf_range(0.42, 0.78)) * grow
		var width := (randf_range(0.05, 0.07) if small else randf_range(0.08, 0.12)) * grow
		var node := MeshInstance3D.new()
		# four shapes of unit length, sized by the node's scale
		node.mesh = crystal_mesh(5300 + i % 4, 6 if i % 2 == 0 else 5, 1.0, 0.16)
		node.material_override = _ice_material(0)
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.set_instance_shader_parameter("glow", 0.9)
		var a := TAU * float(i) / float(count) + randf_range(-0.2, 0.2)
		var r := body_radius * (randf_range(0.95, 1.2) if small else randf_range(0.65, 0.92))
		node.position = Vector3(cos(a) * r, length * 0.28, sin(a) * r)
		var lean := randf_range(0.25, 0.6)
		node.rotation = Vector3(sin(a) * lean, randf_range(0.0, TAU), -cos(a) * lean)
		node.scale = Vector3.ONE * 0.01
		holder.add_child(node)
		var size := Vector3(width / 0.16, length, width / 0.16)
		var tween := node.create_tween()
		tween.tween_interval(float(i) * 0.018)
		tween.tween_property(node, "scale", size, 0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## A frozen body thaws: its ice bursts into shards that tumble to the ground,
## a puff of frost dust, the cracking sound.
static func shatter(world: Node, feet: Vector3, body_radius: float, head: float) -> void:
	if world == null or not is_instance_valid(world):
		return
	var shards := _shard_emitter(18, 1.1)
	var process := shards.process_material as ShaderMaterial
	process.set_shader_parameter("dir", Vector3.UP)
	process.set_shader_parameter("spread_deg", 75.0)
	process.set_shader_parameter("speed_min", 2.0)
	process.set_shader_parameter("speed_max", 5.5)
	process.set_shader_parameter("emit_radius", body_radius * 0.8)
	process.set_shader_parameter("floor_y", feet.y)
	process.set_shader_parameter("size_min", 0.05)
	process.set_shader_parameter("size_max", 0.15 * clampf(head / 1.9, 0.8, 1.6))
	world.add_child(shards)
	shards.global_position = feet + Vector3.UP * head * 0.45
	shards.emitting = true
	shards.finished.connect(shards.queue_free)
	# a thin grey-blue dust (the flipbook is unshaded: a pale tint reads as a
	# white ball in the sun)
	var size := clampf(body_radius * 2.0, 1.0, 3.0)
	FlipbookFX.play(world, feet, [
		{"atlas": "smoke_puff_8x8_1k", "size": size, "height": head * 0.4, "fps": 30.0, "tint": Color(0.6, 0.7, 0.8), "opacity": 0.32},
	], {"life": 1.0, "name": "ThawDust"})
	var audio := world.get_node_or_null("/root/AudioManager")
	if audio != null:
		audio.call("play_sound_at", THAW_SOUND, feet + Vector3.UP * head * 0.5)


# ------------------------------------------------------------------ meshes

## A long crystal along +Y, `length` from point to point: a ring of `sides`
## facets with a long point at the front and a shorter one at the back, its
## corners pushed in and out a little so no two facets are alike. Flat
## normals (each face its own vertices), UV.y running 0..1 along it.
static func crystal_mesh(seed: int, sides: int, length: float, width: float) -> ArrayMesh:
	var key := "crystal|%d|%d|%.3f|%.3f" % [seed, sides, length, width]
	if _kept.has(key):
		return _kept[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var y0 := -length * 0.5
	var y3 := length * 0.5
	var y1 := y0 + length * rng.randf_range(0.18, 0.26)
	var y2 := y3 - length * rng.randf_range(0.3, 0.42)
	var back := Vector3(rng.randf_range(-0.15, 0.15) * width, y0, rng.randf_range(-0.15, 0.15) * width)
	var front := Vector3(rng.randf_range(-0.2, 0.2) * width, y3, rng.randf_range(-0.2, 0.2) * width)
	var ring_a: Array = []
	var ring_b: Array = []
	for i in sides:
		var a := TAU * (float(i) + rng.randf_range(-0.18, 0.18)) / float(sides)
		var ra := width * rng.randf_range(0.72, 0.95)
		var rb := width * rng.randf_range(0.85, 1.1)
		ring_a.append(Vector3(cos(a) * ra, y1 + rng.randf_range(-0.04, 0.04) * length, sin(a) * ra))
		ring_b.append(Vector3(cos(a) * rb, y2 + rng.randf_range(-0.05, 0.05) * length, sin(a) * rb))
	var st := _Faces.new()
	for i in sides:
		var j := (i + 1) % sides
		st.tri(back, ring_a[j], ring_a[i])
		st.quad(ring_a[i], ring_a[j], ring_b[j], ring_b[i])
		st.tri(ring_b[i], ring_b[j], front)
	var mesh := st.commit(length)
	_kept[key] = mesh
	return mesh


## A spike of the blast, one metre high from its foot (y 0, sunk a little
## below) to its point: a thick base, a waist, a long leaning point. The
## draw shader stretches it to each spike's height.
static func spike_mesh(seed: int, sides: int) -> ArrayMesh:
	var key := "spike|%d|%d" % [seed, sides]
	if _kept.has(key):
		return _kept[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var width := 0.16
	var foot: Array = []
	var waist: Array = []
	for i in sides:
		var a := TAU * (float(i) + rng.randf_range(-0.2, 0.2)) / float(sides)
		var r0 := width * rng.randf_range(0.85, 1.1)
		var r1 := width * rng.randf_range(0.55, 0.8)
		foot.append(Vector3(cos(a) * r0, -0.12, sin(a) * r0))
		waist.append(Vector3(cos(a) * r1, rng.randf_range(0.42, 0.58), sin(a) * r1))
	var tip := Vector3(rng.randf_range(-0.05, 0.05), 1.0, rng.randf_range(-0.05, 0.05))
	var st := _Faces.new()
	for i in sides:
		var j := (i + 1) % sides
		st.quad(foot[i], foot[j], waist[j], waist[i])
		st.tri(waist[i], waist[j], tip)
	var mesh := st.commit(1.0)
	_kept[key] = mesh
	return mesh


## A chip of ice: a small irregular double point.
static func shard_mesh() -> ArrayMesh:
	if _kept.has("shard"):
		return _kept["shard"]
	var mesh := crystal_mesh(8821, 4, 1.0, 0.36)
	_kept["shard"] = mesh
	return mesh


## Faces of a closed, roughly convex solid round the Y axis, each wound to
## face out from the axis and given its own flat normal.
class _Faces:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()

	func tri(a: Vector3, b: Vector3, c: Vector3) -> void:
		var n := (b - a).cross(c - a)
		var mid := (a + b + c) / 3.0
		var out := mid - Vector3(0.0, mid.y, 0.0)
		if out.length_squared() < 0.000001:
			out = Vector3.UP * signf(mid.y)
		# Godot's front faces wind clockwise seen from outside: the cross
		# product of a clockwise triangle points in
		if n.dot(out) > 0.0:
			var t := b
			b = c
			c = t
			n = -n
		var face := -n.normalized()
		for v: Vector3 in [a, b, c]:
			verts.append(v)
			normals.append(face)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
		tri(a, b, c)
		tri(a, c, d)

	func commit(length: float) -> ArrayMesh:
		for v: Vector3 in verts:
			uvs.append(Vector2(0.5, v.y / maxf(0.001, length) + 0.5))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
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


static func _ground_material() -> ShaderMaterial:
	if _kept.has("ground"):
		return _kept["ground"]
	var material := ShaderMaterial.new()
	material.shader = GROUND_SHADER
	material.set_shader_parameter("noise", SpellEffect.asset(NOISE))
	material.set_shader_parameter("spread", SPREAD)
	_kept["ground"] = material
	return material


## A burst of `amount` shards (ice_shard_particles.gdshader drawing ice
## chips), one shot.
static func _shard_emitter(amount: int, life: float) -> GPUParticles3D:
	var shards := GPUParticles3D.new()
	shards.name = "Shards"
	shards.amount = amount
	shards.lifetime = life
	shards.one_shot = true
	shards.explosiveness = 0.95
	shards.local_coords = false
	shards.fixed_fps = 0
	shards.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shards.visibility_aabb = AABB(Vector3(-14, -6, -14), Vector3(28, 14, 28))
	var process := ShaderMaterial.new()
	process.shader = SHARD_PROCESS
	shards.process_material = process
	var draw: Mesh = _kept.get("shard_draw")
	if draw == null:
		draw = shard_mesh().duplicate() as Mesh
		draw.surface_set_material(0, _ice_material(1))
		_kept["shard_draw"] = draw
	shards.draw_pass_1 = draw
	return shards


static func _smoke_quad(size: float) -> QuadMesh:
	var key := "smoke|%.2f" % size
	if _kept.has(key):
		return _kept[key]
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.billboard_keep_scale = true
	material.particles_anim_h_frames = 8
	material.particles_anim_v_frames = 8
	material.particles_anim_loop = false
	material.albedo_texture = SpellEffect.asset(SMOKE_ATLAS)
	material.vertex_color_use_as_albedo = true
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.proximity_fade_enabled = true
	material.proximity_fade_distance = 0.8
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.material = material
	_kept[key] = quad
	return quad


static func _glow_quad(size: float) -> QuadMesh:
	return _additive_quad("glow", GLOW_TEX, size)


static func _star_quad(size: float) -> QuadMesh:
	return _additive_quad("star", STAR_TEX, size)


static func _additive_quad(kind: String, texture: String, size: float) -> QuadMesh:
	var key := "%s|%.3f" % [kind, size]
	if _kept.has(key):
		return _kept[key]
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.albedo_texture = SpellEffect.asset(texture)
	material.vertex_color_use_as_albedo = true
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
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
