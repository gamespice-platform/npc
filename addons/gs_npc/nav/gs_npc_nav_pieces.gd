class_name GSNpcNavPieces
extends RefCounted

## Which piece of a native search's graph each point is in, so [method GSNpcNavGraph.find_path] can tell a
## filtered search's goal is unreachable without searching everything the start reaches to find out.
## An instance is a labelling grouped by piece ([method grouped], [method groups_of]).


## Each point's piece in [param astar] (points 0 to [param count] - 1; -1 a disabled point), the least index of a
## piece naming it, its connections read both ways: labelled by GameSpice Sim ([code]GSSimNavLabels[/code]; every point
## -1 without it). Kept on the search itself, so a rebuilt or copied search has its own; built on its first filtered
## plan, after any links a subclass added to it.
static func of(astar: AStar3D, count: int) -> PackedInt32Array:
	if astar.has_meta(&"gs_pieces"):
		return astar.get_meta(&"gs_pieces")

	var root := PackedInt32Array()

	if ClassDB.class_exists(&"GSSimNavLabels"):
		var sim: Object = ClassDB.instantiate(&"GSSimNavLabels")
		root = sim.of(astar, count)
	else:
		push_error("GSNpcNavPieces: piece labels need GameSpice Sim (gs_sim), which is not loaded.")
		root.resize(count)
		root.fill(-1)

	astar.set_meta(&"gs_pieces", root)
	return root


## The points of each piece: piece [code]p[/code]'s are [member order] from [code]first[p][/code] to [code]first[p + 1][/code], in index order.
## The nearest point of a small piece is then read from its own points, not every point between it and the goal
## (ringing out from a small island to the goal costs 69 ms a plan on gm_balkans).
var labels: PackedInt32Array = PackedInt32Array()
var first: PackedInt32Array = PackedInt32Array()
var order: PackedInt32Array = PackedInt32Array()


## How many points piece [param label] has (0 for one out of range).
func size_of(label: int) -> int:
	if label < 0 or label + 1 >= first.size():
		return 0

	return first[label + 1] - first[label]


## [param p_labels] grouped (a counting sort): a point labelled -1 is in no piece. Labels must be below the point count.
## Sorted by GameSpice Sim; without it no piece has points.
static func grouped(p_labels: PackedInt32Array) -> GSNpcNavPieces:
	var out := GSNpcNavPieces.new()
	out.labels = p_labels
	var sim := GSNpcNavReach.native()

	if sim != null:
		var sorted: Array = sim.grouped(p_labels)
		out.first = sorted[0]
		out.order = sorted[1]

	return out


## [method of], grouped; kept on the search beside it.
static func groups_of(astar: AStar3D, count: int) -> GSNpcNavPieces:
	if astar.has_meta(&"gs_piece_groups"):
		return astar.get_meta(&"gs_piece_groups")

	var out := grouped(of(astar, count))
	astar.set_meta(&"gs_piece_groups", out)
	return out


## Hands [param original]'s pieces to its [param copies] (one per search worker) once it has them, rather than each
## copy labelling its own: 255 ms on a big map.
static func share(original: AStar3D, copies: Array) -> void:
	if not original.has_meta(&"gs_piece_groups"):
		return

	for copy: AStar3D in copies:
		if not copy.has_meta(&"gs_piece_groups"):
			copy.set_meta(&"gs_pieces", original.get_meta(&"gs_pieces"))
			copy.set_meta(&"gs_piece_groups", original.get_meta(&"gs_piece_groups"))
