extends Node3D

## The Morhal Well's machinery, drawn from the server's schedule every frame
## (RealmSession.lifts / gaze, at the tick the player's own body is drawn):
##
##   cages      an iron cage on four chains, hung from a pulley under the
##              gallery above its upper dock; its barred door drops while it
##              rides and lifts when it docks; a barred gate closes each
##              parapet gap the cage is not docked at; its counterweight (a
##              strapped stone on a gallows by the upper dock) swings into
##              the cage when someone stands at it, rides with it and goes
##              back on its hook once the cage is above and empty again
##   the Gaze   a tall iron lantern on a chain from the vault, a pale light
##              in it; its beam (gaze_beam.gdshader) turns over one gallery at
##              a time with a cold spot light that throws the pillars'
##              shadows (where to hide), dust drifting through it; it flares
##              when its light falls on someone
##
## Lives in world space (top_level): the session's positions are the copy's.
## A prompt says what the counterweight wants while the player is near it.

const Layout := preload("res://maps/dng_morhal_well/well_layout.gd")
const BEAM_SHADER := preload("res://assets/shaders/gaze_beam.gdshader")
const EYE_SHADER := preload("res://assets/shaders/gaze_eye.gdshader")
const CLOUD := "res://assets/vfx/tex/cloud_noise_512.png"
const NOISE := "res://assets/vfx/tex/noise_erosion_512.png"
const GLOW := "res://assets/vfx/tex/soft_glow_512.png"
const GAZE_COLOR := Color(0.74, 0.88, 1.0)
const LANTERN_WARM := Color(1.0, 0.7, 0.42)
## Chain links (one link's pitch) and the most a chain shows.
const LINK := 0.16
const MAX_LINKS := 420
## The cage's bars: spacing and girth.
const BAR_STEP := 0.2
const BAR_R := 0.022
const WALL_H := 2.7
## The cage's roof ring the four chains meet at, over its floor.
const HANG := 4.0
## The counterweight's swing into the cage, seconds.
const SWING_S := 1.2
## How near the hook the prompt shows; standing at it (the server's reach).
const PROMPT_NEAR := 5.0
const PUSH_REACH := 1.8
const STATUS_MARKED := 512

var session: Node
## The player's body node (main.gd's), for the prompt.
var game: Node
var _iron: StandardMaterial3D
var _wood: Material
var _stone: Material
var _cages: Dictionary = {}
var _gaze: Node3D
var _beam: MeshInstance3D
var _beam_mat: ShaderMaterial
var _spot: SpotLight3D
var _eye_light: OmniLight3D
var _gaze_chain: MultiMeshInstance3D
var _core_mat: ShaderMaterial
var _pane_mat: StandardMaterial3D
var _flare := 0.0
var _prompt: Label
## For the checks: the cages' last drawn state, and the Gaze's.
var drawn: Dictionary = {}

func setup(session_: Node, game_: Node, iron: StandardMaterial3D, wood: Material, stone: Material) -> void:
	session = session_
	game = game_
	_iron = iron
	_wood = wood
	_stone = stone
	top_level = true
	global_transform = Transform3D.IDENTITY
	_build_prompt()

func _process(delta: float) -> void:
	if session == null or not is_instance_valid(session):
		return
	var lifts: Array = session.lifts()
	for l: Dictionary in lifts:
		_sync_cage(l)
	var g: Dictionary = session.gaze()
	if not g.is_empty():
		_sync_gaze(g, delta)
	_sync_prompt(lifts)

# ------------------------------------------------------------------ cages

func _sync_cage(l: Dictionary) -> void:
	var id := String(l.get("id", ""))
	if not _cages.has(id):
		_cages[id] = _make_cage(l)
	var c: Dictionary = _cages[id]
	var floor_at: Vector3 = l["floor"]
	var yaw := float(l["yaw"])
	var root := c["root"] as Node3D
	root.global_transform = Transform3D(Basis(Vector3.UP, yaw), floor_at)
	var docked := int(l.get("docked", 0))
	var floors: Vector2 = l["floors"]
	# the door: down while it rides, up a moment after it docks
	var door := c["door"] as Node3D
	var want := 0.0 if docked < 0 else 2.55
	door.position.y = move_toward(door.position.y, want, get_process_delta_time() * (5.0 if want == 0.0 else 2.2))
	# the landing gates: open only where it stands
	for k in 2:
		var gate := (c["gates"] as Array)[k] as Node3D
		var open := 2.1 if docked == k else 0.0
		gate.position.y = move_toward(gate.position.y, open, get_process_delta_time() * (2.0 if open > 0.0 else 4.5))
	# the chain from the pulley down to the cage's roof ring
	var pulley: Vector3 = c["pulley"]
	var length := pulley.y - (floor_at.y + HANG)
	var chain := c["chain"] as MultiMeshInstance3D
	chain.global_position = pulley
	chain.multimesh.visible_instance_count = clampi(int(length / LINK) + 1, 1, MAX_LINKS)
	# the pulley's wheel turns with the ride
	(c["wheel"] as Node3D).rotation.x = -length / 0.32
	# the counterweight: on its hook, swinging over, or in the cage
	var weight := c.get("weight") as Node3D
	if weight != null and l.has("hook"):
		var hook: Vector3 = l["hook"]
		var in_cage := root.global_transform * Vector3(-0.72, 0.5, -0.72)
		var hung: Vector3 = hook + Vector3(0, 0.75, 0)
		var since := float(l.get("weight_at", 1.0e6))
		var on := bool(l.get("weighted", false))
		var u := clampf(since / SWING_S, 0.0, 1.0)
		u = u * u * (3.0 - 2.0 * u)
		var from := hung if on else in_cage
		var to := in_cage if on else hung
		var p := from.lerp(to, u)
		p.y += sin(u * PI) * 1.1
		weight.global_position = p
		weight.rotation.y = yaw + (1.0 - absf(u * 2.0 - 1.0)) * 0.6
		var rope := c["weight_chain"] as MultiMeshInstance3D
		var top: Vector3 = c["gallows_tip"]
		var hanging := not on and u >= 1.0
		rope.visible = hanging
		if hanging:
			rope.global_position = top
			rope.multimesh.visible_instance_count = clampi(int((top.y - p.y - 0.5) / LINK) + 1, 1, 40)
	drawn[String(l["id"])] = {"y": floor_at.y, "docked": docked, "door": door.position.y,
		"weighted": bool(l.get("weighted", false))}

func _make_cage(l: Dictionary) -> Dictionary:
	var half := float(l.get("half", Layout.CAGE_HALF))
	var root := Node3D.new()
	root.name = "Cage_%s" % l["id"]
	add_child(root)
	var e := half + 0.06
	# the floor: boards in an iron frame
	_box(root, Vector3(0, -0.07, 0), Vector3(e * 2.0, 0.12, e * 2.0), _wood)
	for s in [-1.0, 1.0]:
		_box(root, Vector3(0, -0.09, s * e), Vector3(e * 2.0 + 0.1, 0.17, 0.1), _iron)
		_box(root, Vector3(s * e, -0.09, 0), Vector3(0.1, 0.17, e * 2.0 + 0.1), _iron)
	# corner posts, bands round the walls, the roof frame
	for cx in [-1.0, 1.0]:
		for cz in [-1.0, 1.0]:
			_box(root, Vector3(cx * e, WALL_H * 0.5, cz * e), Vector3(0.11, WALL_H + 0.1, 0.11), _iron)
			_strut(root, Vector3(cx * e, WALL_H, cz * e), Vector3(0, HANG, 0), 0.07)
	for y in [1.05, WALL_H]:
		_box(root, Vector3(0, y, -e), Vector3(e * 2.0, 0.07, 0.07), _iron)
		for s in [-1.0, 1.0]:
			_box(root, Vector3(s * e, y, 0), Vector3(0.07, 0.07, e * 2.0), _iron)
	_box(root, Vector3(0, WALL_H, e), Vector3(e * 2.0, 0.07, 0.07), _iron)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.1
	tm.outer_radius = 0.2
	tm.material = _iron
	ring.mesh = tm
	ring.position = Vector3(0, HANG + 0.1, 0)
	root.add_child(ring)
	# bars: the back and the sides
	var bars: Array = []
	var n := int(floor(half * 2.0 / BAR_STEP))
	for k in n:
		var t := -half + BAR_STEP * (float(k) + 0.5) + (half * 2.0 - BAR_STEP * n) * 0.5
		bars.append(Vector3(t, 0, -e))
		bars.append(Vector3(-e, 0, t))
		bars.append(Vector3(e, 0, t))
	root.add_child(_bars(bars, WALL_H))
	# the door: a barred leaf that drops across the front
	var door := Node3D.new()
	door.name = "Door"
	root.add_child(door)
	var leaf: Array = []
	for k in n:
		leaf.append(Vector3(-half + BAR_STEP * (float(k) + 0.5), 0, e + 0.05))
	door.add_child(_bars(leaf, WALL_H - 0.1))
	_box(door, Vector3(0, 0.08, e + 0.05), Vector3(e * 2.0, 0.08, 0.06), _iron)
	_box(door, Vector3(0, 1.3, e + 0.05), Vector3(e * 2.0, 0.06, 0.06), _iron)
	_box(door, Vector3(0, WALL_H - 0.12, e + 0.05), Vector3(e * 2.0, 0.08, 0.06), _iron)
	# a lantern on the back post: the cage reads in the dark of the shaft
	var lamp := Node3D.new()
	lamp.position = Vector3(e - 0.25, 2.25, -e + 0.25)
	root.add_child(lamp)
	_lantern(lamp, 0.16, LANTERN_WARM, 0.9, 7.0)
	# the landing gates across the parapet's gaps (world space, per dock)
	var floors: Vector2 = l["floors"]
	var yaw := float(l["yaw"])
	var center: Vector3 = l["floor"]
	var basis := Basis(Vector3.UP, yaw)
	var gates: Array = []
	for k in 2:
		var h := floors.x if k == 0 else floors.y
		var frame := Node3D.new()
		frame.name = "Landing%d" % k
		add_child(frame)
		frame.global_transform = Transform3D(basis, Vector3(center.x, h, center.z) + basis * Vector3(0, 0, e + 0.3))
		# posts and a lintel the gate rises into
		for s in [-1.0, 1.0]:
			_box(frame, Vector3(s * (e + 0.1), 1.9, 0), Vector3(0.22, 3.8, 0.3), _iron)
		_box(frame, Vector3(0, 3.85, 0), Vector3(e * 2.0 + 0.5, 0.24, 0.34), _iron)
		var gate := Node3D.new()
		frame.add_child(gate)
		var gbars: Array = []
		for j in n:
			gbars.append(Vector3(-half + BAR_STEP * (float(j) + 0.5), 0, 0))
		gate.add_child(_bars(gbars, 1.75))
		for y in [0.08, 0.9, 1.7]:
			_box(gate, Vector3(0, y, 0), Vector3(e * 2.0, 0.07, 0.07), _iron)
		gates.append(gate)
	# the pulley under the gallery above the upper dock, on a beam out of it
	var above := floors.x + Layout.RING_STEP - Layout.FLOOR_T - 0.7
	var pulley := Vector3(center.x, above, center.z)
	var beam_out := basis * Vector3(0, 0, 13.6 - Layout.CAGE_R)
	var beam := Node3D.new()
	add_child(beam)
	_strut(beam, pulley + beam_out + Vector3(0, 0.35, 0), pulley + basis * Vector3(0, 0, -0.5) + Vector3(0, 0.35, 0), 0.24)
	var wheel := MeshInstance3D.new()
	var wm := CylinderMesh.new()
	wm.top_radius = 0.32
	wm.bottom_radius = 0.32
	wm.height = 0.12
	wm.radial_segments = 14
	wm.material = _iron
	wheel.mesh = wm
	var wheel_pivot := Node3D.new()
	beam.add_child(wheel_pivot)
	wheel_pivot.global_transform = Transform3D(basis, pulley)
	wheel.rotation.z = PI * 0.5
	wheel_pivot.add_child(wheel)
	var chain := _chain_mm(MAX_LINKS)
	add_child(chain)
	var out := {"root": root, "door": door, "gates": gates, "pulley": pulley, "chain": chain,
		"wheel": wheel_pivot}
	# the counterweight on its gallows
	if l.has("hook"):
		var hook: Vector3 = l["hook"]
		var outward := Vector3(hook.x, 0, hook.z).normalized()
		var post := hook + outward * 1.0
		_box(self, post + Vector3(0, 1.6, 0), Vector3(0.24, 3.2, 0.24), _wood)
		var tip := hook + Vector3(0, 3.1, 0)
		_strut(self, post + Vector3(0, 3.1, 0), tip - outward * 0.1, 0.18)
		_strut(self, post + Vector3(0, 2.3, 0), post + Vector3(0, 3.05, 0) - outward * 0.7, 0.1)
		var weight := Node3D.new()
		weight.name = "Counterweight"
		add_child(weight)
		_box(weight, Vector3.ZERO, Vector3(0.9, 0.95, 0.8), _stone)
		for y in [-0.28, 0.28]:
			_box(weight, Vector3(0, y, 0), Vector3(0.94, 0.09, 0.84), _iron)
		var eye := MeshInstance3D.new()
		var em := TorusMesh.new()
		em.inner_radius = 0.06
		em.outer_radius = 0.13
		em.material = _iron
		eye.mesh = em
		eye.rotation.x = PI * 0.5
		eye.position = Vector3(0, 0.56, 0)
		weight.add_child(eye)
		out["weight"] = weight
		out["gallows_tip"] = tip
		var rope := _chain_mm(40)
		add_child(rope)
		out["weight_chain"] = rope
	return out

func _box(parent: Node3D, at: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mi.mesh = bm
	mi.position = at
	parent.add_child(mi)
	return mi

## A square bar from `a` to `b` (in `parent`'s space).
func _strut(parent: Node3D, a: Vector3, b: Vector3, thick: float) -> void:
	var length := a.distance_to(b)
	if length < 0.01:
		return
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(thick, thick, length)
	bm.material = _iron
	mi.mesh = bm
	var dir := (b - a) / length
	var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
	mi.transform = Transform3D(Basis.looking_at(dir, up), (a + b) * 0.5)
	parent.add_child(mi)

## Upright round bars standing at `feet`, `height` tall (one multimesh).
func _bars(feet: Array, height: float) -> MultiMeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = BAR_R
	cm.bottom_radius = BAR_R
	cm.height = height
	cm.radial_segments = 6
	cm.rings = 1
	cm.material = _iron
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = cm
	mm.instance_count = feet.size()
	for i in feet.size():
		mm.set_instance_transform(i, Transform3D(Basis(), (feet[i] as Vector3) + Vector3(0, height * 0.5, 0)))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	return mmi

## A chain hanging down from its node's origin: `count` links, shown as many
## as `visible_instance_count` says.
func _chain_mm(count: int) -> MultiMeshInstance3D:
	var tm := TorusMesh.new()
	tm.inner_radius = LINK * 0.3
	tm.outer_radius = LINK * 0.58
	tm.rings = 8
	tm.ring_segments = 5
	tm.material = _iron
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = tm
	mm.instance_count = count
	for k in count:
		# the torus lies flat: stood up along the chain, every other link turned
		var b := Basis(Vector3.RIGHT, PI * 0.5).scaled(Vector3(1.0, 1.0, 1.45))
		if k % 2 == 1:
			b = Basis(Vector3.UP, PI * 0.5) * b
		mm.set_instance_transform(k, Transform3D(b, Vector3(0, -LINK * float(k), 0)))
	mm.visible_instance_count = 1
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mmi

## A small iron lantern with its flame's light.
func _lantern(parent: Node3D, size: float, color: Color, energy: float, reach: float) -> void:
	_box(parent, Vector3(0, size, 0), Vector3(size * 1.4, 0.04, size * 1.4), _iron)
	_box(parent, Vector3(0, -size, 0), Vector3(size * 1.4, 0.04, size * 1.4), _iron)
	for cx in [-1.0, 1.0]:
		for cz in [-1.0, 1.0]:
			_box(parent, Vector3(cx * size * 0.62, 0, cz * size * 0.62), Vector3(0.025, size * 2.0, 0.025), _iron)
	var glow := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = size * 0.45
	sm.height = size * 1.1
	var gm := StandardMaterial3D.new()
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gm.albedo_color = color
	gm.emission_enabled = true
	gm.emission = color
	gm.emission_energy_multiplier = 2.5
	sm.material = gm
	glow.mesh = sm
	parent.add_child(glow)
	var light := OmniLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.omni_range = reach
	light.omni_attenuation = 1.2
	light.shadow_enabled = false
	parent.add_child(light)

# ------------------------------------------------------------------ the Gaze

func _sync_gaze(g: Dictionary, delta: float) -> void:
	if _gaze == null:
		_make_gaze(g)
	var eye: Vector3 = g["eye"]
	var dir: Vector3 = g["dir"]
	_gaze.global_position = eye
	# the lantern turns with its beam
	_gaze.rotation.y = atan2(dir.x, dir.z)
	var aim := Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.98 else Vector3.RIGHT)
	_beam.global_transform = Transform3D(aim * Basis(Vector3.RIGHT, -PI * 0.5), eye + dir * (float(g["reach"]) * 0.5))
	_spot.global_transform = Transform3D(aim, eye + dir * 0.6)
	# the chain from the vault's crown down to the lantern's ring
	var crown := Layout.TOP + Layout.WALL_OVER + 0.6 + _offset_y()
	_gaze_chain.global_position = Vector3(eye.x, crown, eye.z)
	_gaze_chain.multimesh.visible_instance_count = clampi(int((crown - eye.y - 1.35) / (LINK * _gaze_chain.scale.y)), 1, MAX_LINKS)
	# it flares when its light falls on someone
	var lit := _someone_marked()
	_flare = move_toward(_flare, 1.0 if lit else 0.0, delta * (4.0 if lit else 0.8))
	_beam_mat.set_shader_parameter("flare", _flare)
	_spot.light_energy = 2.6 + _flare * 3.0
	_core_mat.set_shader_parameter("flare", _flare)
	_pane_mat.emission_energy_multiplier = 0.5 + _flare * 1.2
	drawn["gaze"] = {"eye": eye, "dir": dir, "flare": _flare}

func _offset_y() -> float:
	var o: Variant = session.call("copy_offset")
	return (o as Vector3).y if o is Vector3 else 0.0

func _someone_marked() -> bool:
	if game == null:
		return false
	var body: Dictionary = session.own_body()
	if int(body.get("status", 0)) & STATUS_MARKED:
		return true
	var heroes: Variant = game.get("heroes")
	if heroes is Dictionary:
		for h in (heroes as Dictionary).values():
			if h is Node and is_instance_valid(h) and int((h as Node).get("status")) & STATUS_MARKED:
				return true
	return false

func _make_gaze(g: Dictionary) -> void:
	_gaze = Node3D.new()
	_gaze.name = "Gaze"
	add_child(_gaze)
	# the lantern: an eight-sided iron frame, a pale fire in it
	var h := 1.5
	var r := 0.62
	for k in 8:
		var a := TAU * float(k) / 8.0
		_box(_gaze, Vector3(sin(a) * r, 0, cos(a) * r), Vector3(0.07, h, 0.07), _iron)
	for y in [-h * 0.5, h * 0.5]:
		var band := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = r + 0.06
		cm.bottom_radius = r + 0.06
		cm.height = 0.1
		cm.radial_segments = 8
		cm.material = _iron
		band.mesh = cm
		band.position.y = y
		_gaze.add_child(band)
	var hood := MeshInstance3D.new()
	var hm := CylinderMesh.new()
	hm.top_radius = 0.12
	hm.bottom_radius = r + 0.12
	hm.height = 0.55
	hm.radial_segments = 8
	hm.material = _iron
	hood.mesh = hm
	hood.position.y = h * 0.5 + 0.3
	_gaze.add_child(hood)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.09
	tm.outer_radius = 0.2
	tm.material = _iron
	ring.mesh = tm
	ring.rotation.x = PI * 0.5
	ring.position.y = h * 0.5 + 0.68
	_gaze.add_child(ring)
	# the eye in it, looking down the beam
	var core := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.42
	sm.height = 0.84
	sm.radial_segments = 24
	sm.rings = 12
	_core_mat = ShaderMaterial.new()
	_core_mat.shader = EYE_SHADER
	_core_mat.set_shader_parameter("noise", load(CLOUD))
	sm.material = _core_mat
	# frosted panes between the bars, lit from within
	_pane_mat = StandardMaterial3D.new()
	_pane_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_pane_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_pane_mat.albedo_color = Color(GAZE_COLOR.r, GAZE_COLOR.g, GAZE_COLOR.b, 0.1)
	_pane_mat.emission_enabled = true
	_pane_mat.emission = GAZE_COLOR
	_pane_mat.emission_energy_multiplier = 0.5
	_pane_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_pane_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	for k in 8:
		var a := TAU * (float(k) + 0.5) / 8.0
		var pane := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(2.0 * r * sin(PI / 8.0) - 0.04, h - 0.12)
		qm.material = _pane_mat
		pane.mesh = qm
		pane.position = Vector3(sin(a) * r * cos(PI / 8.0), 0, cos(a) * r * cos(PI / 8.0))
		pane.rotation.y = a
		pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_gaze.add_child(pane)
	core.mesh = sm
	_gaze.add_child(core)
	var halo := Sprite3D.new()
	halo.texture = load(GLOW)
	halo.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	halo.modulate = Color(GAZE_COLOR.r, GAZE_COLOR.g, GAZE_COLOR.b, 0.32)
	halo.pixel_size = 0.0085
	halo.shaded = false
	halo.no_depth_test = false
	halo.render_priority = 1
	_gaze.add_child(halo)
	_eye_light = OmniLight3D.new()
	_eye_light.light_color = GAZE_COLOR
	_eye_light.light_energy = 1.6
	_eye_light.omni_range = 14.0
	_eye_light.shadow_enabled = false
	_gaze.add_child(_eye_light)
	# the beam: an open cone down its reach
	var reach := float(g["reach"])
	var half := float(g["half_angle"])
	var cone := CylinderMesh.new()
	cone.top_radius = 0.35
	cone.bottom_radius = tan(half) * reach
	cone.height = reach
	cone.radial_segments = 32
	cone.rings = 6
	cone.cap_top = false
	cone.cap_bottom = false
	_beam_mat = ShaderMaterial.new()
	_beam_mat.shader = BEAM_SHADER
	_beam_mat.set_shader_parameter("noise", load(NOISE))
	_beam_mat.set_shader_parameter("tint", GAZE_COLOR)
	cone.material = _beam_mat
	_beam = MeshInstance3D.new()
	_beam.name = "Beam"
	_beam.mesh = cone
	_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_beam)
	# its light: throws the pillars' shadows over the gallery
	_spot = SpotLight3D.new()
	_spot.light_color = GAZE_COLOR
	_spot.light_energy = 2.6
	_spot.spot_range = reach + 3.0
	_spot.spot_angle = rad_to_deg(half) + 2.0
	_spot.spot_angle_attenuation = 0.6
	_spot.spot_attenuation = 0.7
	_spot.shadow_enabled = true
	_spot.shadow_bias = 0.06
	_spot.light_specular = 0.4
	add_child(_spot)
	_gaze_chain = _chain_mm(MAX_LINKS)
	_gaze_chain.scale = Vector3.ONE * 1.6
	add_child(_gaze_chain)

# ------------------------------------------------------------------ prompt

func _build_prompt() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_prompt = Label.new()
	_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt.add_theme_font_size_override("font_size", 19)
	_prompt.add_theme_color_override("font_color", Color(0.9, 0.95, 1.0))
	_prompt.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_prompt.add_theme_constant_override("outline_size", 6)
	_prompt.anchor_top = 1.0
	_prompt.anchor_right = 1.0
	_prompt.anchor_bottom = 1.0
	_prompt.offset_top = -204.0
	_prompt.offset_bottom = -174.0
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.visible = false
	layer.add_child(_prompt)

## Near a counterweight on its hook with the cage docked above: what it
## wants; in reach: that it is moving.
func _sync_prompt(lifts: Array) -> void:
	var me: Vector3 = session.own_position()
	var text := ""
	for l: Dictionary in lifts:
		if not l.has("hook") or bool(l.get("weighted", false)) or int(l.get("docked", -1)) != 0:
			continue
		var hook: Vector3 = l["hook"]
		if absf(me.y - hook.y) > 2.5:
			continue
		var d := Vector2(me.x - hook.x, me.z - hook.z).length()
		if d <= PUSH_REACH:
			text = tr("The counterweight swings toward the cage...")
		elif d <= PROMPT_NEAR:
			text = tr("Stand by the counterweight to swing it into the cage (one rider and the stone are weight enough).")
	_prompt.text = text
	_prompt.visible = text != ""
