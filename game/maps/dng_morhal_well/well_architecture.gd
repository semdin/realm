extends RefCounted

## The Morhal Well's stone drawn as architecture, built from its layout
## (well_layout.gd, the description the server's pack was made from): every
## floor a body stands on is drawn at the height the server holds it, and
## everything here that is not a floor stays inside a wall's stone, above
## head height, or no more than a body's radius proud of what the server
## stops a body at.
##
##   shaft wall   a cylinder of great weathered blocks; at every gallery a
##                plinth course at its foot; a blind arcade round each band
##                (pilasters every two segments, an impost, a round arch with
##                its keystone over every bay); in some bays a barred cell cut
##                into the wall (where the Pallids keep what they took)
##   galleries    each floor a ring of slate slabs on radial stone ribs that
##                spring from corbels over the pilasters and run out to a
##                moulded edge over the void; a balustrade (plinth, turned
##                balusters, posts, a rounded rail) where the server's parapet
##                stands; broken edges where a gallery fell
##   ramps        flights of stone steps winding down the wall on a sloping
##                slab, the steps' treads straddling the server's ramp
##   columns      where the server has a pillar: a column on a plinth with a
##                cushion capital, up to the rib of the gallery above (broken
##                off where that gallery fell)
##   vault        a dome over the top gallery with sixteen ribs meeting at an
##                iron crown ring
##
## Every piece is mesh arrays (vertex, normal, tangent, uv in metres) with
## a material key ("wall", "trim", "floor", "dark", "iron") and the point it
## is built around; the view batches them per cell and material. Balusters
## come as one list of transforms (a multimesh).

const Layout := preload("res://maps/dng_morhal_well/well_layout.gd")

const STEP_DEG := 2.8125
## The blind arcade: the pilasters' face, the imposts, the arches.
const PIL_W := 1.0
const PIL_D := 0.32
const ARCH_RISE := 3.4
const ARCH_BAND := 0.55
const ARCH_D := 0.24
## A gallery's underside: the ribs' depth at the wall and at the edge.
const RIB_W := 0.5
const RIB_WALL := 1.7
const RIB_EDGE := 0.42
## The balustrade.
const RAIL_H := 0.32
const PLINTH_H := 0.28
const BALUSTERS := 4
## The steps on a ramp.
const STEPS_PER_RAMP := 48

## A piece being built: triangles with normals, tangents, metre UVs.
class Piece:
	var origin := Vector3.ZERO
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var t := PackedFloat32Array()
	var uv := PackedVector2Array()

	func _init(at: Vector3) -> void:
		origin = at

	## One triangle, its front toward `face` (Godot: clockwise is front).
	func tri(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3,
			ua: Vector2, ub: Vector2, uc: Vector2, tangent: Vector3, face: Vector3) -> void:
		if (b - a).cross(c - a).dot(face) > 0.0:
			var tmp := b; b = c; c = tmp
			var tn := nb; nb = nc; nc = tn
			var tu := ub; ub = uc; uc = tu
		for k in 3:
			var p: Vector3 = [a, b, c][k]
			var q: Vector3 = [na, nb, nc][k]
			v.append(p - origin)
			n.append(q)
			uv.append([ua, ub, uc][k])
			# tangent along +u, its sign from which way +v runs
			var tt := (tangent - q * q.dot(tangent)).normalized()
			t.append(tt.x); t.append(tt.y); t.append(tt.z); t.append(1.0)

	## A quad p0 p1 p2 p3 (in order round it), u along p0->p1.
	func quad(p: Array, nrm: Array, uvs: Array, face: Vector3) -> void:
		var tangent: Vector3 = (p[1] as Vector3) - (p[0] as Vector3)
		var uvd: Vector2 = (uvs[1] as Vector2) - (uvs[0] as Vector2)
		if uvd.x < 0.0:
			tangent = -tangent
		tri(p[0], p[1], p[2], nrm[0], nrm[1], nrm[2], uvs[0], uvs[1], uvs[2], tangent, face)
		tri(p[0], p[2], p[3], nrm[0], nrm[2], nrm[3], uvs[0], uvs[2], uvs[3], tangent, face)

	## A flat quad with one normal.
	func flat(p: Array, normal: Vector3, uvs: Array) -> void:
		quad(p, [normal, normal, normal, normal], uvs, normal)

	func arrays() -> Array:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = n
		a[Mesh.ARRAY_TANGENT] = t
		a[Mesh.ARRAY_TEX_UV] = uv
		return a

	func empty() -> bool:
		return v.is_empty()

static func at(r: float, deg: float, y: float) -> Vector3:
	return Layout.at(r, deg, y)

static func out_dir(deg: float) -> Vector3:
	var a := deg_to_rad(deg)
	return Vector3(sin(a), 0.0, cos(a))

static func along_dir(deg: float) -> Vector3:
	var a := deg_to_rad(deg)
	return Vector3(cos(a), 0.0, -sin(a))

## A profile (points (r, y)) swept round the axis from `a0` to `a1` degrees.
## The front of each stretch is on the profile's left (`left`, walking from
## one point to the next with r to the right and y up) or its right: a wall
## seen from the shaft is a profile going up with its front on the left.
## UV: u the arc at the point's radius, v the length along the profile, both
## in metres.
static func sweep(piece: Piece, profile: Array, a0: float, a1: float, left: bool) -> void:
	var steps := maxi(1, ceili(absf(a1 - a0) / STEP_DEG))
	var s := [0.0]
	for i in range(1, profile.size()):
		s.append(float(s[i - 1]) + (profile[i] as Vector2).distance_to(profile[i - 1]))
	for i in profile.size() - 1:
		var p0: Vector2 = profile[i]
		var p1: Vector2 = profile[i + 1]
		var d := p1 - p0
		if d.length() < 1e-5:
			continue
		var nr := (Vector2(-d.y, d.x) if left else Vector2(d.y, -d.x)).normalized()
		for k in steps:
			var b0 := lerpf(a0, a1, float(k) / steps)
			var b1 := lerpf(a0, a1, float(k + 1) / steps)
			var q := [at(p0.x, b0, p0.y), at(p0.x, b1, p0.y), at(p1.x, b1, p1.y), at(p1.x, b0, p1.y)]
			var nn := [out_dir(b0) * nr.x + Vector3.UP * nr.y, out_dir(b1) * nr.x + Vector3.UP * nr.y,
				out_dir(b1) * nr.x + Vector3.UP * nr.y, out_dir(b0) * nr.x + Vector3.UP * nr.y]
			var u0 := deg_to_rad(b0) * p0.x
			var u1 := deg_to_rad(b1) * p0.x
			var w0 := deg_to_rad(b0) * p1.x
			var w1 := deg_to_rad(b1) * p1.x
			var uvs := [Vector2(u0, -float(s[i])), Vector2(u1, -float(s[i])), Vector2(w1, -float(s[i + 1])), Vector2(w0, -float(s[i + 1]))]
			var mid := (nn[0] as Vector3) + (nn[2] as Vector3)
			piece.quad(q, nn, uvs, mid)

## A closed profile's end cap at `deg`, facing `toward` (+1: the way the
## angles grow).
static func cap(piece: Piece, profile: Array, deg: float, toward: float) -> void:
	var poly := PackedVector2Array()
	for p: Vector2 in profile:
		poly.append(p)
	var idx := Geometry2D.triangulate_polygon(poly)
	var normal := along_dir(deg) * toward
	for k in range(0, idx.size(), 3):
		var a: Vector2 = poly[idx[k]]
		var b: Vector2 = poly[idx[k + 1]]
		var c: Vector2 = poly[idx[k + 2]]
		piece.tri(at(a.x, deg, a.y), at(b.x, deg, b.y), at(c.x, deg, c.y), normal, normal, normal,
			Vector2(a.x, -a.y), Vector2(b.x, -b.y), Vector2(c.x, -c.y), out_dir(deg), normal)

## A box on the ring: spanning `a0`..`a1` degrees, r `r0`..`r1`, y `y0`..`y1`
## (every face, mapped in metres).
static func ring_box(piece: Piece, a0: float, a1: float, r0: float, r1: float, y0: float, y1: float) -> void:
	var prof := [Vector2(r0, y0), Vector2(r1, y0), Vector2(r1, y1), Vector2(r0, y1)]
	sweep(piece, [Vector2(r0, y0), Vector2(r0, y1)], a0, a1, true)
	sweep(piece, [Vector2(r1, y1), Vector2(r1, y0)], a0, a1, true)
	_ring_flat(piece, a0, a1, r0, r1, y1, true)
	_ring_flat(piece, a0, a1, r0, r1, y0, false)
	cap(piece, prof, a0, -1.0)
	cap(piece, prof, a1, 1.0)

## A flat annular sector at height `y` (up or down).
static func _ring_flat(piece: Piece, a0: float, a1: float, r0: float, r1: float, y: float, up: bool) -> void:
	var steps := maxi(1, ceili(absf(a1 - a0) / STEP_DEG))
	var normal := Vector3.UP if up else Vector3.DOWN
	for k in steps:
		var b0 := lerpf(a0, a1, float(k) / steps)
		var b1 := lerpf(a0, a1, float(k + 1) / steps)
		var q := [at(r0, b0, y), at(r0, b1, y), at(r1, b1, y), at(r1, b0, y)]
		var uvs := []
		for p: Vector3 in q:
			uvs.append(Vector2(p.x, p.z))
		piece.flat(q, normal, uvs)

## A body turned about its own vertical axis (a column's, a baluster's):
## `profile` points (radius, y) going up its outside (the front on the
## profile's right), `sides` round.
static func lathe(piece: Piece, centre: Vector3, profile: Array, sides: int, turn: float = 0.0) -> void:
	var s := [0.0]
	for i in range(1, profile.size()):
		s.append(float(s[i - 1]) + (profile[i] as Vector2).distance_to(profile[i - 1]))
	for i in profile.size() - 1:
		var p0: Vector2 = profile[i]
		var p1: Vector2 = profile[i + 1]
		var d := p1 - p0
		if d.length() < 1e-5:
			continue
		var nr := Vector2(d.y, -d.x).normalized()
		for k in sides:
			var t0 := TAU * float(k) / sides + turn
			var t1 := TAU * float(k + 1) / sides + turn
			var o0 := Vector3(sin(t0), 0.0, cos(t0))
			var o1 := Vector3(sin(t1), 0.0, cos(t1))
			var q := [centre + o0 * p0.x + Vector3.UP * p0.y, centre + o1 * p0.x + Vector3.UP * p0.y,
				centre + o1 * p1.x + Vector3.UP * p1.y, centre + o0 * p1.x + Vector3.UP * p1.y]
			var nn := [o0 * nr.x + Vector3.UP * nr.y, o1 * nr.x + Vector3.UP * nr.y,
				o1 * nr.x + Vector3.UP * nr.y, o0 * nr.x + Vector3.UP * nr.y]
			var r := maxf((p0.x + p1.x) * 0.5, 0.05)
			var uvs := [Vector2(t0 * r, -float(s[i])), Vector2(t1 * r, -float(s[i])),
				Vector2(t1 * r, -float(s[i + 1])), Vector2(t0 * r, -float(s[i + 1]))]
			piece.quad(q, nn, uvs, (nn[0] as Vector3) + (nn[2] as Vector3))

## An upright box (a plinth, an abacus) centred on `c`, turned `yaw` radians.
static func box(piece: Piece, c: Vector3, size: Vector3, yaw: float) -> void:
	var b := Basis(Vector3.UP, yaw)
	var h := size * 0.5
	var faces := [
		[Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0), h.x, h.z, h.y],
		[Vector3(-1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0), h.x, h.z, h.y],
		[Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(0, 1, 0), h.z, h.x, h.y],
		[Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 1, 0), h.z, h.x, h.y],
		[Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1), h.y, h.x, h.z],
		[Vector3(0, -1, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), h.y, h.x, h.z],
	]
	for f: Array in faces:
		var nrm: Vector3 = b * (f[0] as Vector3)
		var u: Vector3 = b * (f[1] as Vector3)
		var w: Vector3 = b * (f[2] as Vector3)
		var o := c + nrm * float(f[3])
		var eu := float(f[4])
		var ew := float(f[5])
		var q := [o - u * eu - w * ew, o + u * eu - w * ew, o + u * eu + w * ew, o - u * eu + w * ew]
		var uvs := [Vector2(-eu, ew), Vector2(eu, ew), Vector2(eu, -ew), Vector2(-eu, -ew)]
		piece.flat(q, nrm, uvs)

# --------------------------------------------------------------- the build

## Everything: [{key, origin, arrays}], and "balusters": [Transform3D].
static func build() -> Dictionary:
	var pieces: Array = []
	var balusters: Array = []
	for b in Layout.GALLERIES + 1:
		_band(b, pieces)
	for i in Layout.GALLERIES:
		_gallery(i, pieces, balusters)
		_stairs(i, pieces)
	_columns(pieces)
	_vault(pieces)
	_bottom(pieces)
	_sump(pieces)
	return {"pieces": pieces, "balusters": balusters}

static func _add(pieces: Array, key: String, piece: Piece) -> void:
	if not piece.empty():
		pieces.append({"key": key, "origin": piece.origin, "arrays": piece.arrays()})

## The floor at band `b`'s foot (b = 0..4 a gallery, 5 the well's floor) and
## the underside of what is over it.
static func band_span(b: int) -> Vector2:
	var y0 := Layout.ring_y(b)
	var y1 := Layout.TOP + Layout.WALL_OVER if b == 0 else Layout.ring_y(b - 1) - Layout.FLOOR_T
	return Vector2(y0, y1)

## Whether ramp `i` (ring i down to i + 1) runs along the wall at `deg`.
static func ramp_at(i: int, deg: float, pad: float = 0.0) -> bool:
	if i < 0 or i >= Layout.GALLERIES:
		return false
	return Layout._in_span(deg + pad, float(Layout.RAMP_START[i]), Layout.RAMP_SPAN + pad * 2.0)

## Ring `i`'s segment at `deg` fell (a drop).
static func dropped(i: int, deg: float) -> bool:
	for d: Array in Layout.DROPS:
		if int(d[0]) == i and Layout._in_span(deg, float(d[1]), 360.0 / Layout.SEGMENTS * int(d[2])):
			return true
	return false

## A cell in the wall: every fourth segment from the first, in a band whose
## foot no ramp runs along, never at the doorway.
static func cell_at(b: int, k: int) -> bool:
	if k % 4 != 1:
		return false
	var deg := k * 360.0 / Layout.SEGMENTS
	if b >= 1 and ramp_at(b - 1, deg, 8.0):
		return false
	return true

## The cells' openings: [{band, deg, sill, top}] (for the dressing).
static func cells() -> Array:
	var out: Array = []
	for b in Layout.GALLERIES + 1:
		var span := band_span(b)
		for k in Layout.SEGMENTS:
			if cell_at(b, k):
				out.append({"band": b, "deg": k * 360.0 / Layout.SEGMENTS, "sill": span.x + CELL_SILL,
					"top": span.x + CELL_SILL + CELL_H})
	return out

const CELL_HALF := 1.05
const CELL_SILL := 0.55
const CELL_H := 2.4
const CELL_DEEP := 1.3

## One band of the shaft wall: the plain wall (a cell cut in where there is
## one), its plinth, the arcade.
static func _band(b: int, pieces: Array) -> void:
	var span := band_span(b)
	var y0 := span.x
	var y1 := span.y
	var R := Layout.R_WALL
	var seg := 360.0 / Layout.SEGMENTS
	var spring := y1 - 1.1 - ARCH_RISE
	for k in Layout.SEGMENTS:
		var a := k * seg
		var a0 := a - seg * 0.5
		var a1 := a + seg * 0.5
		var wall := Piece.new(at(R, a, (y0 + y1) * 0.5))
		var foot := y0 + 0.75
		if b == 0 and k == 0:
			# the doorway onto ring 0: wall over its lintel only
			sweep(wall, [Vector2(R, y0 + Layout.DOOR_H), Vector2(R, y1)], a0, a1, true)
			_add(pieces, "wall", wall)
			_doorway(pieces)
			continue
		if cell_at(b, k):
			var half := rad_to_deg(CELL_HALF / R)
			var top := y0 + CELL_SILL + CELL_H
			sweep(wall, [Vector2(R, foot), Vector2(R, y1)], a0, a - half, true)
			sweep(wall, [Vector2(R, foot), Vector2(R, y1)], a + half, a1, true)
			sweep(wall, [Vector2(R, foot), Vector2(R, y0 + CELL_SILL)], a - half, a + half, true)
			sweep(wall, [Vector2(R, top), Vector2(R, y1)], a - half, a + half, true)
			_cell(pieces, b, a, y0)
		else:
			sweep(wall, [Vector2(R, foot), Vector2(R, y1)], a0, a1, true)
		# the plinth course at the foot
		sweep(wall, [Vector2(R, y0 - 0.05), Vector2(R - 0.26, y0 - 0.05), Vector2(R - 0.26, y0 + 0.5),
			Vector2(R, y0 + 0.75)], a0, a1, true)
		_add(pieces, "wall", wall)
		# the arcade: a pilaster on every even segment, an arch over each odd
		var trim := Piece.new(at(R - 0.2, a, (y0 + y1) * 0.5))
		if k % 2 == 0:
			var w := rad_to_deg(PIL_W * 0.5 / R)
			ring_box(trim, a - w, a + w, R - PIL_D, R + 0.05, y0 + 0.5, spring)
			var wi := rad_to_deg(PIL_W * 0.68 / R)
			ring_box(trim, a - wi, a + wi, R - PIL_D - 0.14, R + 0.05, spring, spring + 0.38)
			# the corbel the rib of the gallery over it springs from
			if b >= 1:
				_corbel(trim, a, y1)
		else:
			_arch(trim, a, spring, seg * 2.0 - rad_to_deg(PIL_W * 1.36 / R))
		_add(pieces, "trim", trim)

## A round arch over the bay centred on `a`, springing at `spring`, `span`
## degrees between its imposts: voussoirs in a band proud of the wall (its
## face, its soffit toward the arch's middle, its extrados), a keystone.
static func _arch(piece: Piece, a: float, spring: float, span: float) -> void:
	var R := Layout.R_WALL
	var chord := deg_to_rad(span * 0.5) * R
	var steps := 18
	var face_r := R - ARCH_D
	for i in steps:
		var t0 := PI * float(i) / steps
		var t1 := PI * float(i + 1) / steps
		var e := func(t: float, grow: float) -> Vector2:
			return Vector2(cos(t) * (chord + grow), sin(t) * (ARCH_RISE + grow))
		var in0: Vector2 = e.call(t0, 0.0)
		var in1: Vector2 = e.call(t1, 0.0)
		var out0: Vector2 = e.call(t0, ARCH_BAND)
		var out1: Vector2 = e.call(t1, ARCH_BAND)
		var deg := func(p: Vector2) -> float:
			return a + rad_to_deg(p.x / R)
		var place := func(p: Vector2, r: float) -> Vector3:
			return at(r, deg.call(p), spring + p.y)
		# the face
		var fq := [place.call(in0, face_r), place.call(in1, face_r), place.call(out1, face_r), place.call(out0, face_r)]
		var fn := []
		for p: Vector2 in [in0, in1, out1, out0]:
			fn.append(-out_dir(deg.call(p)))
		piece.quad(fq, fn, [Vector2(in0.x, -in0.y), Vector2(in1.x, -in1.y), Vector2(out1.x, -out1.y), Vector2(out0.x, -out0.y)], -out_dir(a))
		# the soffit (toward the arch's middle) and the extrados (away)
		for side: float in [-1.0, 1.0]:
			var p0: Vector2 = in0 if side < 0.0 else out0
			var p1: Vector2 = in1 if side < 0.0 else out1
			var grow := 0.0 if side < 0.0 else ARCH_BAND
			var tm := (t0 + t1) * 0.5
			var g := Vector2(cos(tm) / (chord + grow), sin(tm) / (ARCH_RISE + grow)).normalized() * side
			var dm: float = deg.call((p0 + p1) * 0.5)
			var nrm := (along_dir(dm) * g.x + Vector3.UP * g.y).normalized()
			var q := [place.call(p0, face_r), place.call(p1, face_r), place.call(p1, R + 0.04), place.call(p0, R + 0.04)]
			var l := p0.distance_to(p1)
			piece.flat(q, nrm, [Vector2(0, 0), Vector2(l, 0), Vector2(l, -ARCH_D), Vector2(0, -ARCH_D)])
	# the keystone
	box(piece, at(R - ARCH_D - 0.06, a, spring + ARCH_RISE + ARCH_BAND * 0.45) + out_dir(a) * 0.12,
		Vector3(0.62, ARCH_BAND + 0.42, ARCH_D + 0.3), deg_to_rad(a))

## A stepped corbel on the wall at `a` under the rib whose underside meets
## the wall at `y_top` (the underside of the gallery above).
static func _corbel(piece: Piece, a: float, y_top: float) -> void:
	var R := Layout.R_WALL
	var w := rad_to_deg(0.42 / R)
	var y := y_top - RIB_WALL
	ring_box(piece, a - w, a + w, R - 0.5, R + 0.05, y - 0.45, y)
	var w2 := rad_to_deg(0.34 / R)
	ring_box(piece, a - w2, a + w2, R - 0.32, R + 0.05, y - 0.95, y - 0.45)
	var w3 := rad_to_deg(0.26 / R)
	ring_box(piece, a - w3, a + w3, R - 0.16, R + 0.05, y - 1.35, y - 0.95)

## A barred cell cut into the wall at `a` in the band whose floor is `y0`:
## its sill, jambs, back and head (dark stone), a lintel over it.
static func _cell(pieces: Array, b: int, a: float, y0: float) -> void:
	var R := Layout.R_WALL
	var half := rad_to_deg(CELL_HALF / R)
	var sill := y0 + CELL_SILL
	var top := sill + CELL_H
	var inside := Piece.new(at(R + CELL_DEEP * 0.5, a, (sill + top) * 0.5))
	var back := R + CELL_DEEP
	# the back, seen from the shaft
	sweep(inside, [Vector2(back, sill), Vector2(back, top)], a - half, a + half, true)
	# the floor and the head of the cell
	_ring_flat(inside, a - half, a + half, R, back, sill, true)
	_ring_flat(inside, a - half, a + half, R, back, top, false)
	# the jambs
	var jamb := [Vector2(R, sill), Vector2(back, sill), Vector2(back, top), Vector2(R, top)]
	cap(inside, jamb, a - half, 1.0)
	cap(inside, jamb, a + half, -1.0)
	_add(pieces, "dark", inside)
	# the lintel and the sill stone, proud of the wall
	var trim := Piece.new(at(R, a, top))
	var hw := rad_to_deg((CELL_HALF + 0.3) / R)
	ring_box(trim, a - hw, a + hw, R - 0.2, R + 0.05, top, top + 0.42)
	ring_box(trim, a - hw * 0.94, a + hw * 0.94, R - 0.16, R + 0.05, sill - 0.2, sill)
	_add(pieces, "trim", trim)

## The doorway from the barrow chamber onto ring 0: jambs and a great lintel.
static func _doorway(pieces: Array) -> void:
	var R := Layout.R_WALL
	var y0 := Layout.TOP
	var trim := Piece.new(at(R, 0.0, y0 + Layout.DOOR_H * 0.5))
	var half := 360.0 / Layout.SEGMENTS * 0.5
	var jw := rad_to_deg(0.5 / R)
	for s: float in [-1.0, 1.0]:
		var c := s * (half - jw)
		ring_box(trim, c - jw, c + jw, R - 0.3, R + 1.5, y0, y0 + Layout.DOOR_H)
	var lw := rad_to_deg(0.6 / R)
	ring_box(trim, -half - lw, half + lw, R - 0.36, R + 1.5, y0 + Layout.DOOR_H, y0 + Layout.DOOR_H + 0.9)
	_add(pieces, "trim", trim)

## Gallery `i`: its slabs, their moulded edge and underside, the ribs, the
## balustrade, broken edges where it fell.
static func _gallery(i: int, pieces: Array, balusters: Array) -> void:
	var y := Layout.ring_y(i)
	var under := y - Layout.FLOOR_T
	var seg := 360.0 / Layout.SEGMENTS
	var R0 := Layout.R_VOID
	for k in Layout.SEGMENTS:
		var a := k * seg
		var a0 := a - seg * 0.5
		var a1 := a + seg * 0.5
		var in_ramp := Layout._in_span(a, float(Layout.RAMP_START[i]), Layout.RAMP_SPAN)
		var fell := dropped(i, a)
		var outer := Layout.RAMP_INNER if in_ramp else ((R0 + Layout.R_WALL) * 0.5 if fell else Layout.R_WALL)
		var slab := Piece.new(at((R0 + outer) * 0.5, a, y))
		_ring_flat(slab, a0, a1, R0, outer, y, true)
		_add(pieces, "floor", slab)
		var stone := Piece.new(at((R0 + outer) * 0.5, a, under))
		_ring_flat(stone, a0, a1, R0, outer, under, false)
		if outer < Layout.R_WALL - 0.01:
			# the cut edge: a ramp's trench or where the gallery broke away
			sweep(stone, [Vector2(outer, y), Vector2(outer, under - (0.0 if in_ramp else 0.35))], a0, a1, true)
		_add(pieces, "wall", stone)
		# the moulded edge over the void
		var edge := Piece.new(at(R0, a, under))
		sweep(edge, [Vector2(R0 + 0.14, under - 0.07), Vector2(R0 - 0.06, under - 0.02), Vector2(R0 - 0.06, y - 0.38),
			Vector2(R0 - 0.16, y - 0.3), Vector2(R0 - 0.16, y - 0.12), Vector2(R0 - 0.03, y - 0.12),
			Vector2(R0 - 0.03, y)], a0, a1, true)
		_add(pieces, "trim", edge)
		# a rib under every even segment that stands whole
		if k % 2 == 0 and not fell and not in_ramp:
			var rib := Piece.new(at(17.0, a, under - 0.6))
			var prof: Array = []
			var n := 10
			for j in n + 1:
				var u := float(j) / n
				var r := lerpf(Layout.R_WALL + 0.02, R0 + 0.3, u)
				var depth := lerpf(RIB_WALL, RIB_EDGE, 1.0 - pow(1.0 - u, 2.2))
				prof.append(Vector2(r, under - depth))
			var closed: Array = [Vector2(Layout.R_WALL + 0.02, under + 0.01)]
			closed.append_array(prof)
			closed.append(Vector2(R0 + 0.3, under + 0.01))
			var w := rad_to_deg(RIB_W * 0.5 / 17.0)
			sweep(rib, closed, a - w, a + w, true)
			var cap_prof := closed.duplicate()
			cap(rib, cap_prof, a - w, -1.0)
			cap(rib, cap_prof, a + w, 1.0)
			_add(pieces, "trim", rib)
		# the balustrade where the server's parapet stands
		if not Layout.dock_gap(i, a):
			var bal := Piece.new(at(R0 + 0.25, a, y + 0.8))
			var pr0 := R0 - 0.02
			var pr1 := R0 + 0.52
			ring_box(bal, a0, a1, pr0, pr1, y, y + PLINTH_H)
			var rail_y := y + Layout.PARAPET_H - RAIL_H
			sweep(bal, [Vector2(pr0 + 0.04, rail_y), Vector2(pr0 - 0.04, rail_y + 0.08), Vector2(pr0 - 0.04, rail_y + 0.2),
				Vector2(pr0 + 0.1, Layout.PARAPET_H + y), Vector2(pr1 - 0.1, Layout.PARAPET_H + y),
				Vector2(pr1 + 0.04, rail_y + 0.2), Vector2(pr1 + 0.04, rail_y + 0.08), Vector2(pr1 - 0.04, rail_y)], a0, a1, true)
			_ring_flat(bal, a0, a1, pr0 + 0.04, pr1 - 0.04, rail_y, false)
			# a post where each segment begins (and at a gap's far side)
			for edge_deg in [a0, a1]:
				if edge_deg == a1 and not Layout.dock_gap(i, a1 + seg * 0.5):
					continue
				var pw := rad_to_deg(0.26 / (R0 + 0.25))
				ring_box(bal, edge_deg - pw, edge_deg + pw, pr0 - 0.04, pr1 + 0.04, y + PLINTH_H, rail_y)
			_add(pieces, "trim", bal)
			for j in BALUSTERS:
				var bd := a0 + seg * (float(j) + 0.5) / BALUSTERS
				balusters.append(Transform3D(Basis(Vector3.UP, deg_to_rad(bd)), at(R0 + 0.25, bd, y + PLINTH_H)))

## The baluster's turned profile (radius, y), base to top: 0.97 m between
## the balustrade's plinth and its rail.
static func baluster_profile() -> Array:
	var h := Layout.PARAPET_H - RAIL_H - PLINTH_H
	return [Vector2(0.0, 0.0), Vector2(0.12, 0.0), Vector2(0.12, 0.08), Vector2(0.09, 0.12), Vector2(0.13, h * 0.3),
		Vector2(0.11, h * 0.48), Vector2(0.06, h * 0.62), Vector2(0.06, h * 0.78), Vector2(0.09, h * 0.84),
		Vector2(0.09, h * 0.9), Vector2(0.12, h * 0.93), Vector2(0.12, h), Vector2(0.0, h)]

static func baluster_mesh(material: Material) -> ArrayMesh:
	var p := Piece.new(Vector3.ZERO)
	lathe(p, Vector3.ZERO, baluster_profile(), 8)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, p.arrays())
	mesh.surface_set_material(0, material)
	return mesh

## Ramp `i`'s flight: steps whose treads straddle the server's ramp, on a
## sloping slab with a soffit under it and a string on its open side.
static func _stairs(i: int, pieces: Array) -> void:
	var start := float(Layout.RAMP_START[i])
	var r_in := Layout.RAMP_INNER + 0.05
	var r_out := Layout.R_WALL - 0.04
	var rmid := Layout.RAMP_INNER + Layout.RAMP_W * 0.5 + 0.1
	var y_top := Layout.ring_y(i)
	var drop := Layout.RING_STEP
	var surface := func(deg: float) -> float:
		return y_top - drop * clampf((deg - start) / Layout.RAMP_SPAN, 0.0, 1.0)
	var rise := drop / STEPS_PER_RAMP
	for j in STEPS_PER_RAMP:
		var b0 := start + Layout.RAMP_SPAN * float(j) / STEPS_PER_RAMP
		var b1 := start + Layout.RAMP_SPAN * float(j + 1) / STEPS_PER_RAMP
		var mid := (b0 + b1) * 0.5
		var tread := float(surface.call(mid)) + 0.02
		var step := Piece.new(at(rmid, mid, tread))
		# the tread, a little nosing over the riser below
		ring_box(step, b0 - 0.25, b1, r_in, r_out, tread - rise - 0.05, tread)
		_add(pieces, "trim" if j % 2 == 0 else "trim2", step)
	# the slab under the steps, its soffit and its open side
	var n := 24
	var slab := Piece.new(at(rmid, start + Layout.RAMP_SPAN * 0.5, y_top - drop * 0.5))
	for j in n:
		var b0 := start + Layout.RAMP_SPAN * float(j) / n
		var b1 := start + Layout.RAMP_SPAN * float(j + 1) / n
		var t0 := float(surface.call(b0)) - 0.3
		var t1 := float(surface.call(b1)) - 0.3
		var s0 := t0 - 0.75
		var s1 := t1 - 0.75
		# the soffit
		var q := [at(r_in, b0, s0), at(r_in, b1, s1), at(r_out, b1, s1), at(r_out, b0, s0)]
		var nrm := Vector3.DOWN
		var uvs := []
		for p: Vector3 in q:
			uvs.append(Vector2(p.x, p.z))
		slab.flat(q, nrm, uvs)
		# the open side (the string), from the treads' line to the soffit
		var e0 := float(surface.call(b0)) + 0.05
		var e1 := float(surface.call(b1)) + 0.05
		var arc0 := deg_to_rad(b0) * r_in
		var arc1 := deg_to_rad(b1) * r_in
		slab.quad([at(r_in, b0, e0), at(r_in, b1, e1), at(r_in, b1, s1), at(r_in, b0, s0)],
			[-out_dir(b0), -out_dir(b1), -out_dir(b1), -out_dir(b0)],
			[Vector2(arc0, -e0), Vector2(arc1, -e1), Vector2(arc1, -s1), Vector2(arc0, -s0)], -out_dir((b0 + b1) * 0.5))
	_add(pieces, "trim", slab)

## The columns where the server has its pillars: on a plinth, a moulded base,
## a slightly swelling shaft, a cushion capital and abacus under the rib of
## the gallery over it (broken off where that gallery fell).
static func _columns(pieces: Array) -> void:
	for s: Dictionary in Layout.solids():
		if String(s["kind"]) != "pillar":
			continue
		var xf: Transform3D = s["xform"]
		var foot := xf.origin - Vector3(0, (s["size"] as Vector3).y * 0.5, 0)
		var ring := roundi((Layout.TOP - foot.y) / Layout.RING_STEP)
		var deg := rad_to_deg(atan2(foot.x, foot.z))
		var top := Layout.TOP + Layout.WALL_OVER - 0.4 if ring == 0 else Layout.ring_y(ring - 1) - Layout.FLOOR_T
		var broken := ring >= 1 and (dropped(ring - 1, deg) or ramp_at(ring - 1, deg))
		if broken:
			top = foot.y + 4.6 + fposmod(deg * 0.37, 2.0)
		var col := Piece.new(foot + Vector3(0, 2.0, 0))
		var yaw := deg_to_rad(deg)
		box(col, foot + Vector3(0, 0.25, 0), Vector3(1.3, 0.5, 1.3), yaw)
		var shaft_top := top - (0.0 if broken else 1.05)
		var prof := [Vector2(0.0, 0.5), Vector2(0.6, 0.5), Vector2(0.62, 0.62), Vector2(0.56, 0.72),
			Vector2(0.5, 0.82)]
		var h := shaft_top - foot.y
		for j in range(1, 9):
			var u := float(j) / 8.0
			prof.append(Vector2(0.5 - 0.06 * u + 0.025 * sin(u * PI), 0.82 + (h - 0.82) * u))
		if broken:
			prof.append(Vector2(0.2, h + 0.18))
			prof.append(Vector2(0.0, h - 0.05))
		else:
			prof.append(Vector2(0.48, h + 0.12))
			prof.append(Vector2(0.62, h + 0.3))
			prof.append(Vector2(0.7, h + 0.62))
			prof.append(Vector2(0.0, h + 0.62))
		lathe(col, foot, prof, 14, yaw)
		if not broken:
			box(col, Vector3(foot.x, top - 0.21, foot.z), Vector3(1.4, 0.42, 1.4), yaw)
		_add(pieces, "trim", col)

## The dome over the top gallery: from the wall's head to a crown ring,
## sixteen ribs.
static func _vault(pieces: Array) -> void:
	var y0 := Layout.TOP + Layout.WALL_OVER
	var R := Layout.R_WALL
	var rise := 8.5
	var rings := 10
	var prof: Array = []
	for j in rings + 1:
		var t := float(j) / rings
		var ang := t * PI * 0.5
		prof.append(Vector2(maxf(R * cos(ang), 1.3), y0 + rise * sin(ang)))
	for q in 8:
		var a0 := q * 45.0
		var shell := Piece.new(at(R * 0.6, a0 + 22.5, y0 + rise * 0.6))
		sweep(shell, prof, a0, a0 + 45.0, true)
		_add(pieces, "wall", shell)
	for q in 16:
		var a := q * 22.5
		var rib := Piece.new(at(R * 0.6, a, y0 + rise * 0.6))
		var inner: Array = []
		for j in rings + 1:
			var t := float(j) / rings
			var ang := t * PI * 0.5
			inner.append(Vector2(maxf((R - 0.45) * cos(ang), 1.3), y0 + (rise - 0.45) * sin(ang) - 0.05))
		var closed: Array = prof.duplicate()
		var rev := inner.duplicate()
		rev.reverse()
		closed.append_array(rev)
		var w := rad_to_deg(0.32 / 12.0)
		sweep(rib, inner, a - w, a + w, true)
		cap(rib, closed, a - w, -1.0)
		cap(rib, closed, a + w, 1.0)
		_add(pieces, "trim", rib)

## The well's floor: slabs round the pool, a dark stone band at its edge.
## Its own pieces (`bottom_*`): it gives way under the Warden (well_mirror.gd).
static func _bottom(pieces: Array) -> void:
	var y := Layout.bottom_y()
	for q in 8:
		var a0 := q * 45.0
		var ring := Piece.new(at(14.0, a0 + 22.5, y))
		_ring_flat(ring, a0, a0 + 45.0, 8.3, Layout.R_WALL, y + 0.002, true)
		_add(pieces, "bottom_floor", ring)
		var band := Piece.new(at(7.9, a0 + 22.5, y))
		_ring_flat(band, a0, a0 + 45.0, 7.5, 8.3, y + 0.004, true)
		_add(pieces, "bottom_dark", band)

## The shaft wall below the floor, down past the mirror under it.
static func _sump(pieces: Array) -> void:
	var y0 := Layout.mirror_y() - 0.8
	var y1 := Layout.bottom_y() + 0.1
	var R := Layout.R_WALL
	var seg := 360.0 / Layout.SEGMENTS
	for k in Layout.SEGMENTS:
		var a := k * seg
		var wall := Piece.new(at(R, a, (y0 + y1) * 0.5))
		sweep(wall, [Vector2(R, y0), Vector2(R, y1)], a - seg * 0.5, a + seg * 0.5, true)
		_add(pieces, "wall", wall)
