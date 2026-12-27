class_name GSNpcNavEdits
extends RefCounted
## Manual edits to a map's navigation, kept apart from the generated graph and replayed over it.
##
## An edit names its points by position, so it survives a regenerate wherever the ground it names is still there.
## One whose point is gone is [i]stale[/i]: skipped, reported, and kept in the file until [method forget].
## Replaying is GameSpice Sim's (`GSSimNavEdit`); there is no script twin, so without it no edit is applied.

const DIR := "user://nav_edits"
const NATIVE := &"GSSimNavEdit"

const OP_ADD := 0
const OP_REMOVE := 1
const OP_CONNECT := 2
const OP_DISCONNECT := 3
const OP_FLAG := 4
const OP_UNFLAG := 5
const OP_AREA := 6
const OP_NAMES: Array[String] = ["add", "remove", "connect", "disconnect", "mark", "unmark", "area"]

## Metres up or down a point may have moved between builds and still be the one an edit means.
const UP := 1.2

var map_id: String = ""
## Rows of {k: int, a: [x, y, z], b: [x, y, z], v: int}, in the order made.
var ops: Array[Dictionary] = []
## Which of [member ops] found nothing the last time they were replayed.
var stale: PackedInt32Array = PackedInt32Array()
## Counts every change, so a caller knows whether the graph it holds has them all.
var revision: int = 0


static func native() -> Object:
	return ClassDB.instantiate(NATIVE) if ClassDB.class_exists(NATIVE) else null


# hot-script: menu a nav_* console command or editor request, run when an admin asks
static func file_for(map: String) -> String:
	return "%s/%s.json" % [DIR, map.validate_filename()]


## Reads [param map]'s edits from disk; none when there is no file.
# hot-script: menu a nav_* console command or editor request, run when an admin asks
func open(map: String) -> void:
	map_id = map
	ops.clear()
	stale = PackedInt32Array()
	revision += 1
	var path := file_for(map)

	if not FileAccess.file_exists(path):
		return

	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))

	if parsed is Dictionary and (parsed as Dictionary).get("ops") is Array:
		for row: Variant in (parsed as Dictionary)["ops"]:
			if row is Dictionary and (row as Dictionary).get("a") is Array and (row as Dictionary).get("b") is Array:
				ops.append(row)


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func write() -> Error:
	if ops.is_empty():
		var gone := file_for(map_id)
		return DirAccess.remove_absolute(gone) if FileAccess.file_exists(gone) else OK

	DirAccess.make_dir_recursive_absolute(DIR)
	var file := FileAccess.open(file_for(map_id), FileAccess.WRITE)

	if file == null:
		return FileAccess.get_open_error()

	file.store_string(JSON.stringify({"map": map_id, "ops": ops}))
	file.close()
	GSWeb.sync_filesystem()
	return OK


func add(kind: int, a: Vector3, b: Vector3 = Vector3.ZERO, value: int = 0) -> Error:
	ops.append({"k": kind, "a": [a.x, a.y, a.z], "b": [b.x, b.y, b.z], "v": value})
	revision += 1
	return write()


## Takes the last edit back.
# hot-script: menu a nav_* console command or editor request, run when an admin asks
func undo() -> bool:
	if ops.is_empty():
		return false

	var _last: Dictionary = ops.pop_back()
	stale = PackedInt32Array()
	revision += 1
	var _written := write()
	return true


func clear() -> void:
	ops.clear()
	stale = PackedInt32Array()
	revision += 1
	var _written := write()


## Drops the stale edits of the last replay for good; how many went.
# hot-script: menu a nav_* console command or editor request, run when an admin asks
func forget() -> int:
	var gone := stale.duplicate()
	gone.reverse()

	for i in gone:
		if i < ops.size():
			ops.remove_at(i)

	stale = PackedInt32Array()

	if not gone.is_empty():
		revision += 1
		var _written := write()

	return gone.size()


## A copy of [param base] with the edits replayed; [param base] itself when there are none, or no library.
func apply(base: GSNpcNavData) -> GSNpcNavData:
	stale = PackedInt32Array()
	var tool := native()

	if base == null or ops.is_empty() or tool == null:
		return base

	var kinds := PackedInt32Array()
	var a := PackedVector3Array()
	var b := PackedVector3Array()
	var values := PackedInt32Array()

	for row in ops:
		kinds.append(int(row.get("k", -1)))
		a.append(_point(row["a"]))
		b.append(_point(row["b"]))
		values.append(int(row.get("v", 0)))

	var out := GSNpcNavData.from_cache_bytes(base.to_cache_bytes())
	out.normalise_arrays()
	var got: Dictionary = tool.call(&"apply", out.points, out.areas, out.flags, out.edges, kinds, a, b, values,
		maxf(0.6 * out.spacing(), 0.5), UP)
	out.points = got["points"]
	out.areas = got["areas"]
	out.flags = got["flags"]
	out.edges = got["edges"]
	stale = got["stale"]

	# A cut link must also stop a straight line across it, or smoothing walks what was disconnected.
	var cut := PackedVector3Array()

	for row in ops:
		if int(row.get("k", -1)) == OP_DISCONNECT:
			cut.append(_point(row["a"]))
			cut.append(_point(row["b"]))

	out.remember_cut_edges(cut)
	out.invalidate_index()
	return out


func describe(i: int) -> String:
	var row := ops[i]
	var kind := int(row.get("k", -1))
	var line := "%d: %s %s" % [i, OP_NAMES[kind] if kind >= 0 and kind < OP_NAMES.size() else "?", _point(row["a"])]

	if kind == OP_CONNECT or kind == OP_DISCONNECT:
		line += " - %s" % _point(row["b"])
	elif kind >= OP_FLAG:
		line += " %d" % int(row.get("v", 0))

	return line + (" (stale)" if stale.has(i) else "")


static func _point(xyz: Array) -> Vector3:
	return Vector3(float(xyz[0]), float(xyz[1]), float(xyz[2])) if xyz.size() >= 3 else Vector3.ZERO
