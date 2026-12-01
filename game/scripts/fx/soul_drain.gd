extends Node3D
class_name SoulDrain

## A Pallid feeds: pale wisps of the victim's soul tear out of its chest and
## are pulled into the Pallid's face along a bowed path that follows both
## bodies as they move. A wisp is a soft smoke flipbook (additive, cold
## white-blue) that quickens and thins as it is drawn in; a few carry a bright
## core. Smoke and light only: no lines, no rings (in-world marks never look
## drawn). Presentation only; nothing here is decided.
##
##   SoulDrain.pull(world, victim, pallid, strength)
##     strength ~0.3: the aura's chill, a faint trickle
##              ~0.6: a blow, a short tear
##              ~1.2: the kiss, a long stream

const SHADER_ADD := preload("res://assets/shaders/spell_layer_add.gdshader")
const SMOKE := "res://assets/vfx/atlases/smoke_puff_8x8_1k.png"
const CORE := "res://assets/vfx/atlases/energy_orb_8x8_1k.png"
const TINT := Color(0.62, 0.86, 1.0)
const CORE_TINT := Color(0.8, 0.95, 1.0)
## Where a soul leaves the victim (over its feet) and how far into the
## Pallid's face the stream ends (below its head height, toward the victim).
const CHEST := 1.2
const MOUTH_DROP := 0.45
const MOUTH_AHEAD := 0.3
## One wisp's flight from chest to mouth (seconds, at strength 1).
const FLIGHT := 0.62

var victim: Node3D
var source: Node3D
var _source_height := 2.4
var _wisps: Array = []
var _age := 0.0
var _life := 1.0
## When the first wisps reach the mouth: a soft cold glow there (-1: shown).
var _swallow_at := -1.0

## Draw `victim`'s soul into `pallid` (any Node3D; a CreatureView's
## head_height places the mouth). Returns the effect, or null when nothing is
## drawn (headless, or a body gone).
static func pull(world: Node, victim_body: Node3D, pallid: Node3D, strength: float) -> SoulDrain:
	if world == null or not world.is_inside_tree() or DisplayServer.get_name() == "headless":
		return null
	if victim_body == null or pallid == null or not is_instance_valid(victim_body) or not is_instance_valid(pallid):
		return null
	var fx := SoulDrain.new()
	fx.name = "SoulDrain"
	fx.victim = victim_body
	fx.source = pallid
	var head: Variant = pallid.get("head_height")
	fx._source_height = clampf(float(head) - MOUTH_DROP, 1.2, 4.0) if head != null else 2.2
	world.add_child(fx)
	var weight := clampf(strength / 1.2, 0.0, 1.0)
	var count := int(round(lerpf(5.0, 26.0, weight)))
	# how long the soul keeps tearing out of the victim
	var span := lerpf(0.35, 1.3, weight)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var flight := 0.0
	for i in count:
		flight = maxf(flight, fx._add_wisp(rng, float(i) / float(maxi(1, count - 1)) * span, weight, i % 3 == 0))
	fx._life = span + flight + 0.1
	# the tear at the chest: a breath of pale smoke where the soul leaves
	FlipbookFX.play(world, victim_body.global_position, [
		{"atlas": "smoke_puff_8x8_1k", "size": lerpf(0.35, 0.55, weight), "height": CHEST, "fps": 34.0,
			"tint": TINT, "opacity": lerpf(0.2, 0.35, weight), "roll": rng.randf() * TAU},
	], {"life": 1.0, "name": "SoulTear"})
	fx._swallow_at = flight * 0.85
	return fx

## One wisp leaving at `delay`; returns its flight time.
func _add_wisp(rng: RandomNumberGenerator, delay: float, weight: float, core: bool) -> float:
	var material := ShaderMaterial.new()
	material.shader = SHADER_ADD
	material.set_shader_parameter("atlas", SpellEffect.asset(CORE if core else SMOKE))
	material.set_shader_parameter("grid", Vector2(8, 8))
	material.set_shader_parameter("frame", 0.0)
	material.set_shader_parameter("billboard", true)
	material.set_shader_parameter("tint", CORE_TINT if core else TINT)
	material.set_shader_parameter("opacity", 0.0)
	material.set_shader_parameter("soft_fade", 0.35)
	material.set_shader_parameter("roll", rng.randf() * TAU)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = material
	var node := MeshInstance3D.new()
	node.mesh = quad
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visible = false
	add_child(node)
	var flight := FLIGHT * rng.randf_range(0.8, 1.2) * lerpf(0.85, 1.15, weight)
	_wisps.append({
		"node": node, "material": material, "delay": delay, "flight": flight,
		# where on the chest it tears out, how it bows on the way
		"jitter": Vector3(rng.randf_range(-0.18, 0.18), rng.randf_range(-0.2, 0.25), rng.randf_range(-0.18, 0.18)),
		"side": rng.randf_range(-1.0, 1.0), "lift": rng.randf_range(0.25, 0.85),
		"phase": rng.randf() * TAU, "frame": rng.randf_range(6.0, 18.0),
		"size": (rng.randf_range(0.24, 0.34) if core else rng.randf_range(0.45, 0.7)) * lerpf(0.9, 1.25, weight),
		"opacity": (1.0 if core else rng.randf_range(0.7, 0.95)) * lerpf(0.7, 1.0, weight),
		"core": core,
	})
	return delay + flight

func _process(delta: float) -> void:
	_age += delta
	if _age >= _life or not is_instance_valid(victim) or not is_instance_valid(source) \
			or not victim.is_inside_tree() or not source.is_inside_tree():
		queue_free()
		return
	var from := victim.global_position + Vector3.UP * CHEST
	var toward := victim.global_position - source.global_position
	toward.y = 0.0
	toward = toward.normalized() if toward.length_squared() > 0.0001 else Vector3.FORWARD
	var to := source.global_position + Vector3.UP * _source_height + toward * MOUTH_AHEAD
	if _swallow_at >= 0.0 and _age >= _swallow_at:
		_swallow_at = -1.0
		FlipbookFX.play(get_parent(), to - Vector3.UP * 0.6, [
			{"atlas": "energy_orb_8x8_1k", "size": 0.7, "height": 0.6, "fps": 30.0, "tint": CORE_TINT, "opacity": 0.55},
		], {"life": 0.9, "name": "SoulSwallow"})
	var path := to - from
	var side := Vector3.UP.cross(path).normalized()
	if side.length_squared() < 0.0001:
		side = Vector3.RIGHT
	for wisp: Dictionary in _wisps:
		var node := wisp["node"] as MeshInstance3D
		var t := (_age - float(wisp["delay"])) / float(wisp["flight"])
		if t < 0.0 or t >= 1.0:
			node.visible = false
			continue
		node.visible = true
		# torn loose, drawn along the whole way, gathering at the end
		var u := t * t * (3.0 - 2.0 * t)
		var start := from + (wisp["jitter"] as Vector3)
		var bow := start.lerp(to, 0.5) + Vector3.UP * float(wisp["lift"]) + side * float(wisp["side"]) * 0.55
		var at := start.lerp(bow, u).lerp(bow.lerp(to, u), u)
		at += side * sin(t * 9.0 + float(wisp["phase"])) * 0.07 * (1.0 - t)
		node.global_position = at
		var size := float(wisp["size"]) * lerpf(1.0, 0.6, u)
		node.scale = Vector3(size, size, size)
		var fade := clampf(t / 0.12, 0.0, 1.0) * clampf((1.0 - t) / 0.12, 0.0, 1.0)
		var material := wisp["material"] as ShaderMaterial
		material.set_shader_parameter("opacity", float(wisp["opacity"]) * fade)
		material.set_shader_parameter("frame", fmod(float(wisp["frame"]) + t * (40.0 if bool(wisp["core"]) else 24.0), 64.0))
