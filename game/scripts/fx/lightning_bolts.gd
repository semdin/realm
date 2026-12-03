extends MultiMeshInstance3D
class_name LightningBolts

## Bolts of lightning, drawn by the GPU (lightning.gdshader): each bolt is
## one instance of a strip, the strike itself one of the bolts baked into
## lightning_atlas.png (kinks, branches, twigs and glow), picked by a strike
## seed and bent gently in the vertex shader, so a re-strike is one number
## per bolt and nothing is rebuilt on the CPU. A bolt runs from `from` to `to`
## (or between two Callables that return points, for a bolt riding something
## that moves), its white-hot core `width` metres across, a soft halo `halo`
## metres round it; each strike draws itself across from its start in
## `lead` seconds, flashes and settles, and the bolt is struck anew `hz`
## times a second until the end of its `life`, when its core thins and cools
## to crimson as it fades. A `branch` frays out to a free tip instead of
## landing. The node lives in world space at the origin and frees itself
## when its last bolt is gone (unless `keep`).

const SHADER := preload("res://assets/shaders/lightning.gdshader")
const ATLAS := "res://assets/vfx/tex/lightning_atlas.png"
const SEGMENTS := 24
const MAX_BOLTS := 48
## The baked main channel's core half-width, as a share of the bolt's length
## (lightning_atlas.py: 1.7 px of 512).
const BAKED_HALF := 1.7 / 512.0

static var _strip: ArrayMesh = null
static var _materials: Dictionary = {}

## Keep the node when it has no bolts (an emitter that strikes again).
var keep := false
var _bolts: Array = []
var _clock := 0.0


## A node for bolts of `colour` (the glow; the filament is white-hot).
static func make(parent: Node, colour: Color) -> LightningBolts:
	var bolts := LightningBolts.new()
	bolts.name = "Lightning"
	bolts.material_override = _material(colour)
	parent.add_child(bolts)
	return bolts


func _init() -> void:
	top_level = true
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# the path is bent in the vertex shader: the box the engine would work
	# out from the instances is too small
	custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = _strip_mesh()
	mm.instance_count = MAX_BOLTS
	mm.visible_instance_count = 0
	multimesh = mm


func _ready() -> void:
	global_transform = Transform3D.IDENTITY


## Adds a bolt; `from` / `to` are points or Callables returning points.
## Options: width (core, 0.04 m), halo (0 m: none), jag (bend, 0.04 of its
## length), life (0.25 s), hz (20), bright (1.0), branch (false), delay
## (0 s), lead (0.035 s to draw itself across; 0 at once).
func strike(from: Variant, to: Variant, opts: Dictionary = {}) -> void:
	if _bolts.size() >= MAX_BOLTS:
		return
	_bolts.append({
		"from": from, "to": to,
		"width": float(opts.get("width", 0.04)),
		"halo": float(opts.get("halo", 0.0)),
		"jag": float(opts.get("jag", 0.04)),
		"life": float(opts.get("life", 0.25)),
		"hz": float(opts.get("hz", 20.0)),
		"bright": float(opts.get("bright", 1.0)),
		"branch": bool(opts.get("branch", false)),
		"lead": float(opts.get("lead", 0.035)),
		"born": _clock + float(opts.get("delay", 0.0)),
		"next": -1.0, "seed": 0.0, "struck": 0.0,
	})


func bolt_count() -> int:
	return _bolts.size()


## Every bolt lets go within `after` seconds (fading out), and the node goes
## when they have.
func release(after: float) -> void:
	keep = false
	for b: Dictionary in _bolts:
		var age := _clock - float(b["born"])
		b["life"] = minf(float(b["life"]), maxf(age, 0.0) + after)


func _process(delta: float) -> void:
	_clock += delta
	var mm := multimesh
	var shown := 0
	var i := 0
	while i < _bolts.size():
		var b: Dictionary = _bolts[i]
		var age := _clock - float(b["born"])
		if age > float(b["life"]):
			_bolts.remove_at(i)
			continue
		i += 1
		if age < 0.0:
			continue
		var a: Vector3 = _point(b["from"])
		var z: Vector3 = _point(b["to"])
		var span := z - a
		var length := span.length()
		if length < 0.01:
			continue
		if _clock >= float(b["next"]):
			b["seed"] = float(randi() % 60000)
			b["struck"] = _clock
			b["next"] = _clock + randf_range(0.7, 1.3) / maxf(1.0, float(b["hz"]))
		# each strike flashes and settles; the bolt fades out at its end, its
		# core thinning and cooling as it goes
		var since := _clock - float(b["struck"])
		var flash := 0.7 + 0.55 * exp(-since * 32.0)
		var fade := 1.0 - smoothstep(float(b["life"]) * 0.55, float(b["life"]), age)
		var lead := float(b["lead"])
		var drawn := 1.0 if lead <= 0.0 else clampf(age / lead, 0.0, 1.0)
		var dir := span / length
		var side := dir.cross(Vector3.UP)
		if side.length_squared() < 0.0001:
			side = dir.cross(Vector3.RIGHT)
		side = side.normalized()
		var up := side.cross(dir).normalized()
		var jag := float(b["jag"]) * length
		mm.set_instance_transform(shown, Transform3D(Basis(span, side * jag, up * jag), a))
		mm.set_instance_color(shown, Color(sqrt(fade), 0.0, 0.0, float(b["bright"]) * flash * fade))
		var core := float(b["width"]) * 0.5 / (BAKED_HALF * length) * (0.4 + 0.6 * fade)
		mm.set_instance_custom_data(shown, Color(float(b["seed"]), clampf(core, 0.15, 6.0), float(b["halo"]),
			drawn + (2.0 if b["branch"] else 0.0)))
		shown += 1
	mm.visible_instance_count = shown
	if _bolts.is_empty() and not keep:
		queue_free()


static func _point(p: Variant) -> Vector3:
	if p is Callable:
		return (p as Callable).call()
	return p


## A strip along +X from 0 to 1, two vertices across (UV.y 0 / 1).
static func _strip_mesh() -> ArrayMesh:
	if _strip != null:
		return _strip
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colours := PackedColorArray()
	var index := PackedInt32Array()
	for k in SEGMENTS + 1:
		var t := float(k) / float(SEGMENTS)
		for s in 2:
			verts.append(Vector3(t, 0.0, 0.0))
			uvs.append(Vector2(t, float(s)))
			colours.append(Color.WHITE)
		if k < SEGMENTS:
			var b := k * 2
			index.append_array([b, b + 1, b + 2, b + 1, b + 3, b + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = index
	_strip = ArrayMesh.new()
	_strip.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _strip


static func _material(colour: Color) -> ShaderMaterial:
	var key := colour.to_html()
	if _materials.has(key):
		return _materials[key]
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter("atlas", SpellEffect.asset(ATLAS))
	material.set_shader_parameter("glow_colour", colour)
	_materials[key] = material
	return material
