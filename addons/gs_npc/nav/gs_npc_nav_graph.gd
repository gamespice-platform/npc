class_name GSNpcNavGraph
extends RefCounted

## A* over a [GSNpcNavData] point graph, plus the funnel a follower actually walks.
## Not NavigationServer3D: code-built maps have nothing to bake, so the data is a graph (see [GSNpcNavData]).
## The adjacency index is built once and reused, since ninety NPCs repathing would otherwise rebuild it per query.

# No log channel: a search. A path that is not found is an answer, asked for several NPCs
# a second, and the caller decides what it means; adopting or refusing the graph for a
# map is logged by GSNpcSpawner.set_nav_data, which is where it enters the process.

var data: GSNpcNavData = null

## Which points this searcher may use and what they cost it.
## Null means no filtering, which is marginally cheaper than a neutral filter; most NPCs have nothing to say.
var filter: GSNpcNavFilter = null

## Whether the last [method find_path] reached the goal or gave up short of it.
## Like Detour's partial result: a brain that cannot tell keeps repathing to something unreachable for ever.
var last_partial: bool = false

## Point index -> Array[int] of neighbouring point indices.
var _adjacency: Dictionary = {}

## How many A* searches have run. For a console command asking why the tick is long.
var searches: int = 0

## How many of those failed to reach the goal.
var failures: int = 0

## One [AStar3D] per filter signature (see [method _native_for]), built on first use.
var _native: Dictionary = {}

## Point index -> [expires_at, factor]: places where a walker stalled, costed up for everybody until they expire.
var _bad: Dictionary = {}

# GSNpcNavLine by path, not name: it names this class back, and a script loop stays in memory for good
# (Godot 4.7). It loads in a static initialiser, on the main thread when this script loads: a script first loaded on a
# WorkerThreadPool task (the first graph copy made by a nav job) left one object behind at exit.
static var _line_script: Script = load("res://addons/gs_npc/nav/gs_npc_nav_line.gd")

## The walker bound for [method can_walk_straight].
var _line: RefCounted = _line_script.new()


## Makes arriving at the point nearest [param at] cost [param factor] times as much until [param until] (the caller's clock), so
## every later search goes round it when it can. Returns the point's index, or -1 when none is within [param radius].
# hot-script: hook the native NPC tick does this itself; the script is for a game that overrides or calls it. Per-tick work here: WRITE IT IN RUST.
func mark_bad(at: Vector3, until: float, factor: float = 6.0, radius: float = 1.5) -> int:
	return GSSimNavSearch.mark_bad(self, at, until, factor, radius)


## Forgets the penalties that ran out by [param now].
# hot-script: hook the native NPC tick does this itself; the script is for a game that overrides or calls it. Per-tick work here: WRITE IT IN RUST.
func expire_bad(now: float) -> void:
	GSSimNavSearch.expire_bad(self, now)


## How many places are costed up right now.
func bad_count() -> int:
	return _bad.size()


func _init(p_data: GSNpcNavData = null) -> void:
	if p_data != null:
		rebuild(p_data)


## Adopts [param p_data] and builds the adjacency index.
func rebuild(p_data: GSNpcNavData) -> GSResult:
	data = p_data
	_adjacency.clear()
	_line.clear()

	if data == null:
		return GSResult.fail(GSError.CODE_INVALID, "No navigation data.")

	var valid := data.validate()

	if not valid.ok:
		return valid.wrap("Navigation data is not usable.")

	GSSimNavSearch.index_edges(self)
	_label_components()
	return GSResult.success(self)


## Which connected piece of the graph each point is in, by flood fill. Filter-blind: an NPC
## whose filter cuts a piece in two still gets the right answer from [method _search], just
## not this shortcut.
var _component: PackedInt32Array = PackedInt32Array()


func _label_components() -> void:
	GSSimNavSearch.label_components(self)


## Whether [param b] can be reached from [param a]: the same connected piece of the graph.
## A game with one-way edges overrides this (directed), and [method _pieces_reached] beside it when its answer is the same
## for every point of a piece (else [method _nearest_in_component] asks it point by point).
func connected(a: int, b: int) -> bool:
	if a < 0 or b < 0 or a >= _component.size() or b >= _component.size():
		return false

	return _component[a] == _component[b]


## Which pieces of [member _component] a point of piece [param label] reaches, [param label] included, for
## [method _nearest_in_component] and [method reaching]. A hook: GameSpice Sim answers for a graph that overrides neither this
## nor [method connected]. Empty means "ask [method connected] point by point", until a subclass overrides this beside it.
func _pieces_reached(_label: int) -> PackedInt32Array:
	return PackedInt32Array()


## For each of [param froms], 1 when it reaches ([method connected]) any of [param tos], else 0: one answer per piece of
## the froms, not per pair (see [GSNpcNavReach]).
func reaching(froms: PackedInt32Array, tos: PackedInt32Array) -> PackedByteArray:
	return GSNpcNavReach.reaching(self, froms, tos)


## The point [param start] reaches nearest [param to]: where a partial path to an unreachable goal ends, the one a full
## search would stop at. [param groups] (a filtered search's [GSNpcNavPieces]) stands in for [method connected] when given.
func _nearest_in_component(start: int, to: Vector3, groups: GSNpcNavPieces = null) -> int:
	return GSNpcNavReach.nearest(self, start, to, groups)


func is_ready() -> bool:
	return data != null and not _adjacency.is_empty()


func neighbours(index: int) -> PackedInt32Array:
	var found: Variant = _adjacency.get(index)
	return found if found is PackedInt32Array else PackedInt32Array()


## A path of world positions from [param from] to [param to], ends included.
## Empty when either end is off the graph or the goal is unreachable, which is not "stand still":
## fall back to steering straight at the target (it often stands where the generator put no point).
# hot-script: hook the native NPC tick does this itself; the script is for a game that overrides or calls it. Per-tick work here: WRITE IT IN RUST.
func find_path(
	from: Vector3,
	to: Vector3,
	snap_radius: float = -1.0,
	allow_partial: bool = false
) -> PackedVector3Array:
	return GSSimNavSearch.find_path(self, from, to, snap_radius, allow_partial)


## One repath asked of [method find_paths]. The answer is written into [member points] and
## [member partial] on the calling thread.
class PathQuery:
	extends GSSimNavPathQuery


## [method find_path] (or [method find_smooth_path]) for every query, [param workers] at a time on [GSParallel],
## each worker on its own native search. Answers equal the one-at-a-time calls; 0 or no
## threads runs inline in order. Updates [member searches] and [member failures]; [member filter] is restored.
func find_paths(queries: Array, workers: int) -> void:
	GSSimNavSearch.find_paths(self, queries, workers)


## The [AStar3D] for [param with]: every point, its arrival weight, filtered points disabled.
## Kept per filter signature (flags, costs, graph size), not per object, because a spawner hands over
## a filter per kind and a game may build a fresh one each search.
func _native_for(with: GSNpcNavFilter) -> AStar3D:
	return GSSimNavLine.build_graph(self, with)


# hot-script: hook the native NPC tick does this itself; the script is for a game that overrides or calls it. Per-tick work here: WRITE IT IN RUST.
func _native_key(with: GSNpcNavFilter) -> String:
	return GSSimNavSearch.filter_key(self, with)


## Whether a path exists at all. Cheaper to ask than to walk the result away.
func is_reachable(from: Vector3, to: Vector3, snap_radius: float = -1.0) -> bool:
	return not find_path(from, to, snap_radius).is_empty()


## Widest a straight-line sample may sit from a point that is missing grid neighbours (beside an obstacle or an
## edge), in grid cells. Points keep the build clearance from an obstacle, so a line 0.75 cell from such a point
## can graze the corner it stands beside; a point with every neighbour has no corner within reach.
var straight_width_ratio: float = 0.75:
	set(value):
		if is_equal_approx(value, straight_width_ratio):
			return
		straight_width_ratio = value
		GSSimNavSearch.forget_legs(self)


## Whether an NPC can walk straight from [param a] to [param b]. A point graph has no polygons to
## raycast, so the corridor is sampled; see [GSNpcNavLine].
func can_walk_straight(a: Vector3, b: Vector3, corridor: float = -1.0) -> bool:
	return GSSimNavSearch.can_walk(self, a, b, corridor, 0.0, 0.0)


## [method can_walk_straight] (this class's, not a subclass's) on the centre line and on both flanks [param flank]
## metres to each side in the ground plane: a body, not a line. A leg under [param min_length] across tests the centre only.
## One native call for all three.
func can_walk_flanked(a: Vector3, b: Vector3, corridor: float, flank: float, min_length: float) -> bool:
	return GSSimNavSearch.can_walk(self, a, b, corridor, flank, min_length)


## Points the straight-line walk at the native walker for the current filter ([param astar] its native search).
func _bind_line(astar: AStar3D) -> void:
	_line.bind(self, astar)


## Drops the walker until the next walk, search or smoothing binds it again. A subclass that
## drops [member _native] (its links or flags changed) calls it, so a stale snapshot never answers.
func _unbind_line() -> void:
	_line.unbind()


## Removes the corners a grid put in a path: from each kept waypoint, drop everything up to the furthest one
## reachable in a line. [param lookahead] bounds the tests; [param horizon] above 0 smooths only the first points.
# hot-script: hook the native NPC tick does this itself; the script is for a game that overrides or calls it. Per-tick work here: WRITE IT IN RUST.
func smooth_path(
	path: PackedVector3Array, corridor: float = -1.0, lookahead: int = 8, horizon: int = 0
) -> PackedVector3Array:
	return GSSimNavSearch.smooth_path(self, path, corridor, lookahead, horizon)


## Whether [method smooth_path] remembers each leg's [method can_walk_straight] answer. A crowd
## chasing one target smooths the same legs over and over; a subclass whose answer changes without
## the graph or the filter changing must turn this off.
var memo_legs: bool = true


## [method find_path] with [method smooth_path] applied. What a follower wants.
# hot-script: hook the native NPC tick does this itself; the script is for a game that overrides or calls it. Per-tick work here: WRITE IT IN RUST.
func find_smooth_path(
	from: Vector3,
	to: Vector3,
	snap_radius: float = -1.0,
	allow_partial: bool = false,
	horizon: int = 0
) -> PackedVector3Array:
	return GSSimNavSearch.find_smooth_path(self, from, to, snap_radius, allow_partial, horizon)


func describe() -> Dictionary:
	return {
		"map": String(data.map_id) if data != null else "-",
		"filtered": filter != null,
		"points": data.point_count() if data != null else 0,
		"edges": data.edge_count() if data != null else 0,
		"searches": searches,
		"failures": failures,
	}
