extends Node3D

## The Morhal Well's souls and Choir on the client, from the run's views
## (MapDungeon hands each "state" to the map view's on_run_state):
##
##   cells     a soul cell the server opened lifts its grate into the wall
##             and lets its soul out (a wisp rising out of the shaft); while
##             the player stands at a closed one a ring on the floor fills
##             for the time the server takes, with a line saying what it is
##   followers the souls following the player (the effects list's soul1..3)
##             turn round them, a pale glow trailing mist; one turns round
##             any other player the server marks STATUS_SOULS; when one of
##             the player's spends itself (a kiss taken, the Gaze veiled, a
##             voice held) it bursts
##   the Choir a pale column of light over every singer still standing, and
##             while the window runs the seconds left at the top of the screen
##
## Presentation only: what opens, who a soul follows and how long the window
## runs are the server's.

const Dressing := preload("res://maps/dng_morhal_well/well_dressing.gd")
const RING := preload("res://assets/shaders/progress_ring.gdshader")
const SHAFT := preload("res://assets/shaders/dais_shaft.gdshader")
const SOUL := Color(0.66, 0.84, 1.0)
const STATUS_SOULS := 1024
## The server's: how long a player stands at a cell, and how near.
const OPEN_S := 3.0
const REACH := 1.8
const PROMPT_NEAR := 4.5

var session: Node
var game: Node
## The map view (its `soul_cells`).
var view: Node3D
var opened: Dictionary = {}
var choir: Dictionary = {}
## For the checks: what was last drawn.
var drawn: Dictionary = {}
var _stand := 0.0
var _stand_cell := -1
var _own_souls := 0
var _followers: Dictionary = {}   # key -> Array of Node3D
var _ring: MeshInstance3D
var _ring_mat: ShaderMaterial
var _prompt: Label
var _choir_label: Label
var _columns: Dictionary = {}     # singer id -> MeshInstance3D
var _t := 0.0

func setup(session_: Node, game_: Node, view_: Node3D) -> void:
	session = session_
	game = game_
	view = view_
	top_level = true
	global_transform = Transform3D.IDENTITY
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_prompt = _label(layer, 19, -240.0)
	_choir_label = Label.new()
	_choir_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_choir_label.add_theme_font_size_override("font_size", 26)
	_choir_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_choir_label.add_theme_constant_override("outline_size", 7)
	_choir_label.anchor_right = 1.0
	_choir_label.offset_top = 176.0
	_choir_label.offset_bottom = 214.0
	_choir_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_choir_label.visible = false
	layer.add_child(_choir_label)
	var qm := QuadMesh.new()
	qm.size = Vector2(1.6, 1.6)
	qm.orientation = PlaneMesh.FACE_Y
	_ring_mat = ShaderMaterial.new()
	_ring_mat.shader = RING
	qm.material = _ring_mat
	_ring = MeshInstance3D.new()
	_ring.mesh = qm
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.visible = false
	add_child(_ring)

func _label(layer: CanvasLayer, size: int, top: float) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(0.86, 0.93, 1.0))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	l.add_theme_constant_override("outline_size", 6)
	l.anchor_top = 1.0
	l.anchor_right = 1.0
	l.anchor_bottom = 1.0
	l.offset_top = top
	l.offset_bottom = top + 30.0
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.visible = false
	layer.add_child(l)
	return l

## The run's view (every "state").
func on_run_state(v: Dictionary) -> void:
	var first := opened.is_empty() and drawn.is_empty()
	for c in v.get("cells", []):
		var k := int(c)
		if not opened.has(k):
			opened[k] = true
			_open(k, not first)
	var ch: Variant = v.get("choir")
	choir = ch if ch is Dictionary else {}
	drawn["souls_freed"] = int(v.get("souls", 0))
	drawn["cells_open"] = opened.size()

func _cells() -> Array:
	var c: Variant = view.get("soul_cells") if view != null else null
	return c if c is Array else []

## Cell `k` opens: its grate rises into the wall, its soul leaves the cell.
func _open(k: int, animate: bool) -> void:
	var cells := _cells()
	if k >= cells.size() or not (cells[k] is Dictionary):
		return
	var cell: Dictionary = cells[k]
	var grate := cell.get("grate") as Node3D
	var held := cell.get("soul") as Node3D
	if not animate:
		if grate != null:
			grate.position.y = 2.6
		if held != null:
			held.visible = false
		return
	if grate != null:
		var tw := grate.create_tween()
		tw.tween_property(grate, "position:y", 2.6, 1.1).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	if held != null:
		# out of the cell to the gallery, then up and gone
		var out: Vector3 = (cell["at"] as Vector3) + Vector3(0, 0.4, 0) - (cell["inside"] as Vector3)
		var tw2 := held.create_tween()
		tw2.tween_property(held, "position", out, 0.9).set_trans(Tween.TRANS_SINE)
		tw2.tween_property(held, "position", out + Vector3(0, 3.0, 0), 1.2).set_ease(Tween.EASE_IN)
		tw2.tween_callback(held.hide)
	var audio := get_node_or_null("/root/AudioManager")
	if audio != null:
		audio.call("play_sound_at", "amb_magic_chime", view.global_transform * (cell["at"] as Vector3), null, false)

func _process(delta: float) -> void:
	if session == null or not is_instance_valid(session):
		return
	_t += delta
	_sync_followers(delta)
	_sync_prompt(delta)
	_sync_choir()

# ------------------------------------------------------------------ followers

func _own_soul_count() -> int:
	var n := 0
	for e: Dictionary in session.effects():
		if String(e.get("kind", "")).begins_with("soul"):
			n += 1
	return n

func _sync_followers(delta: float) -> void:
	var me: Vector3 = session.own_position()
	var n := _own_soul_count()
	if n < _own_souls:
		_burst(me + Vector3(0, 1.3, 0))
	_own_souls = n
	drawn["own_souls"] = n
	_follow("own", me, n, delta)
	var seen := {"own": true}
	var heroes: Variant = game.get("heroes") if game != null else null
	if heroes is Dictionary:
		for id in heroes:
			var h = heroes[id]
			if not (h is Node3D) or not is_instance_valid(h):
				continue
			var key := "h%s" % id
			seen[key] = true
			var with := int((h as Node).get("status")) & STATUS_SOULS != 0
			_follow(key, (h as Node3D).global_position, 1 if with else 0, delta)
	for key in _followers.keys():
		if not seen.has(key):
			for node: Node3D in _followers[key]:
				node.queue_free()
			_followers.erase(key)

## `count` souls turning round a body at `at`.
func _follow(key: String, at: Vector3, count: int, _delta: float) -> void:
	var list: Array = _followers.get(key, [])
	while list.size() < count:
		list.append(_make_follower())
	while list.size() > count:
		(list.pop_back() as Node3D).queue_free()
	_followers[key] = list
	for k in list.size():
		var a := _t * 1.1 + TAU * float(k) / maxf(list.size(), 1.0)
		var bob := sin(_t * 1.7 + k) * 0.12
		(list[k] as Node3D).global_position = at + Vector3(cos(a) * 0.85, 1.45 + bob, sin(a) * 0.85)

func _make_follower() -> Node3D:
	var node := Node3D.new()
	add_child(node)
	var glow := Sprite3D.new()
	glow.texture = load(Dressing.GLOW)
	glow.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	glow.shaded = false
	glow.modulate = Color(SOUL.r, SOUL.g, SOUL.b, 0.6)
	glow.pixel_size = 0.0016
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(glow)
	var core := Sprite3D.new()
	core.texture = glow.texture
	core.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	core.shaded = false
	core.modulate = Color(0.92, 0.97, 1.0, 0.95)
	core.pixel_size = 0.0005
	node.add_child(core)
	var wisp := CPUParticles3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(0.5, 0.5)
	quad.material = Dressing._smoke_mat()
	wisp.mesh = quad
	wisp.amount = 8
	wisp.lifetime = 1.2
	wisp.local_coords = false
	wisp.gravity = Vector3(0, 0.15, 0)
	wisp.initial_velocity_min = 0.0
	wisp.initial_velocity_max = 0.05
	wisp.angle_min = -180.0
	wisp.angle_max = 180.0
	wisp.scale_amount_min = 0.5
	wisp.scale_amount_max = 0.9
	wisp.color = Color(SOUL.r, SOUL.g, SOUL.b, 1.0)
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.25, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.35), Color(1, 1, 1, 0.0)])
	wisp.color_ramp = fade
	wisp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(wisp)
	return node

## A soul spends itself: a pale flash opening round the body.
func _burst(at: Vector3) -> void:
	var flash := Sprite3D.new()
	flash.texture = load(Dressing.GLOW)
	flash.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	flash.shaded = false
	flash.modulate = Color(SOUL.r, SOUL.g, SOUL.b, 0.9)
	flash.pixel_size = 0.002
	add_child(flash)
	flash.global_position = at
	var tw := flash.create_tween()
	tw.set_parallel(true)
	tw.tween_property(flash, "pixel_size", 0.012, 0.55).set_ease(Tween.EASE_OUT)
	tw.tween_property(flash, "modulate:a", 0.0, 0.55)
	tw.chain().tween_callback(flash.queue_free)
	var audio := get_node_or_null("/root/AudioManager")
	if audio != null:
		audio.call("play_sound_at", "spell_ward_shield_impact", at, null, false)
	drawn["bursts"] = int(drawn.get("bursts", 0)) + 1

# ------------------------------------------------------------------ prompt

## Near a closed soul cell: what it wants; at it, the ring fills.
func _sync_prompt(delta: float) -> void:
	var me: Vector3 = session.own_position()
	var cells := _cells()
	var best := -1
	var best_d := PROMPT_NEAR
	for k in cells.size():
		if opened.has(k) or not (cells[k] is Dictionary):
			continue
		var at: Vector3 = view.global_transform * (cells[k]["at"] as Vector3)
		if absf(me.y - at.y) > 2.0:
			continue
		var d := Vector2(me.x - at.x, me.z - at.z).length()
		if d < best_d:
			best_d = d
			best = k
	if best < 0:
		_stand = 0.0
		_ring.visible = false
		_prompt.visible = false
		return
	var spot: Vector3 = view.global_transform * (cells[best]["at"] as Vector3)
	_ring.visible = true
	_ring.global_position = spot + Vector3(0, 0.06, 0)
	if best_d <= REACH:
		if _stand_cell != best:
			_stand = 0.0
		_stand_cell = best
		_stand += delta
		_ring_mat.set_shader_parameter("fill", clampf(_stand / OPEN_S, 0.0, 1.0))
		_prompt.text = tr("Freeing the soul...")
	else:
		_stand = 0.0
		_ring_mat.set_shader_parameter("fill", 0.0)
		_prompt.text = tr("Stand at the cell to free the soul inside.")
	_prompt.visible = true
	drawn["prompt"] = _prompt.text

# ------------------------------------------------------------------ the Choir

func _sync_choir() -> void:
	var singers: Array = choir.get("singers", [])
	var beasts: Variant = game.get("beasts") if game != null else null
	var standing := {}
	for id in singers:
		var b: Variant = (beasts as Dictionary).get(int(id)) if beasts is Dictionary else null
		if b == null or not is_instance_valid(b) or bool((b as Node).get("is_dead")):
			continue
		standing[int(id)] = b
	for id in _columns.keys():
		if not standing.has(id):
			(_columns[id] as Node3D).queue_free()
			_columns.erase(id)
	for id in standing:
		if not _columns.has(id):
			_columns[id] = _make_column()
		(_columns[id] as Node3D).global_position = (standing[id] as Node3D).global_position
	drawn["singers_standing"] = standing.size()
	var end := int(choir.get("window_end", 0))
	var now := float(session.call("server_tick"))
	if end > 0 and now > 0.0:
		var left := maxf((float(end) - now) / 30.0, 0.0)
		_choir_label.text = tr("The Choir: %d s") % ceili(left)
		_choir_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.4) if left < 6.0 else Color(0.8, 0.9, 1.0))
		_choir_label.visible = true
		drawn["choir_left"] = left
	else:
		_choir_label.visible = false

## A pale column of light rising off a singer as it sings.
func _make_column() -> Node3D:
	var cm := CylinderMesh.new()
	cm.top_radius = 1.6
	cm.bottom_radius = 0.55
	cm.height = 9.0
	cm.cap_top = false
	cm.cap_bottom = false
	cm.radial_segments = 20
	var m := ShaderMaterial.new()
	m.shader = SHAFT
	m.set_shader_parameter("noise", load(Dressing.CLOUD))
	m.set_shader_parameter("tint", Color(0.7, 0.85, 1.0))
	m.set_shader_parameter("strength", 0.16)
	cm.material = m
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var node := Node3D.new()
	add_child(node)
	node.add_child(mi)
	# upside down: brightest at the singer, fading up into the dark
	mi.rotation.x = PI
	mi.position.y = 4.5
	return node
