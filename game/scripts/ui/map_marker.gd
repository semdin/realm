extends Control
class_name MapMarker

## The player's marker on the maps, "Lacivert Celik" (plans/ui/minimap.html):
## a white-to-gold arrowhead with a dark keyline, a bright ridge and a soft
## glow, turning with the way the character faces, over a cool light cone
## for where the camera looks that fades out like light (bright at the
## player, gone at its far edge and soft at its sides). Map space is world x
## to the right and world z downwards, so a world direction (dx, dz) is drawn
## as Vector2(dx, dz).

## The cone's light (the prototype's rgb 235, 242, 255).
const CONE_TINT := Color(0.92, 0.95, 1.0)
const ARROW_TIP := Color(1.0, 1.0, 1.0)
const ARROW_MID := Color(0.91, 0.933, 0.973)
const ARROW_TAIL := Color(0.788, 0.639, 0.353)
const ARROW_EDGE := Color(0.106, 0.141, 0.212)
const KEYLINE := Color(0.027, 0.039, 0.063)
const GLOW := Color(0.86, 0.92, 1.0, 0.55)

static var _glow: Texture2D

var facing := Vector2(0, -1)
var camera_dir := Vector2(0, -1)
var cone_length := 70.0
var arrow_radius := 11.0

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _draw() -> void:
	var c := size * 0.5
	draw_view_cone(self, c, camera_dir, cone_length)
	draw_arrow(self, c, facing, arrow_radius)

## A light wedge (72 degrees) from `at` along `dir`: 42 % at the player,
## 14 % past half way, nothing at `length`, its sides feathered. One
## triangle array, tessellated only when the caller redraws.
static func draw_view_cone(canvas: CanvasItem, at: Vector2, dir: Vector2, length: float) -> void:
	if dir.length_squared() < 0.0001:
		return
	dir = dir.normalized()
	var half := deg_to_rad(36.0)
	var feather := deg_to_rad(9.0)
	var steps := 18
	var radii := [0.0, 0.55, 1.0]
	var alphas := [0.42, 0.14, 0.0]
	var points := PackedVector2Array()
	var colours := PackedColorArray()
	var indices := PackedInt32Array()
	for s in steps + 1:
		var ang := -half + 2.0 * half * float(s) / steps
		var side := clampf((half - absf(ang)) / feather, 0.0, 1.0)
		side = side * side * (3.0 - 2.0 * side)
		var ray := dir.rotated(ang)
		for j in radii.size():
			points.append(at + ray * length * float(radii[j]))
			colours.append(Color(CONE_TINT, float(alphas[j]) * (side if j > 0 else 1.0)))
	var per := radii.size()
	for s in steps:
		for j in per - 1:
			var a := s * per + j
			var b := (s + 1) * per + j
			indices.append_array([a, b, a + 1, a + 1, b, b + 1])
	RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(), indices, points, colours)

## The arrowhead, `radius` = half its span (the prototype's is 11 on a 90
## disc), turned to face `dir`.
static func draw_arrow(canvas: CanvasItem, at: Vector2, dir: Vector2, radius: float) -> void:
	if dir.length_squared() < 0.0001:
		dir = Vector2(0, -1)
	dir = dir.normalized()
	var k := radius / 11.0
	canvas.draw_set_transform(at, dir.angle() + PI * 0.5, Vector2(k, k))
	# the glow under it, then the dark keyline, then the body
	var g := _glow_texture()
	canvas.draw_texture_rect(g, Rect2(Vector2(-17, -24), Vector2(34, 40)), false, GLOW)
	var tip := Vector2(0, -17)
	var right := Vector2(11, 9)
	var notch := Vector2(0, 3)
	var left := Vector2(-11, 9)
	var outline := PackedVector2Array([tip, right, notch, left, tip])
	canvas.draw_polyline(outline, KEYLINE, 3.2, true)
	# the gradient runs tip (white) to tail (gold); the mid stop is at 55 %
	var mid_y := -17.0 + 0.55 * 26.0
	var mid_x := 11.0 * (mid_y + 17.0) / 26.0
	var notch_c := ARROW_MID.lerp(ARROW_TAIL, ((3.0 + 17.0) / 26.0 - 0.55) / 0.45)
	canvas.draw_polygon(PackedVector2Array([tip, Vector2(mid_x, mid_y), right, notch, left, Vector2(-mid_x, mid_y)]),
		PackedColorArray([ARROW_TIP, ARROW_MID, ARROW_TAIL, notch_c, ARROW_TAIL, ARROW_MID]))
	canvas.draw_polyline(outline, ARROW_EDGE, 1.0, true)
	canvas.draw_line(Vector2(0, -14.5), Vector2(0, 2.5), Color(1, 1, 1, 0.9), 1.1, true)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## A soft round blob, made once.
static func _glow_texture() -> Texture2D:
	if _glow == null:
		var grad := Gradient.new()
		grad.set_color(0, Color(1, 1, 1, 1))
		grad.set_color(1, Color(1, 1, 1, 0))
		grad.add_point(0.45, Color(1, 1, 1, 0.55))
		var tex := GradientTexture2D.new()
		tex.gradient = grad
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(1.0, 0.5)
		tex.width = 64
		tex.height = 64
		_glow = tex
	return _glow
