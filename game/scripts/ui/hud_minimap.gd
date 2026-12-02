extends Control
class_name HudMinimap

## The minimap (top right), "Lacivert Celik" (the approved prototype,
## plans/ui/minimap.html, variant A): the map round the player, north up,
## in a dark steel ring with a fine gold line and a notch every 15 degrees,
## the north plate (K) on top. The white-and-gold arrow turns with the
## character over the cool light cone of the camera (MapMarker). On the map:
## the hunting grounds as rings tinted by their level band; the creatures
## (the red shard, the boss's crown, a stone's green spike), the NPCs (a gold
## mark over one a quest sends you to), the party, and the waypoint's route
## and pin (held at the rim when it is farther than the disc shows). Round
## buttons seated on the ring's lower left: marks on/off, zoom in, zoom out,
## the world map. Over the ring's shoulders the round trip to the server and
## the realm's clock; under the ring a plate with the place's name, the map
## and the coordinates.
##
## Cheap on the Intel iGPU: the ground is the map's painted sheet
## (MapSheets) seen through a shader on one quad - no second camera - the
## ring is one more quad's shader, and the markers are one canvas item's few
## textured quads.

## The prototype's frame is 236 units round a 180-unit map disc (centre 118,
## ring out to 102.5); the HUD draws it at K of that.
const K := 0.9
const FRAME := 236.0 * K
const CENTRE := 118.0 * K
## The map disc's diameter in pixels, and the world metres across it (the
## +/- buttons change it).
const MAP_PX := 180.0 * K
const DISC_AT := CENTRE - MAP_PX * 0.5
const RING_OUT := 102.5 * K
const ZOOM_DEFAULT := 150.0
const ZOOM_MIN := 60.0
const ZOOM_MAX := 420.0
## The frame's top-left corner from the screen's top-right: the ring's
## outer edge stands EDGE in from the right and 14 down, as the brass
## ring's did.
const AT := Vector2(-UITheme.EDGE - CENTRE - RING_OUT, 14.0 - (CENTRE - RING_OUT))
const DISC_SHADER := preload("res://assets/shaders/map_disc.gdshader")
const BEZEL_SHADER := preload("res://assets/shaders/minimap_bezel.gdshader")
const PARTY_COLOUR := Color(0.45, 0.78, 1.0)
const INFO_COLOUR := Color(0.851, 0.871, 0.910)
const PLACE_COLOUR := Color(0.918, 0.820, 0.557)
const SUB_COLOUR := Color(0.604, 0.627, 0.667)
const PLATE_W := 176.0

## Marks on the disc (the eye button): off leaves the route, the pin and the
## party. Kept for the session across maps.
static var show_marks := true

## MapWay (game, finder, map_name).
var way: Node
var zoom := ZOOM_DEFAULT
## What the check reads: markers drawn last frame by kind.
var drawn: Dictionary = {}
## Drawing time a frame of the markers, averaged (ms; the check reports it).
var cost_ms := 0.0
var place_label: Label
var coords_label: Label
var map_label: Label
## The round trip to the world server over the ring's left shoulder, with a
## dot green under 80 ms, amber under 150, red above.
var ping_label: Label
var clock_label: Label

var _disc: ColorRect
var _overlay: Control
var _marker: MapMarker
var _ping_dot: PingDot
var _ping_row: HBoxContainer
var _eye: RimButton
var _sheet: Dictionary = {}
var _centre := Vector3.ZERO
var _icons: Dictionary = {}
var _clock_next := 0

func _init() -> void:
	name = "Minimap"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	offset_left = AT.x
	offset_top = AT.y
	offset_right = AT.x + FRAME
	offset_bottom = AT.y + FRAME
	custom_minimum_size = Vector2(FRAME, FRAME)

func _ready() -> void:
	var disc_rect := Rect2(Vector2(DISC_AT, DISC_AT), Vector2(MAP_PX, MAP_PX))
	_disc = ColorRect.new()
	_disc.name = "Disc"
	_place(_disc, disc_rect)
	var mat := ShaderMaterial.new()
	mat.shader = DISC_SHADER
	_disc.material = mat
	add_child(_disc)
	_overlay = Control.new()
	_overlay.name = "Markers"
	_place(_overlay, disc_rect)
	_overlay.draw.connect(_draw_markers)
	add_child(_overlay)
	_marker = MapMarker.new()
	_marker.name = "PlayerMarker"
	_place(_marker, disc_rect)
	_marker.cone_length = MAP_PX * 0.4
	_marker.arrow_radius = 11.0 * K
	add_child(_marker)
	var ring := ColorRect.new()
	ring.name = "Ring"
	_place(ring, Rect2(Vector2.ZERO, Vector2(FRAME, FRAME)))
	var ring_mat := ShaderMaterial.new()
	ring_mat.shader = BEZEL_SHADER
	ring.material = ring_mat
	add_child(ring)
	# north on the ring's plate
	var north := HudKit.label(tr("N"), 11, Color(1.0, 0.945, 0.784), HudKit.title(), 0)  # i18n: compass north, one letter
	north.name = "North"
	north.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	north.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_place(north, Rect2(Vector2(CENTRE - 8.0, 22.0 * K - 8.0), Vector2(16.0, 16.0)))
	add_child(north)
	_build_info()
	_build_buttons()
	_build_plate()

func _place(c: Control, rect: Rect2) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.position = rect.position
	c.size = rect.size

## Over the ring's shoulders: the ping (its dot coloured) on the left, the
## realm's clock on the right; each kept clear of the ring.
func _build_info() -> void:
	_ping_row = HBoxContainer.new()
	_ping_row.name = "PingRow"
	_ping_row.alignment = BoxContainer.ALIGNMENT_END
	_ping_row.add_theme_constant_override("separation", 4)
	_place(_ping_row, Rect2(Vector2(-94.0, 7.0), Vector2(156.0, 16.0)))
	_ping_row.hide()
	add_child(_ping_row)
	_ping_dot = PingDot.new()
	_ping_dot.custom_minimum_size = Vector2(7, 16)
	_ping_row.add_child(_ping_dot)
	ping_label = HudKit.label("", 11, INFO_COLOUR, HudKit.bold(), 3)
	ping_label.name = "Ping"
	ping_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_ping_row.add_child(ping_label)
	clock_label = HudKit.label("", 11, INFO_COLOUR, HudKit.bold(), 3)
	clock_label.name = "Clock"
	clock_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_place(clock_label, Rect2(Vector2(150.0, 7.0), Vector2(64.0, 16.0)))
	add_child(clock_label)

## The connection's round trip (ms; < 0 hides it: no connection to measure).
func set_ping(ms: int) -> void:
	if ms < 0:
		_ping_row.hide()
		return
	ping_label.text = tr("%d ms") % ms
	if GameSettings.instance().show_fps:
		ping_label.text = "%s  %s" % [tr("%d FPS") % roundi(Engine.get_frames_per_second()), ping_label.text]
	var colour := Color(0.435, 0.878, 0.478) if ms < 80 else (Color(1.0, 0.78, 0.35) if ms < 150 else Color(1.0, 0.42, 0.36))
	if _ping_dot.colour != colour:
		_ping_dot.colour = colour
		_ping_dot.queue_redraw()
	_ping_row.show()

## The round buttons seated on the ring's lower left (degrees clockwise
## from north): marks, zoom in, zoom out, the world map.
func _build_buttons() -> void:
	for spec: Array in [[202.0, "eye", "Markers"], [218.0, "+", "Zoom in"], [234.0, "-", "Zoom out"], [250.0, "map", "World map"]]:  # i18n
		var b := RimButton.new()
		b.icon_kind = String(spec[1])
		b.name = "Rim_" + b.icon_kind
		b.tooltip_text = tr(String(spec[2]))
		var ang := deg_to_rad(float(spec[0]))
		var at := Vector2(CENTRE, CENTRE) + Vector2(sin(ang), -cos(ang)) * 104.0 * K
		b.position = at - b.size * 0.5
		add_child(b)
		match b.icon_kind:
			"eye":
				_eye = b
				b.lit = show_marks
				b.pressed.connect(_toggle_marks)
			"+":
				b.pressed.connect(zoom_step.bind(1))
			"-":
				b.pressed.connect(zoom_step.bind(-1))
			"map":
				b.pressed.connect(func(): way.world_map.toggle())

func _toggle_marks() -> void:
	show_marks = not show_marks
	_eye.lit = show_marks
	_eye.queue_redraw()
	_overlay.queue_redraw()

## Under the ring: the place's name on a dark plate with a gold top line,
## the map and the coordinates under it.
func _build_plate() -> void:
	var plate := PanelContainer.new()
	plate.name = "Plate"
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.055, 0.086, 0.149, 0.92)
	box.border_color = Color(0.2, 0.259, 0.373)
	box.set_border_width_all(1)
	box.set_corner_radius_all(4)
	box.content_margin_left = 10
	box.content_margin_right = 10
	box.content_margin_top = 3
	box.content_margin_bottom = 4
	box.shadow_color = Color(0, 0, 0, 0.35)
	box.shadow_size = 4
	box.shadow_offset = Vector2(0, 1)
	plate.add_theme_stylebox_override("panel", box)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.position = Vector2(CENTRE - PLATE_W * 0.5, FRAME + 1.0)
	plate.custom_minimum_size = Vector2(PLATE_W, 0)
	plate.size = Vector2(PLATE_W, 0)
	add_child(plate)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", -1)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_child(column)
	# where you are: the place in the map's own lettering
	place_label = HudKit.label("", 15, PLACE_COLOUR, HudKit.deco(), 0)
	place_label.name = "PlaceName"
	place_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	place_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(place_label)
	var sub := HBoxContainer.new()
	sub.alignment = BoxContainer.ALIGNMENT_CENTER
	sub.add_theme_constant_override("separation", 5)
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(sub)
	map_label = HudKit.label(TravelData.display_name(String(way.map_name)) if way != null else "", 12, SUB_COLOUR, HudKit.body(), 0)
	map_label.name = "MapName"
	sub.add_child(map_label)
	sub.add_child(HudKit.label("·", 12, SUB_COLOUR, HudKit.body(), 0))
	# where exactly: the map's own coordinates in whole metres, in figures
	# of one width so they do not shuffle while you walk
	coords_label = HudKit.label("", 12, SUB_COLOUR, _tabular(HudKit.body()), 0)
	coords_label.name = "Coords"
	sub.add_child(coords_label)
	var line := TopLine.new()
	line.name = "PlateLine"
	_place(line, Rect2(Vector2(plate.position.x + 6.0, plate.position.y), Vector2(PLATE_W - 12.0, 1.0)))
	add_child(line)

static func _tabular(font: Font) -> Font:
	var v := FontVariation.new()
	v.base_font = font
	v.opentype_features = {TextServerManager.get_primary_interface().name_to_tag("tnum"): 1}
	return v

func zoom_step(direction: int) -> void:
	if direction == 0:
		zoom = ZOOM_DEFAULT
	else:
		zoom = clampf(zoom * (0.72 if direction > 0 else 1.39), ZOOM_MIN, ZOOM_MAX)

## Every frame (MapWay.tick): the disc follows the player, the arrow turns,
## the markers are drawn where they stand now; the clock once a second.
func tick(me: Vector3, sheet: Dictionary, facing: float, cam_yaw: float) -> void:
	if sheet != _sheet:
		_sheet = sheet
		if not sheet.is_empty():
			(_disc.material as ShaderMaterial).set_shader_parameter("sheet", sheet["texture"])
			(_disc.material as ShaderMaterial).set_shader_parameter("outside", MapSheets.outside_of(sheet))
	_centre = me
	_disc.visible = not sheet.is_empty()
	if not sheet.is_empty():
		var rect: Rect2 = sheet["rect"]
		var mat := _disc.material as ShaderMaterial
		mat.set_shader_parameter("centre_uv", MapSheets.to_uv(sheet, Vector2(me.x, me.z)))
		mat.set_shader_parameter("span_uv", Vector2(zoom, zoom) / rect.size)
	var f := Vector2(sin(facing), cos(facing))
	var c := Vector2(-sin(cam_yaw), -cos(cam_yaw))
	# the cone is tessellated on every redraw: only when it turned
	if f.dot(_marker.facing) < 0.99999 or c.dot(_marker.camera_dir) < 0.99999:
		_marker.facing = f
		_marker.camera_dir = c
		_marker.queue_redraw()
	_overlay.queue_redraw()
	var now := Time.get_ticks_msec()
	if now >= _clock_next:
		_clock_next = now + 1000
		var h := DayNight.hour()
		var text := "%02d:%02d" % [int(h), int(fposmod(h, 1.0) * 60.0)]
		if clock_label.text != text:
			clock_label.text = text

## World position -> pixel inside the disc (north up: +x right, +z down).
func to_disc(pos: Vector3) -> Vector2:
	var half := MAP_PX * 0.5
	return Vector2(half + (pos.x - _centre.x) / zoom * MAP_PX, half + (pos.z - _centre.z) / zoom * MAP_PX)

func _icon(id: String) -> Texture2D:
	if not _icons.has(id):
		_icons[id] = UITheme.chrome_at(id, 40.0)
	return _icons[id]

## One of the painted markers, centred on `at`, when it is inside the disc.
func _mark(id: String, at: Vector2, px: float, kind: String) -> bool:
	var half := MAP_PX * 0.5
	if (at - Vector2(half, half)).length() > half - px * 0.5 - 4.0:
		return false
	var tex := _icon(id)
	if tex != null:
		_overlay.draw_texture_rect(tex, Rect2(at - Vector2(px, px) * 0.5, Vector2(px, px)), false)
	drawn[kind] = int(drawn.get(kind, 0)) + 1
	return true

func _draw_markers() -> void:
	drawn = {}
	# leaving the world frees the session before this last redraw
	if way == null or _sheet.is_empty() or way.game.session == null:
		return
	var started := Time.get_ticks_usec()
	var game: Node = way.game
	var half := MAP_PX * 0.5
	var centre := Vector2(half, half)
	if show_marks:
		_draw_hunting_grounds(game)
	_draw_route(centre, half)
	# creatures: the crown for a boss, the green spike for a stone, the shard
	# for the rest; only what the disc shows gets any work
	var others: Dictionary = game.others
	if others.has("ids"):
		var ids: PackedInt32Array = others["ids"]
		var kinds: PackedInt32Array = others["kinds"]
		var positions: PackedVector3Array = others["positions"]
		var states: PackedInt32Array = others["states"]
		var reach := zoom * 0.75
		var party: Dictionary = way.party_ids()
		for i in ids.size():
			var pos := positions[i]
			if absf(pos.x - _centre.x) > reach or absf(pos.z - _centre.z) > reach:
				continue
			var kind := kinds[i]
			if kind == 0:
				if party.has(ids[i]):
					var at := to_disc(pos)
					if (at - centre).length() < half - 8.0:
						_overlay.draw_circle(at, 5.0, Color(0.03, 0.05, 0.1, 0.9))
						_overlay.draw_circle(at, 3.6, PARTY_COLOUR)
						drawn["party"] = int(drawn.get("party", 0)) + 1
				continue
			if not show_marks or ChestView.is_chest(kind) or states[i] & 15 == CreatureView.STATE_DEAD:
				continue
			var beast: Node = game.beasts.get(ids[i])
			if beast is DummyView:
				continue
			if beast is StoneView:
				_mark("minimap_monolith", to_disc(pos), 18.0, "stone")
			elif kind & CreatureView.BOSS_BIT != 0:
				_mark("minimap_boss", to_disc(pos), 18.0, "boss")
			else:
				_mark("minimap_mob", to_disc(pos), 12.0, "mob")
	# the people to talk to, a gold mark over the ones a quest wants
	if show_marks:
		for npc: NpcView in game.npcs:
			var at := to_disc(npc.position)
			if _mark("minimap_npc", at, 15.0, "npc") and game.quests.npc_wants_talk(npc.npc_name):
				_mark("ui_quest", at + Vector2(0, -11), 12.0, "quest")
	cost_ms = lerpf(cost_ms, (Time.get_ticks_usec() - started) / 1000.0, 0.05)

## Hunting grounds inside the disc: a filled tint and a ring coloured like
## the zone banner's level band (kept inside the disc).
func _draw_hunting_grounds(game: Node) -> void:
	var level := int(game.sheet_view.level)
	var half := MAP_PX * 0.5
	for region: Dictionary in MapPlaces.hunting_regions(way.map_name):
		var c: Array = region.get("center", [0.0, 0.0])
		var offset: Vector3 = game.session.copy_offset()
		var at := to_disc(Vector3(float(c[0]) + offset.x, 0.0, float(c[1]) + offset.z))
		var r := float(region.get("radius", 30.0)) / zoom * MAP_PX
		var room := half - 4.0 - (at - Vector2(half, half)).length()
		if room <= 2.0:
			continue
		r = minf(r, room)
		var tint := MapPlaces.band_color(level, int(region.get("level_min", 1)), int(region.get("level_max", 1)))
		_overlay.draw_circle(at, r, Color(tint, 0.14))
		_overlay.draw_arc(at, r, 0.0, TAU, 40, Color(tint, 0.7), 1.5, true)

## The waypoint's route as gold dots and its pin (at the rim when far).
func _draw_route(centre: Vector2, half: float) -> void:
	var finder: WayFinder = way.finder
	if finder == null or not WayFinder.has_target() or finder.goal == Vector3.INF:
		return
	var pts := finder.path
	var carry := 0.0
	for i in pts.size() - 1:
		if absf(pts[i].y - _centre.y) > 8.0 and way.map_name != "grounds":
			continue
		var a := to_disc(pts[i])
		var b := to_disc(pts[i + 1])
		var seg := a.distance_to(b)
		var t := carry
		while t < seg:
			var p := a.lerp(b, t / seg)
			if (p - centre).length() < half - 6.0:
				_overlay.draw_circle(p, 2.2, Color(0.15, 0.08, 0.02, 0.8))
				_overlay.draw_circle(p, 1.5, Color(1.0, 0.84, 0.36))
				drawn["route"] = int(drawn.get("route", 0)) + 1
			t += 7.0
		carry = t - seg
	var pin := to_disc(finder.goal)
	var off := pin - centre
	if off.length() > half - 10.0:
		pin = centre + off.normalized() * (half - 10.0)
	_overlay.draw_circle(pin, 6.0, Color(0.15, 0.08, 0.02, 0.85))
	_overlay.draw_circle(pin, 4.5, Color(1.0, 0.8, 0.3))
	_overlay.draw_circle(pin, 1.8, Color(1, 1, 1))
	drawn["pin"] = 1

## The ping's dot.
class PingDot extends Control:
	var colour := Color(0.435, 0.878, 0.478)

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := Vector2(size.x * 0.5, size.y * 0.5 + 0.5)
		draw_circle(c, 3.4, Color(0, 0, 0, 0.75))
		draw_circle(c, 2.6, colour)

## The plate's gold top line, fading out at both ends.
class TopLine extends Control:
	func _draw() -> void:
		var gold := Color(0.788, 0.639, 0.353)
		var clear := Color(gold, 0.0)
		var xs := [0.0, size.x * 0.2, size.x * 0.8, size.x]
		var cs := [clear, gold, gold, clear]
		for i in 3:
			draw_polygon(PackedVector2Array([Vector2(xs[i], 0), Vector2(xs[i + 1], 0), Vector2(xs[i + 1], size.y), Vector2(xs[i], size.y)]),
				PackedColorArray([cs[i], cs[i + 1], cs[i + 1], cs[i]]))

## A round steel button with a gold edge seated on the ring: a drop shadow,
## the face, a faint inner ring and a drawn icon (+, -, the folded map, the
## eye); brighter under the pointer, the eye dimmed and struck through when
## the marks are off.
class RimButton extends BaseButton:
	var icon_kind := "+"
	var lit := true

	func _init() -> void:
		size = Vector2(26, 26)
		custom_minimum_size = size
		focus_mode = Control.FOCUS_NONE
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)
		button_down.connect(queue_redraw)
		button_up.connect(queue_redraw)

	func _draw() -> void:
		var c := size * 0.5
		var lift := 1.35 if is_hovered() else 1.0
		if is_pressed():
			lift = 0.85
		draw_circle(c + Vector2(0, 1), 11.5, Color(0.02, 0.027, 0.043, 0.55))
		var face := Color(0.086, 0.125, 0.2)
		draw_circle(c, 10.5, Color(face.r * lift, face.g * lift, face.b * lift))
		draw_arc(c, 10.5, 0.0, TAU, 40, Color(0.788, 0.639, 0.353) * Color(lift, lift, lift), 1.3, true)
		draw_arc(c, 8.6, 0.0, TAU, 36, Color(1, 1, 1, 0.08), 1.0, true)
		var ink := Color(0.953, 0.875, 0.651, 1.0 if lit else 0.45)
		var w := 1.6
		match icon_kind:
			"+":
				draw_line(c + Vector2(-4.5, 0), c + Vector2(4.5, 0), ink, w, true)
				draw_line(c + Vector2(0, -4.5), c + Vector2(0, 4.5), ink, w, true)
			"-":
				draw_line(c + Vector2(-4.5, 0), c + Vector2(4.5, 0), ink, w, true)
			"map":
				var p := [Vector2(-5, -3.5), Vector2(-1.8, -4.8), Vector2(1.8, -3.5), Vector2(5, -4.8),
					Vector2(5, 3.8), Vector2(1.8, 5), Vector2(-1.8, 3.8), Vector2(-5, 5), Vector2(-5, -3.5)]
				var pts := PackedVector2Array()
				for v: Vector2 in p:
					pts.append(c + v)
				draw_polyline(pts, ink, 1.2, true)
				draw_line(c + Vector2(-1.8, -4.8), c + Vector2(-1.8, 3.8), ink, 1.2, true)
				draw_line(c + Vector2(1.8, -3.5), c + Vector2(1.8, 5), ink, 1.2, true)
			"eye":
				var pts := PackedVector2Array()
				for i in 25:
					var t := float(i) / 24.0
					var x := lerpf(-5.5, 5.5, t)
					var y := -4.0 * (1.0 - pow((x / 5.5), 2.0)) * 0.69
					pts.append(c + Vector2(x, y))
				for i in range(23, -1, -1):
					var t := float(i) / 24.0
					var x := lerpf(-5.5, 5.5, t)
					pts.append(c + Vector2(x, 4.0 * (1.0 - pow((x / 5.5), 2.0)) * 0.69))
				draw_polyline(pts, ink, 1.2, true)
				draw_circle(c, 1.8, ink)
				if not lit:
					draw_line(c + Vector2(-5, 5), c + Vector2(5, -5), Color(0.9, 0.42, 0.36), 1.4, true)
