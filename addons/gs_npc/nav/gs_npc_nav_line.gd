class_name GSNpcNavLine
extends RefCounted

## Straight-line walkability over a [GSNpcNavGraph]: the sampled corridor test, the prune's cut edges and the
## neighbour-sector check, all GameSpice Sim's ([code]GSSimNavLine[/code]). Holds only the bound walker; the graph passes
## itself in, so there is no reference cycle. [method GSNpcNavGraph.can_walk_straight] is the public door.

const NATIVE_CLASS := &"GSSimNavLine"
## Where a filter's walker lives: on that filter's [AStar3D], so whatever rebuilds the native search (a new
## filter, flags, links) drops the walker with it, as it drops the leg memo.
const _NATIVE_META := &"gs_line"

## GameSpice Sim's walker for [member _native_filter] (an object with [code]walk[/code]), or null before [method bind].
## Untyped so the call dispatches without the class existing at compile time.
var _native_line: Variant = null
var _native_filter: GSNpcNavFilter = null
## The process frame [member _native_line] was loaded on, for a graph with [member GSNpcNavGraph.memo_legs] off.
var _loaded_frame := -1


## Whether an NPC can walk straight from [param a] to [param b].
## A point graph has no polygons to raycast, so the corridor is sampled. Stricter than a raycast at a
## doorway, deliberately: a wrong "yes" walks into a wall, a wrong "no" costs one corner.
func can_walk_straight(g: GSNpcNavGraph, a: Vector3, b: Vector3, corridor: float = -1.0) -> bool:
	if not _ready_for(g):
		return false

	return _native_line.walk(a, b, corridor, g.straight_width_ratio)


## [method can_walk_straight] on the centre line and on both flanks [param flank] metres to each side in the
## ground plane (a body, not a line); a leg under [param min_length] across tests the centre only.
func can_walk_flanked(
	g: GSNpcNavGraph, a: Vector3, b: Vector3, corridor: float, flank: float, min_length: float
) -> bool:
	if not _ready_for(g):
		return false

	return _native_line.walk_flanked(a, b, corridor, g.straight_width_ratio, flank, min_length)


# Binds on first use. Main thread then; path workers only meet a walker [method GSNpcNavGraph.find_paths] bound.
# With the leg memo off the graph's answers change under one filter, so the snapshot lasts one frame.
func _ready_for(g: GSNpcNavGraph) -> bool:
	if not g.is_ready():
		return false

	if _native_line == null or _native_filter != g.filter or (not g.memo_legs and _loaded_frame != Engine.get_process_frames()):
		g._bind_line(g._native_for(g.filter))

	return _native_line != null


## Points [method can_walk_straight] at the walker for the current filter ([param astar] is its search), loading its
## snapshot the first time (every time with [member GSNpcNavGraph.memo_legs] off). Main thread only, no path worker
## running: [method GSNpcNavGraph.find_paths] binds per filter group before its tasks, the leg memo on its way in.
func bind(g: GSNpcNavGraph, astar: AStar3D) -> void:
	if astar == null:
		unbind()
		return

	if not ClassDB.class_exists(NATIVE_CLASS):
		push_error("GSNpcNavLine needs GameSpice Sim (%s)." % NATIVE_CLASS)
		unbind()
		return

	var walker: Variant = null

	# has_meta first: get_meta with a null default still logs an error when the key is missing.
	if g.memo_legs and astar.has_meta(_NATIVE_META):
		walker = astar.get_meta(_NATIVE_META)

	if walker == null:
		walker = _load_native(g)
		_loaded_frame = Engine.get_process_frames()

		if g.memo_legs:
			astar.set_meta(_NATIVE_META, walker if walker != null else false)

	if not (walker is RefCounted):
		unbind()
		return

	_native_line = walker
	_native_filter = g.filter


## Drops the bound walker until the next [method bind]. A graph that drops its native searches calls it.
func unbind() -> void:
	_native_line = null
	_native_filter = null


# The snapshot for the current filter: which points it may stand on and what g.neighbours says under it.
func _load_native(g: GSNpcNavGraph) -> Variant:
	var n := g.data.points.size()
	var passable := PackedByteArray()
	passable.resize(n)
	var starts := PackedInt32Array()
	starts.resize(n + 1)
	var links := PackedInt32Array()
	var f := g.filter

	for i in n:
		passable[i] = 1 if f == null or f.passes(g.data.area_of(i), g.data.flags_of(i)) else 0
		starts[i] = links.size()
		links.append_array(g.neighbours(i))

	starts[n] = links.size()
	var sim: Object = ClassDB.instantiate(NATIVE_CLASS)

	if sim == null:
		return null

	var cuts := g.data.cut_edges()

	if not sim.load(g.data.points, passable, starts, links, cuts, g.data.point_radius, g.data.grid_spacing):
		return null

	return sim


## Forgets what a rebuilt graph no longer matches.
func clear() -> void:
	unbind()
