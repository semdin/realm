extends Node3D
class_name BossDress

## A dungeon boss's own dressing over its species' boss body
## (spawn_tables.json boss_overrides `dress`), what tells it from any other
## lord of its kind. Read from the creature's skeleton every frame:
##
##   turnkey      the Morhal Well's gaoler: a chain from each forearm
##                trailing on the floor behind him (the right one ends in
##                the hook he throws), a great ring of keys at his hip
##   well_warden  the Morhal Well's Warden: a crown of taken souls turning
##                over his hood, a cold light along his rags' edges

const IRON := Color(0.19, 0.17, 0.16)
const SOUL := Color(0.66, 0.84, 1.0)
const GLOW := "res://assets/vfx/tex/soft_glow_512.png"
const RIM := preload("res://assets/shaders/pallid_rim.gdshader")
const CROWN := 6

var kind := ""
var view: Node3D
var skeleton: Skeleton3D
var _bones := {}
var _chains: Array = []
var _keys: Node3D
var _hook: Node3D
var _iron: StandardMaterial3D
var _crown: Array = []
var _t := 0.0

## Dresses `view` (a CreatureView) as `what`; nothing for an unknown dress
## or a body without the bones it hangs on.
static func apply(creature: Node3D, model: Node3D, what: String) -> void:
	if DisplayServer.get_name() == "headless" or what == "":
		return
	var found := model.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return
	var old := creature.get_node_or_null("BossDress")
	if old != null:
		old.queue_free()
	var d := BossDress.new()
	d.name = "BossDress"
	d.kind = what
	d.view = creature
	d.skeleton = found[0] as Skeleton3D
	creature.add_child(d)
	d._build()

func _build() -> void:
	for b in ["Body", "Chest", "Head", "UpperArm.L", "ForeArm.L", "UpperArm.R", "ForeArm.R"]:
		_bones[b] = skeleton.find_bone(b)
	_iron = StandardMaterial3D.new()
	_iron.albedo_color = IRON
	_iron.metallic = 0.75
	_iron.roughness = 0.42
	match kind:
		"turnkey":
			for side in ["L", "R"]:
				_chains.append([side, ChainLine.make(self, 0.16, 64)])
			_keys = _key_ring()
			_hook = ChainLine.hook(self)
		"well_warden":
			_rim()
			for k in CROWN:
				_crown.append(_soul_light(k))
	HeroAppearance.set_character_layer(self)

func _process(_delta: float) -> void:
	if skeleton == null or not is_instance_valid(skeleton) or not view.visible:
		return
	_t += _delta
	match kind:
		"turnkey":
			_lay_turnkey()
		"well_warden":
			_lay_crown()

func _bone(name: String) -> Vector3:
	var i := int(_bones.get(name, -1))
	if i < 0:
		return view.global_position + Vector3.UP * 2.0
	return skeleton.global_transform * skeleton.get_bone_global_pose(i).origin

## Where a forearm ends (the pallid rig has no hands): its head plus its
## length along its own axis.
func _hand(side: String) -> Vector3:
	var fi := int(_bones.get("ForeArm." + side, -1))
	if fi < 0:
		return view.global_position + Vector3.UP * 2.0
	var fore := skeleton.global_transform * skeleton.get_bone_global_pose(fi)
	var upper := _bone("UpperArm." + side)
	var length := upper.distance_to(fore.origin)
	return fore.origin + fore.basis.y.normalized() * length * 0.95

func _lay_turnkey() -> void:
	var basis := view.global_transform.basis.orthonormalized()
	# yaw 0 looks along -Z
	var ahead := -basis.z
	var right := basis.x
	var feet := view.global_position.y + 0.04
	var size := (skeleton.global_transform.basis.get_scale().y)
	for c: Array in _chains:
		var side := String(c[0])
		var hand := _hand(side)
		var out := right * (1.0 if side == "R" else -1.0)
		var rest := Vector3(hand.x, feet, hand.z) + out * 0.35 * size - ahead * 0.9 * size
		var tail := rest - ahead * 0.8 * size + out * 0.15 * size
		var pts := ChainLine.sag(hand, rest, 0.18 * size, 10)
		pts.append(tail)
		(c[1] as ChainLine).lay(pts)
		if side == "R" and _hook != null:
			_hook.global_position = tail
			_hook.global_transform.basis = Basis(Vector3.UP, atan2(-ahead.x, -ahead.z)).scaled(Vector3.ONE * size)
	if _keys != null:
		var hip := _bone("Body")
		_keys.global_position = hip + right * 0.42 * size - Vector3.UP * 0.25 * size
		_keys.global_transform.basis = Basis(Vector3.UP, atan2(right.x, right.z)).scaled(Vector3.ONE * size)

## A great iron ring with seven long keys hanging off it.
func _key_ring() -> Node3D:
	var root := Node3D.new()
	root.name = "Keys"
	root.top_level = true
	add_child(root)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.17
	tm.outer_radius = 0.2
	tm.rings = 18
	tm.ring_segments = 5
	tm.material = _iron
	ring.mesh = tm
	ring.rotation.x = PI * 0.5
	root.add_child(ring)
	var rng := RandomNumberGenerator.new()
	rng.seed = 13
	for k in 7:
		var a := lerpf(-0.9, 0.9, float(k) / 6.0) + PI
		var key := _key(0.26 + rng.randf() * 0.12)
		key.position = Vector3(sin(a) * 0.185, cos(a) * 0.185, 0.0)
		key.rotation = Vector3(rng.randf_range(-0.25, 0.25), 0.0, a + PI + rng.randf_range(-0.15, 0.15))
		root.add_child(key)
	return root

## One key, its bow at the node, its shaft hanging along -y.
func _key(length: float) -> Node3D:
	var key := Node3D.new()
	var bow := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.025
	tm.outer_radius = 0.05
	tm.rings = 10
	tm.ring_segments = 4
	tm.material = _iron
	bow.mesh = tm
	bow.rotation.x = PI * 0.5
	bow.position = Vector3(0, -0.05, 0)
	key.add_child(bow)
	var shaft := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.014
	cm.bottom_radius = 0.014
	cm.height = length
	cm.radial_segments = 5
	cm.rings = 1
	cm.material = _iron
	shaft.mesh = cm
	shaft.position = Vector3(0, -0.1 - length * 0.5, 0)
	key.add_child(shaft)
	for b in 2:
		var bit := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.07 - b * 0.02, 0.03, 0.014)
		bm.material = _iron
		bit.mesh = bm
		bit.position = Vector3(0.035 - b * 0.01, -0.1 - length + 0.03 + b * 0.045, 0)
		key.add_child(bit)
	return key

## A cold light along the body's edges (an overlay on every mesh of it).
func _rim() -> void:
	var m := ShaderMaterial.new()
	m.shader = RIM
	m.set_shader_parameter("tint", SOUL)
	for found in view.find_children("*", "MeshInstance3D", true, false):
		var mi := found as MeshInstance3D
		if mi.get_parent() == self or mi.is_ancestor_of(self):
			continue
		mi.material_overlay = m

## One taken soul of his crown: a soft pale light with a bright core.
func _soul_light(k: int) -> Node3D:
	var node := Node3D.new()
	node.name = "Soul%d" % k
	node.top_level = true
	add_child(node)
	var glow := Sprite3D.new()
	glow.texture = load(GLOW)
	glow.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	glow.shaded = false
	glow.modulate = Color(SOUL.r, SOUL.g, SOUL.b, 0.55)
	glow.pixel_size = 0.0022
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(glow)
	var core := Sprite3D.new()
	core.texture = glow.texture
	core.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	core.shaded = false
	core.modulate = Color(0.92, 0.97, 1.0, 0.9)
	core.pixel_size = 0.0006
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(core)
	return node

func _lay_crown() -> void:
	var size := skeleton.global_transform.basis.get_scale().y
	var head := _bone("Head") + Vector3.UP * 0.75 * size
	for k in _crown.size():
		var a := _t * 0.7 + TAU * float(k) / float(_crown.size())
		var bob := sin(_t * 1.9 + k * 1.3) * 0.12 * size
		(_crown[k] as Node3D).global_position = head + Vector3(cos(a), 0.0, sin(a)) * 0.62 * size + Vector3.UP * bob
