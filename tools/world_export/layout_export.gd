extends SceneTree

## The server-side export of a map described in code in this project (no old
## game behind it): its layout script's solids written as the export
## realm_worldc build reads (the same JSON world_export.gd writes from the old
## server, every solid a static box on the world layer), so the pack and the
## drawn map come from one description.
##
##   godot --headless --path game -s <abs>/tools/world_export/layout_export.gd -- \
##       --map dng_morhal_well --out <abs export dir>
##   realm_worldc build <export dir> world/maps content/data dng_morhal_well
##
## Layouts (map -> script with a static solids()):
const LAYOUTS := {
	"dng_morhal_well": "res://maps/dng_morhal_well/well_layout.gd",
}

func _initialize() -> void:
	var map := ""
	var out := ""
	var args := OS.get_cmdline_user_args()
	for i in args.size() - 1:
		match args[i]:
			"--map": map = args[i + 1]
			"--out": out = args[i + 1]
	if not LAYOUTS.has(map) or out == "":
		printerr("layout_export: --map <%s> --out <dir>" % ", ".join(LAYOUTS.keys()))
		quit(2)
		return
	var layout: GDScript = load(LAYOUTS[map])
	var colliders: Array = []
	var counts := {}
	for s: Dictionary in layout.call("solids"):
		var kind := String(s["kind"])
		counts[kind] = int(counts.get(kind, 0)) + 1
		var t: Transform3D = s["xform"]
		var size: Vector3 = s["size"]
		# a gate (kind "gate:<id>") is named as the old greybox named its
		# portcullis, so realm_worldc keeps it out of the static world
		var leaf := ("Gate_%s" % kind.substr(5)) if kind.begins_with("gate:") else "%s_%d" % [kind, counts[kind]]
		colliders.append({
			"kind": "static", "layer": 1, "path": "/root/Layout/%s/%s" % [map, leaf],
			"shape": {"type": "box", "size": [size.x, size.y, size.z]},
			"xform": [t.basis.x.x, t.basis.x.y, t.basis.x.z, t.basis.y.x, t.basis.y.y, t.basis.y.z,
				t.basis.z.x, t.basis.z.y, t.basis.z.z, t.origin.x, t.origin.y, t.origin.z],
		})
	var doc := {"map": map, "source": "layout %s (%s)" % [LAYOUTS[map], Time.get_datetime_string_from_system(true)],
		"colliders": colliders, "ruled": [], "skipped": [], "staircases": [], "terrain": [], "triggers": [], "water": []}
	DirAccess.make_dir_recursive_absolute(out)
	var f := FileAccess.open(out.path_join(map + ".json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(doc, " "))
	f.close()
	FileAccess.open(out.path_join(map + ".bin"), FileAccess.WRITE).close()
	print("layout_export: %s -> %d boxes %s" % [map, colliders.size(), counts])
	quit(0)
