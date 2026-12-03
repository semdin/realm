extends Node3D
class_name ShockFX

## Stun Bolt's lightning (LightningBolts: bolts the GPU bends into shape), built
## by a SpellEffect stage through a `custom` layer ({"kind": "custom",
## "by": "shock", "fx": part}):
##
##   cast    crimson arcs crackling round the wand tip as the charge gathers,
##           a white-hot point in a red corona growing there, spent as the
##           bolt leaves;
##   flight  a lance of plasma: a white-hot core in a crimson corona, a short
##           crackling spine of lightning behind it and three filaments
##           coiling round it, fraying out behind; crackles left hanging in
##           the air along its path for a blink;
##   impact  the discharge: bolts striking from the hit down into the ground
##           all round the body, branches forking off into the air, and where
##           the charge ran a Lichtenberg figure burnt into the ground that
##           cools from white-hot through crimson to char (shock_scorch).
##
## A stunned body discharges into the ground now and then while the stun
## lasts (`discharge`, from StatusFX). Counts follow the effect quality.
## Presentation only.

const SCORCH_SHADER := preload("res://assets/shaders/shock_scorch.gdshader")
const FIGURE := "res://assets/vfx/tex/lichtenberg_512.png"
const GLOW_TEX := "res://assets/vfx/tex/soft_glow_512.png"
const CRIMSON := Color(1.0, 0.13, 0.09)
## Discharge bolts into the ground, forks into the air, by quality.
const IMPACT_COUNTS := {
	"low": {"ground": 5, "forks": 3, "up": 1},
	"medium": {"ground": 6, "forks": 4, "up": 2},
	"high": {"ground": 8, "forks": 5, "up": 2},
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
var _scorch: MeshInstance3D = null
var _crackle_wait := 0.0


static func make(effect: SpellEffect, layer: Dictionary) -> ShockFX:
	var fx := ShockFX.new()
	fx.name = "Shock_" + String(layer.get("fx", "impact"))
	fx.part = String(layer.get("fx", "impact"))
	fx.quality = effect.quality
	fx.direction = effect.direction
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
	for node: Node3D in [_core, _corona]:
		if is_instance_valid(node):
			node.visible = false
	if is_instance_valid(_bolts):
		_bolts.release(0.06)


# ------------------------------------------------------------------ cast

func _build_cast() -> void:
	_bolts = LightningBolts.make(self, CRIMSON)
	var arcs := 3 if quality == "low" else 4
	for i in arcs:
		var out := _random_unit()
		var reach := randf_range(0.22, 0.42)
		_bolts.strike(Callable(self, "_here"), func() -> Vector3: return global_position + out * reach, {
			"width": 0.05, "jag": 0.28, "life": 0.34, "hz": 26.0, "branch": true, "delay": float(i) * 0.04})
	_core = _glow(0.22, Color(1.0, 0.92, 0.9, 0.0))
	_corona = _glow(0.7, Color(1.0, 0.15, 0.1, 0.0))


func _tick_cast() -> void:
	var grow := smoothstep(0.0, 0.22, _age) * (1.0 - smoothstep(0.26, 0.34, _age))
	_set_glow(_core, grow * 0.95)
	_set_glow(_corona, grow * 0.55)


# ------------------------------------------------------------------ flight

func _build_flight() -> void:
	_bolts = LightningBolts.make(self, CRIMSON)
	_bolts.keep = true
	# the plasma's spine: a short crackling lance behind the head
	_bolts.strike(Callable(self, "_here"), func() -> Vector3: return global_position - direction * 1.2, {
		"width": 0.11, "jag": 0.035, "life": 1.0e6, "hz": 30.0, "bright": 1.1})
	# filaments coiling round it, fraying out behind
	var filaments := 2 if quality == "low" else 3
	for i in filaments:
		var phase := TAU * float(i) / float(filaments)
		var back := randf_range(0.9, 1.5)
		_bolts.strike(Callable(self, "_here"), func() -> Vector3: return _coil(phase, back), {
			"width": 0.045, "jag": 0.22, "life": 1.0e6, "hz": 22.0, "branch": true, "bright": 0.8})
	_core = _glow(0.38, Color(1.0, 0.93, 0.9, 0.95))
	_corona = _glow(1.15, Color(1.0, 0.16, 0.1, 0.6))


func _tick_flight(delta: float) -> void:
	if _retired:
		return
	var effect := get_parent() as SpellEffect
	if effect != null:
		direction = effect.direction
	# the corona breathes, as a spark does
	_set_glow(_corona, 0.5 + 0.12 * sin(_age * 41.0) + randf() * 0.06)
	# crackles left hanging in the air along its path, a blink each
	_crackle_wait -= delta
	if _crackle_wait <= 0.0 and is_instance_valid(_bolts):
		_crackle_wait = randf_range(0.04, 0.07) * (1.5 if quality == "low" else 1.0)
		var at := global_position - direction * randf_range(0.6, 1.0)
		var off := _perpendicular() * randf_range(0.15, 0.35)
		_bolts.strike(at, at - direction * randf_range(0.5, 0.9) + off, {
			"width": 0.04, "jag": 0.3, "life": 0.13, "hz": 40.0, "branch": true, "bright": 0.7})


## A point a filament reaches back to: `back` metres behind the head,
## turning round the path.
func _coil(phase: float, back: float) -> Vector3:
	var a := phase + _age * 13.0
	var side := direction.cross(Vector3.UP)
	if side.length_squared() < 0.0001:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := side.cross(direction).normalized()
	return global_position - direction * back + (side * cos(a) + up * sin(a)) * 0.26


# ------------------------------------------------------------------ impact

func _build_impact() -> void:
	var counts: Dictionary = IMPACT_COUNTS.get(quality, IMPACT_COUNTS["low"])
	var hit := global_position
	var ground := floor_y if floor_y > SpellEffect.NO_FLOOR else hit.y - 1.0
	var feet := Vector3(hit.x, ground, hit.z)
	_bolts = LightningBolts.make(self, CRIMSON)
	# the discharge into the ground all round the body
	var n := int(counts["ground"])
	var turn := randf() * TAU
	for i in n:
		var a := turn + TAU * (float(i) + randf_range(-0.3, 0.3)) / float(n)
		var p := feet + Vector3(cos(a), 0.0, sin(a)) * randf_range(STRIKE_REACH.x, STRIKE_REACH.y)
		p.y = _ground_at(p, ground) + 0.02
		_bolts.strike(hit, p, {"width": randf_range(0.15, 0.22), "jag": 0.16, "life": randf_range(0.26, 0.4),
			"hz": 24.0, "delay": float(i) * 0.012, "bright": 1.2})
	# forks thrown off into the air
	for i in int(counts["forks"]):
		var out := Vector3(randf_range(-1.0, 1.0), randf_range(-0.2, 0.5), randf_range(-1.0, 1.0)).normalized()
		_bolts.strike(hit, hit + out * randf_range(0.6, 1.3), {"width": 0.07, "jag": 0.25, "life": 0.2,
			"hz": 30.0, "branch": true, "delay": randf_range(0.0, 0.08)})
	for i in int(counts["up"]):
		var up := (Vector3.UP + _random_unit() * 0.35).normalized()
		_bolts.strike(hit, hit + up * randf_range(0.8, 1.5), {"width": 0.07, "jag": 0.22, "life": 0.16,
			"hz": 30.0, "branch": true, "delay": randf_range(0.0, 0.05)})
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
	bolts.strike(from, to, {"width": 0.08, "jag": 0.2, "life": randf_range(0.1, 0.16), "hz": 35.0, "bright": 0.9})
	var fork := (to - from).normalized().rotated(Vector3.UP, randf_range(-1.0, 1.0))
	bolts.strike(from, from + fork * randf_range(0.35, 0.6), {"width": 0.05, "jag": 0.25, "life": 0.1,
		"hz": 40.0, "branch": true})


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
		bolts.strike(from, to, {"width": 0.045, "jag": 0.22, "life": randf_range(0.1, 0.2), "hz": 32.0,
			"bright": 0.85, "delay": randf_range(0.0, 0.12)})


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
## bloom at low, the light has to be drawn).
func _glow(size: float, colour: Color) -> MeshInstance3D:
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
	material.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	material.distance_fade_min_distance = 0.6
	material.distance_fade_max_distance = 1.8
	quad.material = material
	node.mesh = quad
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
