extends Node3D
class_name ShockFX

## Stun Bolt's lightning (LightningBolts: strikes baked into an atlas, bent
## and re-struck on the GPU), built by a SpellEffect stage through a `custom`
## layer ({"kind": "custom", "by": "shock", "fx": part}):
##
##   cast    crimson arcs crackling off the wand tip as the charge gathers
##           there, a white-hot point in a red corona and a star growing on
##           it, spent in a pop as the bolt leaves;
##   flight  a ball of lightning: a white-hot core in a crimson corona and a
##           flaring star, arcs snapping round it, a crackling lance of
##           lightning trailing it and filaments coiling round that, crackles
##           left hanging in the air along its path for a blink;
##   impact  the discharge: thick bolts striking from the hit down into the
##           ground all round the body (each drawing itself across, flashing
##           and re-striking), a white-hot spot where each lands, branches
##           forking off into the air, and where the charge ran a Lichtenberg
##           figure burnt into the ground that cools from white-hot through
##           crimson to char (shock_scorch).
##
## A stunned body discharges into the ground now and then while the stun
## lasts (`discharge`, from StatusFX). Counts follow the effect quality.
## Presentation only.

const SCORCH_SHADER := preload("res://assets/shaders/shock_scorch.gdshader")
const FIGURE := "res://assets/vfx/tex/lichtenberg_512.png"
const GLOW_TEX := "res://assets/vfx/tex/soft_glow_512.png"
const STAR_TEX := "res://assets/vfx/tex/star_flare_256.png"
const CRIMSON := Color(1.0, 0.13, 0.09)
## Discharge bolts into the ground, forks into the air, by quality.
const IMPACT_COUNTS := {
	"low": {"ground": 5, "forks": 3, "up": 2},
	"medium": {"ground": 6, "forks": 4, "up": 2},
	"high": {"ground": 7, "forks": 5, "up": 3},
}
## How far round the body the discharge lands (m) and the burn's reach.
const STRIKE_REACH := Vector2(1.1, 2.6)
const SCORCH_REACH := 2.6
const SCORCH_LIFE := 2.4

static var _kept: Dictionary = {}

var part := "impact"
var quality := "low"
var direction := Vector3.FORWARD
var floor_y := SpellEffect.NO_FLOOR
var floor_normal := Vector3.UP
## Finds the ground under a point (CombatView.floor_at), or null.
var floor_probe: Callable

var _age := 0.0
var _retired := false
var _bolts: LightningBolts = null
var _core: MeshInstance3D = null
var _corona: MeshInstance3D = null
var _star: MeshInstance3D = null
var _scorch: MeshInstance3D = null
var _crackle_wait := 0.0
## When the bolt leaves the wand, from the cast's start (CombatView: half
## the spell's cast lock, in whole sim ticks).
var _release := 0.14
## Where the discharge's bolts land: [glow, when it lands (s), how bright].
var _spots: Array = []


static func make(effect: SpellEffect, layer: Dictionary) -> ShockFX:
	var fx := ShockFX.new()
	fx.name = "Shock_" + String(layer.get("fx", "impact"))
	fx.part = String(layer.get("fx", "impact"))
	fx.quality = effect.quality
	fx.direction = effect.direction
	fx.floor_y = effect.floor_y
	fx.floor_normal = effect.floor_normal
	var hz := float(RealmInfo.sim_hz())
	var lock := float(HudActionBar.spells().get(effect.spell_id, {}).get("cast_lock", 0.28))
	fx._release = maxf(1.0, round(lock * 0.5 * hz)) / hz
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
			fx._build_impact()
	return fx


func _process(delta: float) -> void:
	_age += delta
	match part:
		"cast":
			_tick_cast()
		"flight":
			_tick_flight(delta)
		_:
			_tick_impact()


## The bolt ended (SpellEffect.retire_travel): its light goes out on the hit
## and its lightning lets go.
func retire() -> void:
	_retired = true
	for node: Node3D in [_core, _corona, _star]:
		if is_instance_valid(node):
			node.visible = false
	if is_instance_valid(_bolts):
		_bolts.release(0.06)


# ------------------------------------------------------------------ cast

func _build_cast() -> void:
	_bolts = LightningBolts.make(self, CRIMSON)
	var arcs := 3 if quality == "low" else 5
	for i in arcs:
		var out := _random_unit()
		var reach := randf_range(0.25, 0.5)
		_bolts.strike(Callable(self, "_here"), func() -> Vector3: return global_position + out * reach, {
			"width": 0.016, "halo": 0.04, "jag": 0.12, "life": _release + 0.05 - float(i) * 0.02,
			"hz": 26.0, "branch": true, "delay": float(i) * 0.02, "lead": 0.02})
	_core = _glow(0.24, Color(1.0, 0.94, 0.92, 0.0))
	_corona = _glow(0.6, Color(1.0, 0.15, 0.1, 0.0))
	_star = _glow(0.7, Color(1.0, 0.75, 0.72, 0.0), STAR_TEX)


func _tick_cast() -> void:
	# the charge gathers, then pops as the bolt leaves
	# (the cast's own event lands a frame or two after the hero starts, so
	# the pop leads the release a little to meet the bolt leaving)
	var at := _release - 0.04
	var grow := smoothstep(0.0, at, _age) * (1.0 - smoothstep(at, at + 0.06, _age))
	_set_glow(_core, grow)
	_set_glow(_corona, grow * 0.45)
	var pop := exp(-pow((_age - at) / 0.028, 2.0))
	_set_glow(_star, grow * 0.45 + pop)
	if is_instance_valid(_star):
		_star.scale = Vector3.ONE * (0.6 + grow * 0.3 + pop * 0.6) * randf_range(0.9, 1.1)


# ------------------------------------------------------------------ flight

func _build_flight() -> void:
	_bolts = LightningBolts.make(self, CRIMSON)
	_bolts.keep = true
	# the lance: a crackling bolt trailing the head
	_bolts.strike(Callable(self, "_here"), func() -> Vector3: return global_position - direction * 2.0, {
		"width": 0.05, "halo": 0.16, "jag": 0.03, "life": 1.0e6, "hz": 26.0, "bright": 1.1, "lead": 0.0})
	# filaments coiling round it, fraying out behind
	var filaments := 2 if quality == "low" else 3
	for i in filaments:
		var phase := TAU * float(i) / float(filaments)
		var back := randf_range(1.0, 1.6)
		_bolts.strike(Callable(self, "_here"), func() -> Vector3: return _coil(phase, back), {
			"width": 0.02, "jag": 0.1, "life": 1.0e6, "hz": 20.0, "branch": true, "bright": 0.85, "lead": 0.0})
	# arcs snapping round the ball, every one off it to a point turning round it
	var arcs := 3 if quality == "low" else 4
	for i in arcs:
		var phase := TAU * float(i) / float(arcs)
		var tilt := randf_range(-0.9, 0.9)
		_bolts.strike(Callable(self, "_here"), func() -> Vector3: return _orbit(phase, tilt), {
			"width": 0.014, "halo": 0.03, "jag": 0.15, "life": 1.0e6, "hz": 30.0, "branch": true,
			"bright": 0.9, "lead": 0.0})
	_corona = _glow(1.2, Color(1.0, 0.16, 0.1, 0.6))
	_core = _glow(0.36, Color(1.0, 0.95, 0.93, 1.0))
	_star = _glow(0.95, Color(1.0, 0.7, 0.66, 0.8), STAR_TEX)


func _tick_flight(delta: float) -> void:
	if _retired:
		return
	var effect := get_parent() as SpellEffect
	if effect != null:
		direction = effect.direction
	# the corona breathes and the star flares, as a spark does
	_set_glow(_corona, 0.55 + 0.12 * sin(_age * 41.0) + randf() * 0.08)
	if is_instance_valid(_star):
		_set_glow(_star, randf_range(0.55, 0.95))
		_star.scale = Vector3.ONE * randf_range(0.8, 1.15)
	# crackles left hanging in the air along its path, a blink each
	_crackle_wait -= delta
	if _crackle_wait <= 0.0 and is_instance_valid(_bolts):
		_crackle_wait = randf_range(0.04, 0.07) * (1.5 if quality == "low" else 1.0)
		var at := global_position - direction * randf_range(0.6, 1.2)
		var off := _perpendicular() * randf_range(0.2, 0.45)
		_bolts.strike(at, at - direction * randf_range(0.5, 1.0) + off, {
			"width": 0.016, "halo": 0.04, "jag": 0.12, "life": 0.14, "hz": 40.0, "branch": true,
			"bright": 0.75, "lead": 0.02})


## A point an arc round the ball reaches: on a sphere about it, turning.
func _orbit(phase: float, tilt: float) -> Vector3:
	var a := phase + _age * 17.0
	var side := direction.cross(Vector3.UP)
	if side.length_squared() < 0.0001:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := side.cross(direction).normalized()
	var round_it := (side * cos(a) + up * sin(a)) * sqrt(1.0 - tilt * tilt) + direction * tilt
	return global_position + round_it * (0.32 + 0.06 * sin(_age * 23.0 + phase))


## A point a filament reaches back to: `back` metres behind the head,
## turning round the path.
func _coil(phase: float, back: float) -> Vector3:
	var a := phase + _age * 13.0
	var side := direction.cross(Vector3.UP)
	if side.length_squared() < 0.0001:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := side.cross(direction).normalized()
	return global_position - direction * back + (side * cos(a) + up * sin(a)) * 0.3


# ------------------------------------------------------------------ impact

func _build_impact() -> void:
	var counts: Dictionary = IMPACT_COUNTS.get(quality, IMPACT_COUNTS["low"])
	var hit := global_position
	var ground := floor_y if floor_y > SpellEffect.NO_FLOOR else hit.y - 1.0
	var feet := Vector3(hit.x, ground, hit.z)
	_bolts = LightningBolts.make(self, CRIMSON)
	# the discharge into the ground all round the body: thick bolts, each
	# drawing itself down, flashing and re-striking, a white-hot spot where
	# it lands
	var n := int(counts["ground"])
	var turn := randf() * TAU
	for i in n:
		var a := turn + TAU * (float(i) + randf_range(-0.3, 0.3)) / float(n)
		var p := feet + Vector3(cos(a), 0.0, sin(a)) * randf_range(STRIKE_REACH.x, STRIKE_REACH.y)
		p.y = _ground_at(p, ground) + 0.02
		var delay := float(i) * 0.018
		var bright := randf_range(1.0, 1.25)
		_bolts.strike(hit, p, {"width": randf_range(0.055, 0.08), "halo": 0.22, "jag": 0.05,
			"life": randf_range(0.3, 0.42), "hz": 15.0, "delay": delay, "bright": bright, "lead": 0.04})
		_spots.append([_glow(0.55, Color(1.0, 0.55, 0.5, 0.0), GLOW_TEX, true), delay + 0.04, bright])
		(_spots[-1][0] as Node3D).global_position = p + Vector3.UP * 0.06
	# forks thrown off into the air
	for i in int(counts["forks"]):
		var out := Vector3(randf_range(-1.0, 1.0), randf_range(-0.2, 0.5), randf_range(-1.0, 1.0)).normalized()
		_bolts.strike(hit, hit + out * randf_range(0.7, 1.5), {"width": 0.026, "halo": 0.07, "jag": 0.1,
			"life": 0.22, "hz": 22.0, "branch": true, "delay": randf_range(0.0, 0.08), "lead": 0.025})
	for i in int(counts["up"]):
		var up := (Vector3.UP + _random_unit() * 0.35).normalized()
		_bolts.strike(hit, hit + up * randf_range(0.9, 1.7), {"width": 0.03, "halo": 0.08, "jag": 0.08,
			"life": 0.2, "hz": 22.0, "branch": true, "delay": randf_range(0.0, 0.05), "lead": 0.03})
	# the figure the charge burns into the ground
	_scorch = MeshInstance3D.new()
	_scorch.name = "Scorch"
	var box := BoxMesh.new()
	box.size = Vector3(SCORCH_REACH * 2.0 + 0.5, 3.0, SCORCH_REACH * 2.0 + 0.5)
	_scorch.mesh = box
	_scorch.material_override = _scorch_material()
	_scorch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_scorch.top_level = true
	add_child(_scorch)
	_scorch.global_position = feet
	_scorch.set_instance_shader_parameter("reach", SCORCH_REACH)
	_scorch.set_instance_shader_parameter("seed", randf())
	_scorch.set_instance_shader_parameter("plane", floor_normal)
	_scorch.set_instance_shader_parameter("age", 0.0)


func _tick_impact() -> void:
	if is_instance_valid(_scorch):
		_scorch.set_instance_shader_parameter("age", _age)
		_scorch.visible = _age < SCORCH_LIFE
	for spot: Array in _spots:
		var node := spot[0] as MeshInstance3D
		var since := _age - float(spot[1])
		var on := 0.0 if since < 0.0 else exp(-since * 7.0) * randf_range(0.8, 1.0)
		_set_glow(node, on * float(spot[2]))
		if is_instance_valid(node):
			node.visible = on > 0.01


func _ground_at(p: Vector3, ground: float) -> float:
	if floor_probe.is_valid():
		var y := float(floor_probe.call(p))
		if y > SpellEffect.NO_FLOOR and absf(y - ground) < 2.5:
			return y
	return ground


# ------------------------------------------------------------------ stun

## A stunned body lets some of its charge go into the ground: a short bolt
## from `from` (on the body) down to the ground near its feet, a fork off it.
static func discharge(world: Node, from: Vector3, ground: float, body_radius: float) -> void:
	if world == null or not is_instance_valid(world):
		return
	var bolts := LightningBolts.make(world, CRIMSON)
	var a := randf() * TAU
	var to := Vector3(from.x, ground + 0.02, from.z) + Vector3(cos(a), 0.0, sin(a)) * body_radius * randf_range(0.8, 1.8)
	bolts.strike(from, to, {"width": 0.035, "halo": 0.12, "jag": 0.08, "life": randf_range(0.12, 0.18),
		"hz": 30.0, "bright": 1.0, "lead": 0.03})
	var fork := (to - from).normalized().rotated(Vector3.UP, randf_range(-1.0, 1.0))
	bolts.strike(from, from + fork * randf_range(0.35, 0.6), {"width": 0.018, "halo": 0.04, "jag": 0.12,
		"life": 0.1, "hz": 40.0, "branch": true, "lead": 0.02})


## Arcs crawling over a stunned body: short bolts round its surface between
## two points of it (on `bolts`, a node StatusFX keeps for the stun).
static func crawl(bolts: LightningBolts, feet: Vector3, body_radius: float, head: float, count: int) -> void:
	if bolts == null or not is_instance_valid(bolts):
		return
	for i in count:
		var a := randf() * TAU
		var b := a + randf_range(0.7, 1.6) * (1.0 if randf() < 0.5 else -1.0)
		var r := body_radius * 0.95
		var from := feet + Vector3(cos(a) * r, head * randf_range(0.25, 0.9), sin(a) * r)
		var to := feet + Vector3(cos(b) * r, head * randf_range(0.2, 0.95), sin(b) * r)
		bolts.strike(from, to, {"width": 0.016, "halo": 0.035, "jag": 0.12, "life": randf_range(0.1, 0.2),
			"hz": 30.0, "bright": 0.9, "delay": randf_range(0.0, 0.12), "lead": 0.02})


# ------------------------------------------------------------------ pieces

func _here() -> Vector3:
	return global_position


func _perpendicular() -> Vector3:
	var p := direction.cross(_random_unit())
	return p.normalized() if p.length_squared() > 0.0001 else Vector3.UP


static func _random_unit() -> Vector3:
	var v := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
	return v.normalized() if v.length_squared() > 0.0001 else Vector3.UP


## A soft additive glow on the effect (the light of the plasma: with no
## bloom at low, the light has to be drawn), or a star flare (`tex`). A
## `free` glow stays where it is put in the world.
func _glow(size: float, colour: Color, tex: String = GLOW_TEX, free := false) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.billboard_keep_scale = true
	material.albedo_texture = SpellEffect.asset(tex)
	material.albedo_color = colour
	material.render_priority = 1
	material.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	material.distance_fade_min_distance = 0.6
	material.distance_fade_max_distance = 1.8
	quad.material = material
	node.mesh = quad
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.top_level = free
	add_child(node)
	return node


static func _set_glow(node: MeshInstance3D, alpha: float) -> void:
	if node == null or not is_instance_valid(node):
		return
	((node.mesh as QuadMesh).material as StandardMaterial3D).albedo_color.a = clampf(alpha, 0.0, 1.0)


static func _scorch_material() -> ShaderMaterial:
	if _kept.has("scorch"):
		return _kept["scorch"]
	var material := ShaderMaterial.new()
	material.shader = SCORCH_SHADER
	material.set_shader_parameter("figure", SpellEffect.asset(FIGURE))
	material.set_shader_parameter("linger", SCORCH_LIFE)
	_kept["scorch"] = material
	return material
