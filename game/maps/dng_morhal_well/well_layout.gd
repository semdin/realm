extends RefCounted

## The Morhal Well's solids: the one description both the drawn map
## (dng_morhal_well.gd) and the server's pack (tools/world_export/
## layout_export.gd -> realm_worldc build) are made from, so every floor a
## body stands on is drawn where the server holds it.
##
## A round shaft dug into the earth under the Morhal Warden's barrow: six
## ring galleries around an open void, each 12 m below the last, joined by
## ramps that wind down along the shaft wall. Coordinates are copy-local
## (the server keeps the copies `instance_stride` apart; the drawn scene stands
## at the copy's offset): the shaft's axis is x = z = 0, angles are measured
## from +z toward +x (the barrow chamber and the way in lie at 0 degrees, +z).
##
##   barrow chamber   z 21 .. 39 on ring 0 (y TOP)    the way in and out
##   ring 0 .. 4      galleries r 13 .. 21, y TOP - 12 i
##   ring 5           the floor of the well (y TOP - 60), the Warden's pool:
##                    a gate (`floor`) that gives way under him
##   mirror           the still black water MIRROR_DROP under it, where the
##                    fight with the Warden ends
##   ramp i           ring i -> ring i + 1, along the wall (r 17.5 .. 21),
##                    descending with the angle over RAMP_SPAN degrees
##   drops            outer half of the gallery broken away: a fall to the
##                    ring below
##   pillars          cover on the galleries (the Gaze cannot see through)
##   cages            where the lifts will run (drawn only, for now)
##
## Every solid is {kind, xform (Transform3D, unscaled), size (full
## extents)}: a box.

const TOP := 2300.0
const RING_STEP := 12.0
## Galleries 0..4; ring 5 is the floor of the well.
const GALLERIES := 5
const R_VOID := 13.0
const R_WALL := 21.0
const WALL_T := 1.5
## The shaft wall reaches this far over the top gallery (the barrow's vault
## springs from it).
const WALL_OVER := 9.0
const SEGMENTS := 32
const FLOOR_T := 0.8
const PARAPET_H := 1.6
const PARAPET_T := 0.5
## The ramp band along the wall and the inner edge of a gallery cut for it.
const RAMP_INNER := 17.5
const RAMP_W := 3.3
## A ramp's sweep (degrees, a whole number of segments) and its pieces.
const RAMP_SPAN := 67.5
const RAMP_PIECES := 12
const RAMP_T := 0.5
## Where each ramp starts (degrees, on a segment's edge: the gallery is cut
## for whole segments, so a ramp starting mid-segment leaves a pit before it):
## the way down winds round the shaft, a long walk round every gallery.
const RAMP_START := [129.375, 331.875, 129.375, 331.875, 129.375]
## Broken gallery (ring, first segment angle, segments): a fall to the next.
const DROPS := [[1, 247.5, 2], [2, 292.5, 2], [3, 67.5, 2]]
## The lifts (angle, upper ring, lower ring): the cage hangs in the void
## CAGE_R from the axis, its door at the parapet's gap (one parapet segment,
## centred on the angle). maps.json map `lifts` carries the same numbers for
## the server (center = at(CAGE_R, angle), yaw = angle, the counterweight's
## hook at hook_point).
const CAGES := [[90.0, 1, 2], [270.0, 3, 4]]
## The mirror under the well's floor, this far below it.
const MIRROR_DROP := 4.0
const CAGE_R := 11.65
const CAGE_HALF := 1.3
## The barrow chamber the way in opens from.
const CHAMBER_HALF_X := 6.0
const CHAMBER_Z := Vector2(22.5, 39.0)
const CHAMBER_H := 7.0
const DOOR_H := 5.5

static func ring_y(i: int) -> float:
	return TOP - RING_STEP * i

static func bottom_y() -> float:
	return ring_y(GALLERIES)

static func mirror_y() -> float:
	return bottom_y() - MIRROR_DROP

static func at(r: float, degrees: float, y: float) -> Vector3:
	var a := deg_to_rad(degrees)
	return Vector3(r * sin(a), y, r * cos(a))

## A box whose local +z points out from the axis at `degrees`.
static func radial(r: float, degrees: float, y: float, size: Vector3, kind: String) -> Dictionary:
	var basis := Basis(Vector3.UP, deg_to_rad(degrees))
	return {"kind": kind, "xform": Transform3D(basis, at(r, degrees, y)), "size": size}

static func _seg_angle(k: int) -> float:
	return k * 360.0 / SEGMENTS

static func _in_span(degrees: float, start: float, span: float) -> bool:
	var d := fposmod(degrees - start, 360.0)
	return d < span - 0.01

static func _tangent(r: float) -> float:
	return 2.0 * r * tan(PI / SEGMENTS)

static func solids() -> Array:
	var out: Array = []
	var step := 360.0 / SEGMENTS
	var wall_r := R_WALL + WALL_T * 0.5
	var wall_lo := mirror_y() - 2.0
	var wall_hi := TOP + WALL_OVER
	# The shaft wall: full height, but for the doorway onto ring 0.
	for k in SEGMENTS:
		var a := _seg_angle(k)
		var w := _tangent(wall_r) + 0.15
		if k == 0:
			out.append(radial(wall_r, a, (wall_lo + TOP) * 0.5, Vector3(w, TOP - wall_lo, WALL_T), "wall"))
			out.append(radial(wall_r, a, (TOP + DOOR_H + wall_hi) * 0.5, Vector3(w, wall_hi - TOP - DOOR_H, WALL_T), "wall"))
		else:
			out.append(radial(wall_r, a, (wall_lo + wall_hi) * 0.5, Vector3(w, wall_hi - wall_lo, WALL_T), "wall"))
	# The galleries.
	for i in GALLERIES:
		var y := ring_y(i)
		for k in SEGMENTS:
			var a := _seg_angle(k)
			var in_ramp := _in_span(a, RAMP_START[i], RAMP_SPAN)
			var dropped := false
			for d: Array in DROPS:
				if int(d[0]) == i and _in_span(a, float(d[1]), step * int(d[2])):
					dropped = true
			if in_ramp or dropped:
				# only the inner part stands: the ramp (or the fall) runs past
				var outer := RAMP_INNER if in_ramp else (R_VOID + R_WALL) * 0.5
				out.append(radial((R_VOID + outer) * 0.5, a, y - FLOOR_T * 0.5,
					Vector3(_tangent(outer) + 0.1, FLOOR_T, outer - R_VOID), "floor"))
			else:
				out.append(radial((R_VOID + R_WALL) * 0.5, a, y - FLOOR_T * 0.5,
					Vector3(_tangent(R_WALL) + 0.1, FLOOR_T, R_WALL - R_VOID), "floor"))
			# the parapet over the void: no way down but the ramps and the falls
			# (and the cages, docked at its gaps)
			var pr := R_VOID + PARAPET_T * 0.5
			if not dock_gap(i, a):
				out.append(radial(pr, a, y + PARAPET_H * 0.5, Vector3(_tangent(pr) + 0.1, PARAPET_H, PARAPET_T), "parapet"))
			# a pillar every fourth segment, out of the ramps and falls, and
			# clear of the ramp from the gallery above (its tail passes a
			# pillar's height over this floor) and of where it lands
			var under := i > 0 and _in_span(a, RAMP_START[i - 1], RAMP_SPAN + 16.0)
			if k % 4 == 2 and not in_ramp and not dropped and not under:
				out.append(radial(19.3, a, y + 1.6, Vector3(1.2, 3.2, 1.2), "pillar"))
		out.append_array(ramp(i))
	# The floor of the well: one gate (it gives way under the Warden), and
	# under it the mirror, a disc of crossed boards, every corner in the
	# wall.
	var by := bottom_y()
	out.append({"kind": "gate:floor", "xform": Transform3D(Basis(), Vector3(0.0, by - 0.5, 0.0)),
		"size": Vector3(2.0 * R_WALL, 1.0, 2.0 * R_WALL)})
	for k in SEGMENTS / 2:
		out.append(radial(0.0, _seg_angle(k), mirror_y() - 0.5, Vector3(_tangent(R_WALL), 1.0, 2.0 * R_WALL), "floor"))
	out.append_array(chamber())
	return out

## Whether ring `i`'s parapet segment at `degrees` is a cage's door.
static func dock_gap(i: int, degrees: float) -> bool:
	for c: Array in CAGES:
		if (i == int(c[1]) or i == int(c[2])) and absf(angle_difference(deg_to_rad(degrees), deg_to_rad(float(c[0])))) < 0.01:
			return true
	return false

## Where cage `c`'s counterweight hangs: on its upper gallery, one segment on
## from the door, near the parapet.
static func hook_point(c: Array) -> Vector3:
	return at(14.6, float(c[0]) + 360.0 / SEGMENTS, ring_y(int(c[1])))

## Ramp `i`: from ring i down to ring i + 1 along the wall, in pieces whose
## tops meet on the descending line.
static func ramp(i: int) -> Array:
	var out: Array = []
	var r := RAMP_INNER + RAMP_W * 0.5 + 0.1
	var start := float(RAMP_START[i])
	var piece := RAMP_SPAN / RAMP_PIECES
	var drop := RING_STEP / RAMP_PIECES
	for j in RAMP_PIECES:
		var p0 := at(r, start + piece * j, ring_y(i) - drop * j)
		var p1 := at(r, start + piece * (j + 1), ring_y(i) - drop * (j + 1))
		var along := (p1 - p0).normalized()
		var up := (Vector3.UP - along * Vector3.UP.dot(along)).normalized()
		var side := along.cross(up).normalized()
		var basis := Basis(along, up, side)
		var center := (p0 + p1) * 0.5 - up * RAMP_T * 0.5
		out.append({"kind": "ramp", "xform": Transform3D(basis, center),
			"size": Vector3(p0.distance_to(p1) + 0.12, RAMP_T, RAMP_W)})
	return out

## The barrow chamber the way in opens from (outside the wall at 0 degrees).
static func chamber() -> Array:
	var out: Array = []
	var z0 := R_WALL - 0.2
	var z1 := CHAMBER_Z.y
	var zc := (z0 + z1) * 0.5
	var y := TOP
	out.append({"kind": "floor", "xform": Transform3D(Basis(), Vector3(0.0, y - FLOOR_T * 0.5, zc)),
		"size": Vector3(CHAMBER_HALF_X * 2.0 + 1.0, FLOOR_T, z1 - z0)})
	for side in [-1.0, 1.0]:
		out.append({"kind": "wall", "xform": Transform3D(Basis(), Vector3(side * (CHAMBER_HALF_X + 0.5), y + CHAMBER_H * 0.5, (CHAMBER_Z.x + z1) * 0.5)),
			"size": Vector3(1.0, CHAMBER_H, z1 - CHAMBER_Z.x + 1.0)})
	out.append({"kind": "wall", "xform": Transform3D(Basis(), Vector3(0.0, y + CHAMBER_H * 0.5, z1 + 0.5)),
		"size": Vector3(CHAMBER_HALF_X * 2.0 + 2.0, CHAMBER_H, 1.0)})
	return out

## The spawn (in the barrow chamber, facing the shaft) and the ways out.
static func spawn_point() -> Vector3:
	return Vector3(0.0, TOP + 0.5, 32.0)

static func exit_point() -> Vector3:
	return Vector3(0.0, TOP + 0.5, 36.5)

static func reward_exit_point() -> Vector3:
	return Vector3(0.0, mirror_y() + 0.5, -16.0)
