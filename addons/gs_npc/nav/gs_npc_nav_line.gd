class_name GSNpcNavLine
extends RefCounted

## Straight-line walkability over a [GSNpcNavGraph]: the sampled corridor test, the prune's cut edges
## indexed by cell, and the neighbour-sector check. Holds only caches; the graph passes itself in,
## so there is no reference cycle. [method GSNpcNavGraph.can_walk_straight] is the public door.

## Neighbours a point has when every cell round it is walkable (the grid's eight).
const FULL_NEIGHBOURS := 8
## No cut edges in a cell. Read only.
const _NO_CUTS: Array = []

## Whether an NPC can walk straight from [param a] to [param b].
## A point graph has no polygons to raycast, so the corridor is sampled. Stricter than a raycast at a
## doorway, deliberately: a wrong "yes" walks into a wall, a wrong "no" costs one corner.
func can_walk_straight(g: GSNpcNavGraph, a: Vector3, b: Vector3, corridor: float = -1.0) -> bool:
	if not g.is_ready():
		return false

	if _native_line != null and _native_filter == g.filter:
		return _native_line.walk(a, b, corridor, g.straight_width_ratio)

	return script_walk(g, a, b, corridor)


## [method can_walk_straight] on the centre line and on both flanks [param flank] metres to each side in the
## ground plane (a body, not a line); a leg under [param min_length] across tests the centre only.
func can_walk_flanked(
	g: GSNpcNavGraph, a: Vector3, b: Vector3, corridor: float, flank: float, min_length: float
) -> bool:
	if not g.is_ready():
		return false

	if _native_line != null and _native_filter == g.filter:
		return _native_line.walk_flanked(a, b, corridor, g.straight_width_ratio, flank, min_length)

	if not can_walk_straight(g, a, b, corridor):
		return false

	var along := b - a
	along.y = 0.0

	if along.length() < min_length:
		return true

	var side := Vector3(-along.z, 0.0, along.x).normalized() * flank
	return can_walk_straight(g, a + side, b + side, corridor) and can_walk_straight(g, a - side, b - side, corridor)


## The script walk: the specification [code]GSSimNavLine[/code] answers to the bit, and the answer with no library,
## on the web build or with [member GSNpcNavBuilder.native_nav] off.
func script_walk(g: GSNpcNavGraph, a: Vector3, b: Vector3, corridor: float = -1.0) -> bool:
	if not g.is_ready():
		return false

	var width := g.data.point_radius if corridor < 0.0 else corridor
		# No wider than three quarters of a cell: at the point radius a sample beside a corner snapped to a
		# point across it and smoothing cut corners the graph goes round.
	if g.data.grid_spacing > 0.0:
		width = minf(width, g.data.grid_spacing * 0.75)
	var distance := a.distance_to(b)

	if distance <= 0.001:
		return true

	if crosses_cut(g, a, b):
		return false

		# Connectivity, not proximity: "every sample is near some point" passes through a wall thin enough
		# to have points on both sides. The builder refused to connect points across an obstacle, so ask
		# whether the line stays inside the edges it drew; that is exact rather than a threshold.
	var step := maxf(g.data.spacing() * 0.4, 0.05)
	var steps := maxi(int(ceil(distance / step)), 1)

	var previous := g._nearest_passable(a, width)
	if previous < 0 or not sample_clear(g, a, previous):
		return false

	for i in range(1, steps + 1):
		var probe := a.lerp(b, float(i) / float(steps))
		var current := g._nearest_passable(probe, width)

		if current < 0 or not sample_clear(g, probe, current):
			return false

		if current == previous:
			continue

		# Sampled at under half a cell, so the nearest point can only move to a
		# neighbouring cell. If it moved somewhere the builder refused to connect,
		# the line crossed something.
		if not are_neighbours(g, previous, current):
			return false

		previous = current

	return true


const NATIVE_CLASS := &"GSSimNavLine"
## Where a filter's walker lives: on that filter's [AStar3D], so whatever rebuilds the native search (a new
## filter, flags, links) drops the walker with it, as it drops the leg memo.
const _NATIVE_META := &"gs_line"

## GameSpice Sim's walker for [member _native_filter] (an object with [code]walk[/code]), or null: the script walks.
## Untyped so the call dispatches without the class existing at compile time.
var _native_line: Variant = null
var _native_filter: GSNpcNavFilter = null


## Whether the native walk may run: the library is loaded and [code]npc_native_nav[/code] is on.
static func native_available() -> bool:
	return GSNpcNavBuilder.native_nav and ClassDB.class_exists(NATIVE_CLASS)


## Points [method can_walk_straight] at the native walker for the graph's current filter, loading its snapshot
## the first time. [param astar] is that filter's native search. Main thread only, with no path worker running:
## [method GSNpcNavGraph.find_paths] binds per filter group before its tasks start, and the leg memo on its way in.
## Never with [member GSNpcNavGraph.memo_legs] off: an answer that changes under a fixed filter has no snapshot.
func bind(g: GSNpcNavGraph, astar: AStar3D) -> void:
	if astar == null or not g.use_native_search or not g.memo_legs or not native_available():
		unbind()
		return

	# has_meta first: get_meta with a null default still logs an error when the key is missing.
	var walker: Variant = astar.get_meta(_NATIVE_META) if astar.has_meta(_NATIVE_META) else null

	if walker == null:
		walker = _load_native(g)
		astar.set_meta(_NATIVE_META, walker if walker != null else false)

	if not (walker is RefCounted):
		unbind()
		return

	_native_line = walker
	_native_filter = g.filter


## Back to the script walk until the next [method bind]. A graph that drops its native searches calls it.
func unbind() -> void:
	_native_line = null
	_native_filter = null


## Whether [method can_walk_straight] answers natively for the graph's filter right now.
func is_native(g: GSNpcNavGraph) -> bool:
	return _native_line != null and _native_filter == g.filter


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


var _cut_index: Dictionary = {}
## Cells with a cut segment in them or in the eight round them: a line sample elsewhere has nothing to test.
var _cut_near: Dictionary = {}
var _cut_indexed := false
var _surrounded_memo: Dictionary = {}
## [method GSNpcNavGraph.find_paths] smooths on worker threads, and they share the sector memo.
var _memo_lock := Mutex.new()


## Builds the cut index now. [method GSNpcNavGraph.find_paths] calls it before its workers start:
## built lazily on two threads at once, one read a half-filled dictionary and the engine crashed.
func prepare(g: GSNpcNavGraph) -> void:
	if not _cut_indexed:
		_index_cuts(g)


## Whether the line a to b crosses an edge the data's prune cut (physics said a body cannot use it).
## Indexed by cell on first use; a line only meets the segments in the cells it passes through.
func crosses_cut(g: GSNpcNavGraph, a: Vector3, b: Vector3) -> bool:
	if not _cut_indexed:
		_index_cuts(g)

	if _cut_index.is_empty():
		return false

	var cut := g.data.cut_edges()
	var cell := _cut_size(g)
	var steps := maxi(int(ceil(a.distance_to(b) / cell)), 1)
	var seen: Dictionary = {}  # perf-lint: allow alloc smoothing calls this from worker threads, so no shared buffer

	for i in steps + 1:
		var at := a.lerp(b, float(i) / steps)
		var home := _cut_cell(g, at)

		if not _cut_near.has(home):
			continue

		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var key := Vector2i(home.x + dx, home.y + dz)

				if seen.has(key):
					continue

				seen[key] = true

				for k: int in _cut_index.get(key, _NO_CUTS):
					if _segments_cross(a, b, cut[k], cut[k + 1]):
						return true

	return false


func _index_cuts(g: GSNpcNavGraph) -> void:
	var all := g.data.cut_edges()
	var index: Dictionary = {}
	var near: Dictionary = {}

	for k in range(0, all.size() - 1, 2):
		var key := _cut_cell(g, (all[k] + all[k + 1]) * 0.5)
		var list: Array = index.get(key, [])
		list.append(k)
		index[key] = list

	for key: Vector2i in index:
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				near[Vector2i(key.x + dx, key.y + dz)] = true

	_cut_index = index
	_cut_near = near
	_cut_indexed = true


func _cut_size(g: GSNpcNavGraph) -> float:
	return maxf(g.data.grid_spacing * 2.0, 1.0)


func _cut_cell(g: GSNpcNavGraph, p: Vector3) -> Vector2i:
	var size := _cut_size(g)
	return Vector2i(floori(p.x / size), floori(p.z / size))


## Whether two segments cross in the ground plane at heights within a metre of each other.
static func _segments_cross(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> bool:
	var r := Vector2(b.x - a.x, b.z - a.z)
	var s := Vector2(d.x - c.x, d.z - c.z)
	var denom := r.cross(s)

	if absf(denom) < 0.00001:
		return false

	var ca := Vector2(c.x - a.x, c.z - a.z)
	var t := ca.cross(s) / denom
	var u := ca.cross(r) / denom

	if t < 0.0 or t > 1.0 or u < 0.0 or u > 1.0:
		return false

	return absf(lerpf(a.y, b.y, t) - lerpf(c.y, d.y, u)) < 1.0


func sample_clear(g: GSNpcNavGraph, at: Vector3, point: int) -> bool:
	if g.data.grid_spacing <= 0.0:
		return true

	if at.distance_to(g.data.points[point]) <= g.data.grid_spacing * g.straight_width_ratio + 0.01:
		return true

	return _surrounded(g, point)


## Whether the point has a neighbour in every 45 degree sector within two cells. A count cannot tell: extended
## links keep it over [constant FULL_NEIGHBOURS] when a wall took the whole west side, and a line may graze that wall.
func _surrounded(g: GSNpcNavGraph, point: int) -> bool:
	_memo_lock.lock()
	var known: Variant = _surrounded_memo.get(point)
	_memo_lock.unlock()

	if known != null:
		return known

	var here := g.data.points[point]
	var reach := g.data.grid_spacing * 2.0
	var seen := 0

	for n in g.neighbours(point):
		var d := g.data.points[n] - here
		d.y = 0.0

		if d.length() <= reach and d.length() > 0.001:
			seen |= 1 << (int(floor((atan2(d.z, d.x) + PI) / (TAU / FULL_NEIGHBOURS))) % FULL_NEIGHBOURS)

	var full := seen == (1 << FULL_NEIGHBOURS) - 1
	_memo_lock.lock()
	_surrounded_memo[point] = full
	_memo_lock.unlock()
	return full


func are_neighbours(g: GSNpcNavGraph, a: int, b: int) -> bool:
	for n in g.neighbours(a):
		if n == b:
			return true
	return false


## Forgets what a rebuilt graph no longer matches.
func clear() -> void:
	unbind()
	_cut_index.clear()
	_cut_near.clear()
	_cut_indexed = false
	_surrounded_memo.clear()
