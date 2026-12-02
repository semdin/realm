extends Node3D

## The Morhal Well's floor under its Warden and the mirror beneath it, as the
## run view's `mirror` and the copy's gate `floor` say (dungeons.json
## morhal_well `mirror`). Presentation only; the server decides it all.
##
##   feeding    while he feeds, pale streams leave the cells still shut and
##              pour down the shaft into him
##   cracking   before the floor gives way, cold light opens in cracks from
##              the pool outward
##   giving way the floor (the map's `bottom`: slabs, pool, candles, braziers)
##              breaks into slabs that fall and sink through the mirror, and
##              under the glass the well shows upside down (its stone again,
##              flipped about the mirror, fading into the mist below)
##   rising     the souls the party freed rise out of the glass, circle him
##              and strike in turn

const Layout := preload("res://maps/dng_morhal_well/well_layout.gd")
const Dressing := preload("res://maps/dng_morhal_well/well_dressing.gd")
const GLASS := preload("res://assets/shaders/mirror_glass.gdshader")
const CRACKS := preload("res://assets/shaders/floor_cracks.gdshader")
const SOUL := Color(0.66, 0.84, 1.0)
const SLABS := 38
## Slabs fall at this, and sink through the glass at most this fast.
const FALL_G := 16.0
const SINK := 1.1

var session: Node
var game: Node
var view: Node3D
## The run view's `mirror` (empty: no Warden yet).
var state: Dictionary = {}
var opened: Array = []
## What a check reads.
var drawn: Dictionary = {}
var _open := false
var _glass: MeshInstance3D
var _glass_mat: ShaderMaterial
var _cracks: MeshInstance3D
var _cracks_mat: ShaderMaterial
var _reflection: Node3D
var _debris: Array = []
var _ripples: Array = []
var _risen: Array = []
var _rise_age := 0.0
var _strikes := 0
var _marks: Array = []
var _rumbled := false
var _t := 0.0
## The well's fog before the mirror thinned it (height density, density).
var _fog_before := Vector2(-1, -1)

func setup(session_: Node, game_: Node, view_: Node3D) -> void:
	session = session_
	game = game_
	build(view_)
	var combat: Variant = game.get("combat")
	if combat != null and (combat as Object).has_signal("telegraphed"):
		(combat as Object).connect("telegraphed", _on_telegraph)

## The glass, the cracks and the cells' marks over `view_` (no session: a
## look at it alone).
func build(view_: Node3D) -> void:
	view = view_
	var noise: Texture2D = load(Dressing.CLOUD)
	var span := 2.0 * Layout.R_WALL
	_glass_mat = ShaderMaterial.new()
	_glass_mat.shader = GLASS
	_glass_mat.set_shader_parameter("noise", noise)
	_glass_mat.set_shader_parameter("radius", Layout.R_WALL)
	_glass = _disc("MirrorGlass", _glass_mat, span, Layout.mirror_y() + 0.015)
	_cracks_mat = ShaderMaterial.new()
	_cracks_mat.shader = CRACKS
	_cracks_mat.set_shader_parameter("noise", noise)
	_cracks_mat.set_shader_parameter("radius", Layout.R_WALL)
	_cracks = _disc("FloorCracks", _cracks_mat, span, Layout.bottom_y() + 0.03)
	# where the cells are, for the streams he feeds on
	for spot: Vector3 in Dressing.soul_spots():
		var m := Node3D.new()
		m.name = "CellMark"
		add_child(m)
		m.position = spot
		_marks.append(m)

func _disc(node_name: String, material: ShaderMaterial, span: float, y: float) -> MeshInstance3D:
	var pm := PlaneMesh.new()
	pm.size = Vector2(span, span)
	pm.material = material
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = pm
	mi.position = Vector3(0, y, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	add_child(mi)
	return mi

## The run's view (MapDungeon "state").
func on_run_state(v: Dictionary) -> void:
	state = v.get("mirror", {}) if v.get("mirror") is Dictionary else {}
	opened = v.get("cells", []) if v.get("cells") is Array else []

func _tick_now() -> float:
	return float(session.server_tick()) if session != null else 0.0

func _floor_open() -> bool:
	for g: Dictionary in session.gates():
		if String(g.get("id", "")) == "floor":
			return bool(g.get("open", false))
	return false

func _warden() -> Node3D:
	var id := int(state.get("warden", 0))
	var b: Variant = game.beasts.get(id) if id != 0 else null
	return b as Node3D if b != null and is_instance_valid(b) else null

func _process(delta: float) -> void:
	if view == null:
		return
	_t += delta
	_glass_mat.set_shader_parameter("clock", _t)
	if session == null:
		_drive_debris(delta)
		_drive_ripples()
		return
	var hz := float(RealmInfo.sim_hz())
	var now := _tick_now()
	var open_tick := int(state.get("open_tick", 0))
	var gate_open := _floor_open()
	if gate_open and not _open:
		_collapse()
	elif not gate_open and _open and open_tick == 0:
		_restore()
	# the cracks while the floor is still to give way
	if open_tick > 0 and not _open:
		var warn := maxf(1.0, float(state.get("warn_ticks", 90)))
		var u := clampf(1.0 - (float(open_tick) - now) / warn, 0.0, 1.0)
		_cracks.visible = true
		_cracks_mat.set_shader_parameter("progress", u)
		drawn["cracks"] = u
		if not _rumbled:
			_rumbled = true
			_sound("passage_stone", Vector3(0, Layout.bottom_y(), 0))
	else:
		_cracks.visible = false
		if open_tick == 0:
			_rumbled = false
	_drive_debris(delta)
	_drive_ripples()
	_drive_souls(delta, now, hz)

# ------------------------------------------------------------------ feeding

## He feeds (his pattern `feed`, flight "souls"): a stream from every cell
## still shut, twice over the windup.
func _on_telegraph(caster: int, event: Dictionary) -> void:
	if String(event.get("flight", "")) != "souls":
		return
	var warden: Node3D = game.beasts.get(caster)
	if warden == null or not is_instance_valid(warden):
		return
	var streams := 0
	for k in _marks.size():
		if opened.has(k) or opened.has(float(k)):
			continue
		var mark: Node3D = _marks[k]
		SoulDrain.pull(view, mark, warden, 1.2)
		get_tree().create_timer(1.3).timeout.connect(func() -> void:
			if is_instance_valid(warden) and is_instance_valid(mark):
				SoulDrain.pull(view, mark, warden, 1.0))
		streams += 1
	drawn["feeds"] = int(drawn.get("feeds", 0)) + 1
	drawn["streams"] = streams

# ---------------------------------------------------------------- giving way

func _collapse() -> void:
	_open = true
	drawn["collapsed"] = int(drawn.get("collapsed", 0)) + 1
	var bottom: Node3D = view.get("bottom")
	if bottom != null:
		bottom.visible = false
	_glass.visible = true
	_build_reflection()
	_reflection.visible = true
	var by := Layout.bottom_y()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4410
	var mat: Material = view.get("_floor_mat")
	for k in SLABS:
		var r := sqrt(rng.randf()) * 19.5
		var a := rng.randf() * TAU
		var box := BoxMesh.new()
		box.size = Vector3(rng.randf_range(1.6, 3.4), rng.randf_range(0.35, 0.6), rng.randf_range(1.6, 3.4))
		box.material = mat
		var mi := MeshInstance3D.new()
		mi.name = "Slab"
		mi.mesh = box
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		mi.position = Vector3(sin(a) * r, by - box.size.y * 0.5, cos(a) * r)
		mi.rotation.y = rng.randf() * TAU
		# the floor breaks from the pool out
		_debris.append({"node": mi, "delay": r / 19.5 * 0.45, "vy": rng.randf_range(-1.5, 0.5),
			"spin": Vector3(rng.randf_range(-1.2, 1.2), rng.randf_range(-0.6, 0.6), rng.randf_range(-1.2, 1.2)),
			"splashed": false, "age": 0.0})
	# dust thrown up where the slabs break, ragged and staggered
	for q in 11:
		var a := rng.randf() * TAU
		var r := rng.randf_range(4.0, 18.0)
		var at := Vector3(sin(a) * r, by - 0.3, cos(a) * r)
		var puff := func() -> void:
			if is_instance_valid(view):
				FlipbookFX.play(view, at, [
					{"atlas": "smoke_puff_8x8_1k", "size": rng.randf_range(2.6, 4.0), "height": 0.4, "fps": 13.0,
						"tint": Color(0.5, 0.56, 0.62), "opacity": 0.2, "roll": a},
				], {"life": 2.4, "name": "FloorDust"})
		get_tree().create_timer(r / 18.0 * 0.5 + rng.randf() * 0.25).timeout.connect(puff)
	_sound("boss_slam_release", Vector3(0, by, 0))
	_thin_fog(true)

## Down in the mirror the well's floor haze thins, so the well upside down
## under the glass reads deep; it comes back with the floor.
func _thin_fog(thin: bool) -> void:
	var node: Variant = view.get("_env")
	var env: Environment = (node as WorldEnvironment).environment if node is WorldEnvironment else null
	if env == null:
		return
	if _fog_before.x < 0.0:
		_fog_before = Vector2(env.fog_height_density, env.fog_density)
	var to := Vector2(0.004, _fog_before.y * 0.75) if thin else _fog_before
	var tw := create_tween().set_parallel(true)
	tw.tween_property(env, "fog_height_density", to.x, 2.5 if thin else 0.5)
	tw.tween_property(env, "fog_density", to.y, 2.5 if thin else 0.5)

func _restore() -> void:
	_open = false
	_thin_fog(false)
	var bottom: Node3D = view.get("bottom")
	if bottom != null:
		bottom.visible = true
	_glass.visible = false
	if _reflection != null:
		_reflection.visible = false
	for d: Dictionary in _debris:
		(d["node"] as Node).queue_free()
	_debris.clear()
	for s: Node3D in _risen:
		s.queue_free()
	_risen.clear()
	_strikes = 0

func _drive_debris(delta: float) -> void:
	var my := Layout.mirror_y()
	for i in range(_debris.size() - 1, -1, -1):
		var d: Dictionary = _debris[i]
		d["age"] = float(d["age"]) + delta
		if float(d["age"]) < float(d["delay"]):
			continue
		var node: MeshInstance3D = d["node"]
		var vy := float(d["vy"]) - FALL_G * delta
		var under := node.position.y < my
		if under:
			# through the glass: the water takes it, slowly down
			vy = maxf(vy * (1.0 - 3.0 * delta), -SINK)
			if not bool(d["splashed"]):
				d["splashed"] = true
				_ripple(Vector2(node.position.x, node.position.z), 1.0)
		d["vy"] = vy
		node.position.y += vy * delta
		var spin: Vector3 = d["spin"]
		node.rotation += spin * delta * (0.35 if under else 1.0)
		if node.position.y < my - 7.0:
			node.queue_free()
			_debris.remove_at(i)

func _ripple(at: Vector2, strength: float) -> void:
	_ripples.append(Vector4(at.x, at.y, _t, strength))
	while _ripples.size() > 8:
		_ripples.pop_front()

func _drive_ripples() -> void:
	if not _glass.visible:
		return
	var list: Array = []
	for r: Vector4 in _ripples:
		list.append(r if _t - r.z < 3.0 else Vector4.ZERO)
	while list.size() < 8:
		list.append(Vector4.ZERO)
	_glass_mat.set_shader_parameter("ripples", list)

## The well upside down under the glass: its stone and balusters again,
## flipped about the mirror (shared meshes), and two cold lights in it.
func _build_reflection() -> void:
	if _reflection != null:
		return
	_reflection = Node3D.new()
	_reflection.name = "Reflection"
	_reflection.transform = Transform3D(Basis.from_scale(Vector3(1, -1, 1)), Vector3(0, 2.0 * Layout.mirror_y(), 0))
	view.add_child(_reflection)
	var copied := 0
	for src_name in ["structure", "trim"]:
		var src: Node3D = view.get(src_name)
		if src == null:
			continue
		for c in src.get_children():
			if c is MeshInstance3D:
				var d := (c as Node3D).duplicate(0) as Node3D
				_reflection.add_child(d)
				copied += 1
	var dressing: Node3D = view.get("dressing")
	if dressing != null:
		for c in dressing.get_children():
			if c is MultiMeshInstance3D and String(c.name).begins_with("Balusters"):
				_reflection.add_child((c as Node3D).duplicate(0))
				copied += 1
	for k in 2:
		var l := OmniLight3D.new()
		l.light_color = Color(0.55, 0.7, 0.95)
		l.light_energy = 0.7
		l.omni_range = 28.0
		l.omni_attenuation = 0.8
		l.shadow_enabled = false
		l.position = Vector3(0, Layout.bottom_y() + 6.0 + 18.0 * k, 0)
		_reflection.add_child(l)
	drawn["reflected"] = copied

# ------------------------------------------------------------------ rising

## The souls freed, once risen: up out of the glass round him, circling at
## his chest, every strike all diving into him and back.
func _drive_souls(delta: float, now: float, hz: float) -> void:
	var rise := int(state.get("rise_tick", 0))
	var count := mini(int(state.get("souls", 0)), 12)
	var warden := _warden()
	if rise == 0 or count == 0 or warden == null or not _open:
		if not _risen.is_empty() and (rise == 0 or warden == null):
			for s: Node3D in _risen:
				s.queue_free()
			_risen.clear()
			_strikes = 0
		return
	var souls_view: Variant = view.get("souls_view")
	if souls_view == null:
		return
	if _risen.is_empty():
		_rise_age = 0.0
		for k in count:
			_risen.append(souls_view.call("_make_follower"))
		_ripple(Vector2(warden.global_position.x, warden.global_position.z) - Vector2(view.global_position.x, view.global_position.z), 1.4)
		drawn["risen"] = count
	_rise_age += delta
	var every := maxf(0.2, float(state.get("strike_ms", 2000)) / 1000.0)
	var since := (now - float(rise)) / hz
	var strikes := int(floor(since / every))
	if strikes > _strikes:
		_strikes = strikes
		_sound("spell_ward_shield_impact", warden.global_position + Vector3.UP * 2.0)
		drawn["strikes"] = int(drawn.get("strikes", 0)) + 1
	# where in a strike: 0 the dive's start .. 1 back on the circle
	var phase := fposmod(since, every) / every
	var dive := 0.0
	if phase > 0.85:
		dive = (phase - 0.85) / 0.15
	elif phase < 0.25:
		dive = 1.0 - phase / 0.25
	var chest := warden.global_position + Vector3.UP * 2.4
	var lift := clampf(_rise_age / 1.6, 0.0, 1.0)
	var glass := view.global_position.y + Layout.mirror_y()
	for k in _risen.size():
		var a := _t * 0.9 + TAU * float(k) / float(_risen.size())
		var r := 4.0 + 0.6 * sin(_t * 1.3 + k)
		var ring := warden.global_position + Vector3(cos(a) * r, 0.0, sin(a) * r)
		ring.y = lerpf(glass, chest.y + sin(_t * 1.7 + k) * 0.3, lift * lift * (3.0 - 2.0 * lift))
		(_risen[k] as Node3D).global_position = ring.lerp(chest, dive * dive * 0.85)

func _sound(id: String, at: Vector3) -> void:
	var audio := get_node_or_null("/root/AudioManager")
	if audio != null:
		audio.call("play_sound_at", id, at, null, false)
