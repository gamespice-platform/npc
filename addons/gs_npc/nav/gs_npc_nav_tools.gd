class_name GSNpcNavTools
extends RefCounted
## The `nav_*` commands of a map's navigation: one [method run] that a server console and a nav editor both call,
## so the two can never do different things. It runs where the graph is (the server), and a game wires it with
## the callables below.
##
## Edits are written to disk as they are made ([GSNpcNavEdits]) and reach the graph the NPCs walk with
## `nav_save` (or the next load). Positions are `here`, `x y z` or `x,y,z`.

## verb -> help, in the order listed. The console name is `nav_<verb>`.
const COMMANDS := {
	"info": "What graph is loaded, where it is cached, and what edits it has",
	"generate": "Load the map's graph, building it only if the cache is missing or out of date",
	"rebuild": "Delete the cached graph and build it again from the map (edits are kept)",
	"save": "Save the edits and put them into the graph the NPCs use",
	"load": "Read the edits from disk again and apply them",
	"delete_cache": "Delete this map's cached graphs; the next load builds",
	"delete_edits": "Delete every manual edit of this map (then nav_save)",
	"edits": "List the manual edits, stale ones marked",
	"undo": "Take the last edit back",
	"forget_stale": "Drop the edits whose points are no longer in the graph",
	"point": "Describe the nav point nearest [pos]",
	"select": "Select the nav point nearest [pos], for connect, disconnect and path",
	"add": "Add a nav point at [pos] (connect it, or nothing walks to it)",
	"remove": "Remove the nav point nearest [pos]",
	"connect": "Join two points both ways: nav_connect [a] b (a: the selected point)",
	"disconnect": "Cut the link between two points: nav_disconnect [a] b",
	"mark": "Set point attributes: nav_mark crouch|jump|avoid|stop|walk|door|nohide[,...] [pos]",
	"unmark": "Clear point attributes: nav_unmark <attributes> [pos]",
	"area": "Set a point's area id: nav_area <0-31> [pos]",
	"path": "Find a path and report it: nav_path [a] b",
	"check": "Find points cut off from the rest of the graph",
	"window": "The graph around [pos] [range], packed for an editor",
}

const FLAGS := {
	"crouch": GSNpcNavData.Flag.CROUCH, "jump": GSNpcNavData.Flag.JUMP, "avoid": GSNpcNavData.Flag.AVOID,
	"stop": GSNpcNavData.Flag.STOP, "walk": GSNpcNavData.Flag.WALK, "door": GSNpcNavData.Flag.DOOR,
	"nohide": GSNpcNavData.Flag.NO_HIDE,
}

## How far from the position given a point may be and still be the one meant.
const SNAP := 2.5
const WINDOW_POINTS := 200
const LISTED := 12

## () -> GSNpcNavData: the graph as built, without edits. Null before one exists.
var base_fn: Callable
## () -> StringName: the map, naming the edit file.
var map_fn: Callable
## (force: bool) -> GSResult: load the graph again, calling [method applied] on the way; force skips the cache.
var reload_fn: Callable
## () -> int: delete the map's cached graphs; how many files went.
var delete_cache_fn: Callable
## () -> Dictionary: {path, bytes, from_cache, building, progress} as far as the game knows them.
var cache_fn: Callable
## () -> PackedInt32Array: the live graph's one-way links as index pairs (drops, teleports). Optional.
var oneway_fn: Callable
## (from: Vector3, to: Vector3) -> PackedVector3Array: a path on the live graph.
var path_fn: Callable

var edits := GSNpcNavEdits.new()

var _selected := Vector3.INF
var _effective: GSNpcNavData = null
var _effective_base: int = 0
var _effective_revision: int = -1
var _applied_revision: int = -1
var _lines := PackedStringArray()
var _ok := true


## The graph the game should walk, from the one it built: its edits replayed.
func applied(base: GSNpcNavData) -> GSNpcNavData:
	_open()
	var out := edits.apply(base)
	_effective = out
	_effective_base = base.get_instance_id() if base != null else 0
	_effective_revision = edits.revision
	_applied_revision = edits.revision
	return out


## {ok, lines, blob (window only: base64)}. [param here] is where the caller stands, [constant Vector3.INF]
## for nowhere.
# hot-script: menu a nav_* console command or editor request, run when an admin asks
func run(verb: String, args: PackedStringArray, here: Vector3 = Vector3.INF) -> Dictionary:
	_lines = PackedStringArray()
	_ok = true
	_open()
	var out := {}

	if not COMMANDS.has(verb):
		_fail("Unknown nav command: %s" % verb)
	else:
		_run(verb, args, here, out)

	out["ok"] = _ok
	out["lines"] = _lines
	return out


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _open() -> void:
	var map := str(map_fn.call())

	if map != edits.map_id:
		edits.open(map)
		_selected = Vector3.INF
		_effective = null


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _say(line: String) -> void:
	_lines.append(line)


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _fail(line: String) -> void:
	_ok = false
	_lines.append(line)


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _base() -> GSNpcNavData:
	return base_fn.call() as GSNpcNavData


## The graph with every edit so far, rebuilt only when the graph or the edits changed.
# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _graph() -> GSNpcNavData:
	var base := _base()

	if base == null:
		return null

	if _effective == null or _effective_base != base.get_instance_id() or _effective_revision != edits.revision:
		_effective = edits.apply(base)
		_effective_base = base.get_instance_id()
		_effective_revision = edits.revision

	return _effective


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _unsaved() -> bool:
	return _applied_revision != edits.revision


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _oneway() -> PackedInt32Array:
	if _unsaved() or not oneway_fn.is_valid():
		return PackedInt32Array()

	return oneway_fn.call()


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _run(verb: String, args: PackedStringArray, here: Vector3, out: Dictionary) -> void:
	match verb:
		"info":
			_info()
		"generate":
			_reload(false)
		"rebuild":
			_reload(true)
		"save":
			var error := edits.write()

			if error != OK:
				_fail("Could not write the edits: %s" % error_string(error))
			else:
				_reload(false)
		"load":
			edits.open(edits.map_id)
			_reload(false)
		"delete_cache":
			_say("%d cached graph(s) deleted." % int(delete_cache_fn.call()))
		"delete_edits":
			var count := edits.ops.size()
			edits.clear()
			_say("%d edit(s) deleted. nav_save puts the generated graph back." % count)
		"edits":
			var _graph_now := _graph()
			_say("%d edit(s) on %s" % [edits.ops.size(), edits.map_id])

			for i in edits.ops.size():
				_say(edits.describe(i))
		"undo":
			if edits.undo():
				_say("Undone; %d edit(s) left. nav_save applies." % edits.ops.size())
			else:
				_fail("Nothing to undo.")
		"forget_stale":
			var _graph_now := _graph()
			_say("%d stale edit(s) forgotten." % edits.forget())
		_:
			_run_on_graph(verb, args, here, out)


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _run_on_graph(verb: String, args: PackedStringArray, here: Vector3, out: Dictionary) -> void:
	var data := _graph()

	if data == null:
		_fail("No navigation graph yet.")
		return

	var tool := GSNpcNavEdits.native()

	if tool == null:
		_fail("This needs GameSpice Sim 179 or newer.")
		return

	var tokens := Array(args)
	var value := 0

	if verb == "mark" or verb == "unmark":
		for name: String in str(tokens.pop_front()).split(",", false):
			value |= int(FLAGS.get(name, 0))

		if value == 0:
			_fail("Attributes: %s" % ", ".join(FLAGS.keys()))
			return
	elif verb == "area":
		var id := str(tokens.pop_front())

		if not id.is_valid_int() or int(id) < 0 or int(id) > 31:
			_fail("nav_area <0-31> [pos]")
			return

		value = int(id)

	var places: Array[Vector3] = []

	while not tokens.is_empty():
		var at := _place(tokens, here)

		if at == Vector3.INF:
			_fail("A position is `here`, `x y z` or `x,y,z`%s." % ("" if here != Vector3.INF else " (nobody to take `here` from)"))
			return

		places.append(at)

	match verb:
		"check":
			_check(tool, data)
		"window":
			_window(tool, data, args, places[0] if not places.is_empty() else here, out)
		"add":
			var at := places[0] if not places.is_empty() else here

			if at == Vector3.INF:
				_fail("nav_add needs a position.")
			else:
				_edit(GSNpcNavEdits.OP_ADD, at)
				_selected = at
		"path", "connect", "disconnect":
			_run_pair(verb, data, places, here)
		_:
			var i := _nearest(data, places[0] if not places.is_empty() else here)

			if i < 0:
				return

			var p := data.points[i]

			match verb:
				"point":
					_describe(data, i)
				"select":
					_selected = p
					_say("Selected point %d at %s." % [i, p])
				"remove":
					_edit(GSNpcNavEdits.OP_REMOVE, p)
				"mark":
					_edit(GSNpcNavEdits.OP_FLAG, p, Vector3.ZERO, value)
				"unmark":
					_edit(GSNpcNavEdits.OP_UNFLAG, p, Vector3.ZERO, value)
				"area":
					_edit(GSNpcNavEdits.OP_AREA, p, Vector3.ZERO, value)


## The editor's view round [param centre]; a last argument `range=N` says how far.
# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _window(tool: Object, data: GSNpcNavData, args: PackedStringArray, centre: Vector3, out: Dictionary) -> void:
	var reach := 30.0

	if args.size() > 0 and str(args[-1]).begins_with("range="):
		reach = float(str(args[-1]).trim_prefix("range="))

	if centre == Vector3.INF:
		_fail("nav_window needs a position.")
		return

	var blob: PackedByteArray = tool.call(&"window", data.points, data.flags, data.edges, _oneway(), centre, reach, WINDOW_POINTS)
	out["blob"] = Marshalls.raw_to_base64(blob)
	out["total"] = data.point_count()
	out["unsaved"] = _unsaved()


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _run_pair(verb: String, data: GSNpcNavData, places: Array[Vector3], here: Vector3) -> void:
	var from := _selected
	var to := here

	if places.size() >= 2:
		from = places[0]
		to = places[1]
	elif places.size() == 1:
		to = places[0]

	if from == Vector3.INF or to == Vector3.INF:
		_fail("Give two positions, or nav_select one first.")
		return

	var a := _nearest(data, from)
	var b := _nearest(data, to)

	if a < 0 or b < 0:
		return

	if verb == "path":
		var path: PackedVector3Array = path_fn.call(data.points[a], data.points[b])

		if path.is_empty():
			_fail("No path from %s to %s%s." % [data.points[a], data.points[b], " (unsaved edits are not in it)" if _unsaved() else ""])
			return

		var length := 0.0

		for i in range(1, path.size()):
			length += path[i - 1].distance_to(path[i])

		_say("Path: %d legs, %.1f m%s." % [path.size() - 1, length, " (unsaved edits are not in it)" if _unsaved() else ""])
	elif a == b:
		_fail("Those are the same point.")
	else:
		_edit(GSNpcNavEdits.OP_CONNECT if verb == "connect" else GSNpcNavEdits.OP_DISCONNECT, data.points[a], data.points[b])


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _edit(kind: int, a: Vector3, b: Vector3 = Vector3.ZERO, value: int = 0) -> void:
	var error := edits.add(kind, a, b, value)

	if error != OK:
		_fail("Could not write the edit: %s" % error_string(error))
		return

	var _now := _graph()
	_say("%s. nav_save applies it." % edits.describe(edits.ops.size() - 1))


## Takes one position off the front of [param tokens].
# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _place(tokens: Array, here: Vector3) -> Vector3:
	var first := str(tokens.pop_front())

	if first.begins_with("range="):
		return here if here != Vector3.INF else Vector3.ZERO

	if first == "here":
		return here

	var parts: Array = Array(first.split(",", false))

	if parts.size() == 1 and tokens.size() >= 2:
		parts.append(tokens.pop_front())
		parts.append(tokens.pop_front())

	if parts.size() != 3 or not str(parts[0]).is_valid_float() or not str(parts[1]).is_valid_float() or not str(parts[2]).is_valid_float():
		return Vector3.INF

	return Vector3(float(parts[0]), float(parts[1]), float(parts[2]))


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _nearest(data: GSNpcNavData, at: Vector3) -> int:
	if at == Vector3.INF:
		_fail("No position: give one, or `here`.")
		return -1

	var i := data.nearest_point(at, SNAP)

	if i < 0:
		_fail("No nav point within %.1f m of %s." % [SNAP, at])

	return i


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _describe(data: GSNpcNavData, i: int) -> void:
	var marks := PackedStringArray()

	for name: String in FLAGS:
		if data.flags_of(i) & int(FLAGS[name]) != 0:
			marks.append(name)

	var links := data.edges.count(i)
	_say("Point %d at %s: area %d, %d link(s), attributes %s." % [i, data.points[i], data.area_of(i), links,
		", ".join(marks) if not marks.is_empty() else "none"])


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _check(tool: Object, data: GSNpcNavData) -> void:
	var got: Dictionary = tool.call(&"check", data.point_count(), data.edges, _oneway())
	var unreachable: PackedInt32Array = got["unreachable"]
	var trapped: PackedInt32Array = got["trapped"]
	_say("%d point(s) in %d separate piece(s); the main one holds %d.%s" % [data.point_count(), got["pieces"], got["main"],
		" (unsaved edits: one-way links left out)" if _unsaved() else ""])
	_say("%d unreachable from it, %d it can reach but not walk back from." % [unreachable.size(), trapped.size()])

	for list: PackedInt32Array in [unreachable, trapped]:
		for i in list.slice(0, LISTED):
			_say("  %s at %s" % ["unreachable" if list == unreachable else "no way back", data.points[i]])


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _info() -> void:
	var data := _graph()
	var cache: Dictionary = cache_fn.call() if cache_fn.is_valid() else {}

	if data == null:
		_say("%s: no graph yet." % edits.map_id)
	else:
		_say("%s: %d points, %d edges, digest %s." % [edits.map_id, data.point_count(), data.edge_count(), data.source_digest])

	if cache.get("building", false):
		_say("Building: %d%%." % roundi(float(cache.get("progress", 0.0)) * 100.0))

	var path := str(cache.get("path", ""))

	if path.is_empty():
		_say("The disk cache is off.")
	else:
		_say("Cache: %s (%s), this graph was %s." % [ProjectSettings.globalize_path(path),
			"%d KB" % (int(cache.get("bytes", 0)) / 1024) if int(cache.get("bytes", 0)) > 0 else "not written",
			"loaded from it" if cache.get("from_cache", false) else "built"])

	_say("Edits: %d (%d stale)%s, in %s." % [edits.ops.size(), edits.stale.size(), ", not yet saved into the live graph" if _unsaved() else "",
		ProjectSettings.globalize_path(GSNpcNavEdits.file_for(edits.map_id))])


# hot-script: menu a nav_* console command or editor request, run when an admin asks
func _reload(force: bool) -> void:
	var done: GSResult = reload_fn.call(force)

	if done != null and not done.ok:
		_fail(done.error.message)
		return

	var cache: Dictionary = cache_fn.call() if cache_fn.is_valid() else {}

	if cache.get("building", false):
		_say("Building; nav_info shows the progress. The edits go in when it is done.")
	else:
		_info()
