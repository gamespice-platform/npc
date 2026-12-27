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

## Whether [method find_path] searches with Godot's [AStar3D] (native) rather than the script A* in [method _search]. On by default.
## Measured: on 15-18 thousand points the script search was 3 ms a path and over half the server's tick; native is 0.1 ms.
## The script search stays as the test reference. Equal-cost routes may differ between the two; both are deterministic.
var use_native_search: bool = true

## One [AStar3D] per filter signature (see [method _native_for]), built on first use.
var _native: Dictionary = {}

## Filter signature -> {of, list}: the per-worker copies of [member _native] (see [method find_paths]).
var _copies: Dictionary = {}
const _NO_ENTRY: Dictionary = {}


## Point index -> [expires_at, factor]: places where a walker stalled, costed up for everybody until they expire.
var _bad: Dictionary = {}

# GSNpcNavLine and GSNpcNavSmooth by path, not name: both name this class back, and a script loop stays in memory for good
# (Godot 4.7). Both load in static initialisers, on the main thread when this script loads: a script first loaded on a
# WorkerThreadPool task (the first graph copy made by a nav job) left one object behind at exit.
static var _line_script: Script = load("res://addons/gs_npc/nav/gs_npc_nav_line.gd")
static var _smooth_script: Script = load("res://addons/gs_npc/nav/gs_npc_nav_smooth.gd")

## Caches for [method can_walk_straight] and the cut edges.
var _line: RefCounted = _line_script.new()


static func _smooth() -> Script:
	return _smooth_script


## Makes arriving at the point nearest [param at] cost [param factor] times as much until [param until] (the caller's clock), so
## every later search goes round it when it can. Returns the point's index, or -1 when none is within [param radius].
func mark_bad(at: Vector3, until: float, factor: float = 6.0, radius: float = 1.5) -> int:
	if data == null:
		return -1

	var index := data.nearest_point(at, radius)

	if index < 0:
		return -1

	var old := float((_bad[index] as Array)[1]) if _bad.has(index) else 1.0
	_bad[index] = [until, factor]  # perf-lint: allow alloc once per marked point, not per tick
	_apply_bad(index, old, factor)
	return index


## Forgets the penalties that ran out by [param now].
func expire_bad(now: float) -> void:
	for index: int in _bad.keys():
		if float((_bad[index] as Array)[0]) <= now:
			var old := float((_bad[index] as Array)[1])
			var _gone := _bad.erase(index)
			_apply_bad(index, old, 1.0)


## How many places are costed up right now.
func bad_count() -> int:
	return _bad.size()


# The cached searches carry the weight (each has its own filter's cost in it, so scale by the change).
func _apply_bad(index: int, old: float, factor: float) -> void:
	# By object: a copies list starts with the original, which _native holds too, and scaling it
	# twice gave worker 0 the factor squared and the other workers the factor once.
	var lists: Dictionary = {}  # perf-lint: allow alloc once per mark or expiry, not per tick

	for key: String in _native:
		lists[(_native[key] as AStar3D).get_instance_id()] = _native[key]

	for key: String in _copies:
		for astar: AStar3D in (_copies[key] as Dictionary)["list"]:
			lists[astar.get_instance_id()] = astar

	for astar: AStar3D in lists.values():
		if astar.has_point(index):
			astar.set_point_weight_scale(index, astar.get_point_weight_scale(index) / old * factor)
			GSNpcNavNativeSearch.sync_weight(astar, index)


func _init(p_data: GSNpcNavData = null) -> void:
	# Loaded here, on the building thread, before any path worker smooths.
	var _s := _smooth()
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

	# gs-sim builds the same lists (both directions, edge order) in one call.
	if GSNpcNavBuilder.native_nav and ClassDB.class_exists(&"GSSimNavBuild") and ClassDB.class_has_method(&"GSSimNavBuild", &"adjacency"):
		var sim: Object = ClassDB.instantiate(&"GSSimNavBuild")
		_adjacency = sim.adjacency(data.points.size(), data.edges)
		var tn := _adjacency #TEMPPARITY
		_adjacency = {} #TEMPPARITY
		_script_adjacency() #TEMPPARITY
		print("NAVPARITY adjacency n=%d same=%s" % [tn.size(), tn == _adjacency]) #TEMPPARITY
	else:
		_script_adjacency()

	_label_components()
	return GSResult.success(self)


## [member _adjacency] without gs-sim.
func _script_adjacency() -> void:
	for i in data.points.size():
		_adjacency[i] = PackedInt32Array()

	var pairs := data.edges.size() / 2

	for pair in pairs:
		var a := data.edges[pair * 2]
		var b := data.edges[pair * 2 + 1]

				# Both directions: the edge list is undirected, and one direction gives an NPC that walks in and not out.
				# Read, append, WRITE BACK: a PackedInt32Array is a value type, so `_adjacency[a]` is a copy and
				# appending to it appends to nothing (every edge present, `find_path` empty for every pair).
		var from_a: PackedInt32Array = _adjacency[a]
		from_a.append(b)
		_adjacency[a] = from_a

		var from_b: PackedInt32Array = _adjacency[b]
		from_b.append(a)
		_adjacency[b] = from_b


## Which connected piece of the graph each point is in, by flood fill. Filter-blind: an NPC
## whose filter cuts a piece in two still gets the right answer from [method _search], just
## not this shortcut.
var _component: PackedInt32Array = PackedInt32Array()


func _label_components() -> void:
	_component = PackedInt32Array()
	_component.resize(data.points.size())
	_component.fill(-1)

	# This class's own walk is the edge list both ways, which gs-sim labels the same; a subclass's is not.
	if get_script() == GSNpcNavGraph and GSNpcNavBuilder.native_nav and ClassDB.class_exists(&"GSSimNavBuild") \
			and ClassDB.class_has_method(&"GSSimNavBuild", &"label"):
		var sim: Object = ClassDB.instantiate(&"GSSimNavBuild")
		_component = sim.label(data.points, data.edges, PackedInt32Array(), INF)["component"]
		return

	var label := 0

	for seed_index in data.points.size():
		if _component[seed_index] >= 0:
			continue

		var stack := PackedInt32Array([seed_index])
		_component[seed_index] = label

		while not stack.is_empty():
			var at := stack[stack.size() - 1]
			stack.resize(stack.size() - 1)

			for next in neighbours(at):
				if _component[next] < 0:
					_component[next] = label
					stack.append(next)

		label += 1


## Whether [param b] can be reached from [param a]: the same connected piece of the graph.
## A game with one-way edges overrides this (directed), and [method _pieces_reached] beside it when its answer is the same
## for every point of a piece (else [method _nearest_in_component] asks it point by point).
func connected(a: int, b: int) -> bool:
	if a < 0 or b < 0 or a >= _component.size() or b >= _component.size():
		return false

	return _component[a] == _component[b]


## Which pieces of [member _component] a point of piece [param label] reaches, [param label] included, for
## [method _nearest_in_component] and [method reaching]. Empty means "ask [method connected] point by point", which is what a
## subclass gets until it overrides this beside its own [method connected] (one that answers per piece).
func _pieces_reached(label: int) -> PackedInt32Array:
	return PackedInt32Array([label]) if get_script() == GSNpcNavGraph else PackedInt32Array()  # perf-lint: allow alloc once per partial plan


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
func find_path(
	from: Vector3,
	to: Vector3,
	snap_radius: float = -1.0,
	allow_partial: bool = false
) -> PackedVector3Array:
	var astar: AStar3D = _native_for(filter) if use_native_search and is_ready() else null
	GSNpcNavNativeSearch.prepare(astar)
	var answer := _plan(from, to, snap_radius, allow_partial, astar)
	last_partial = answer.partial
	searches += answer.searches
	failures += answer.failures
	return answer.points


## One search's outcome: what [method find_path] returns and the counters it adds, kept apart
## so a search on a worker writes nothing shared.
class PathAnswer:
	extends RefCounted
	var points := PackedVector3Array()
	var partial := false
	var searches := 0
	var failures := 0


## One repath asked of [method find_paths]. The answer is written into [member points] and
## [member partial] on the calling thread.
class PathQuery:
	extends RefCounted
	var from := Vector3.ZERO
	var to := Vector3.ZERO
	var filter: GSNpcNavFilter = null
	var snap_radius := -1.0
	var allow_partial := false
	## Smoothed as [method find_smooth_path] does, to [member horizon] points.
	var smooth := false
	var horizon := 0
	var points := PackedVector3Array()
	var partial := false


## [method find_path] (or [method find_smooth_path]) for every query, [param workers] at a time on [GSParallel],
## each worker on its own native search. Answers equal the one-at-a-time calls; 0, the script search or no
## threads runs inline in order. Updates [member searches] and [member failures]; [member filter] is restored.
func find_paths(queries: Array, workers: int) -> void:
	if queries.is_empty():
		return

	if not is_ready():
		for q: PathQuery in queries:
			q.points = PackedVector3Array()
			q.partial = false
		return

	data.build_index()
	_line.prepare(self)
	var n := GSParallel.resolve_workers(workers) if use_native_search else 0
	var groups: Array = []  # perf-lint: allow alloc once per path batch; tasks hold its groups until GSParallel returns
	var group_of: Dictionary = {}  # perf-lint: allow alloc once per path batch

	for q: PathQuery in queries:
		var key: Variant = q.filter.get_instance_id() if q.filter != null else 0
		if not group_of.has(key):
			group_of[key] = groups.size()
			groups.append([])  # perf-lint: allow alloc one per filter kind in the batch
		(groups[group_of[key]] as Array).append(q)

	var kept := filter

	# Grouped by filter so [member filter] is fixed while tasks read it: snapping, smoothing and
	# a subclass's [method neighbours] all ask it.
	for group: Array in groups:
		filter = (group[0] as PathQuery).filter
		var engines: Array = _native_copies(filter, maxi(n, 1)) if use_native_search else [null]
		# Here, before the tasks start: the walker loads its snapshot on first use, which a worker may not.
		_bind_line(engines[0])
		GSNpcNavNativeSearch.prepare(engines[0], engines)
		var chunks := mini(engines.size(), group.size())
		var size := ceili(float(group.size()) / chunks)
		# The leg memo is one dictionary, so only an inline run may write it.
		var legs: Variant = _smooth().leg_memo(self, -1.0) if n <= 0 else null
		var task := func(c: int) -> Array:
			var out: Array = []  # perf-lint: allow alloc one per worker chunk; runs on worker threads
			for i in range(c * size, mini(group.size(), (c + 1) * size)):
				var q: PathQuery = group[i]
				var a := _plan(q.from, q.to, q.snap_radius, q.allow_partial, engines[c])
				if q.smooth and a.points.size() > 2:
					a.points = _smooth().smooth(self, a.points, -1.0, 8, q.horizon, legs)
				out.append(a)
			return out
		var slots := GSParallel.run(task, chunks, &"npc.paths", n)

		for c in chunks:
			var answers: Array = slots[c]
			for k in answers.size():
				var q: PathQuery = group[c * size + k]
				var a: PathAnswer = answers[k]
				q.points = a.points
				q.partial = a.partial
				searches += a.searches
				failures += a.failures

	filter = kept


## [method find_path]'s search, writing only the answer it returns, so a worker may run it.
## [param astar] is this filter's native search (one thread at a time), or null for the script A*.
func _plan(from: Vector3, to: Vector3, snap_radius: float, allow_partial: bool, astar: AStar3D) -> PathAnswer:
	var answer := PathAnswer.new()

	if not is_ready():
		return answer

	var start := _nearest_passable(from, snap_radius)
	var goal := _nearest_passable(to, snap_radius)

	if start < 0 or goal < 0:
		return answer

	answer.searches += 1
	var out := answer.points

	if start == goal:
		out.append(from)
		out.append(to)
		answer.points = out
		return answer

	# A goal in another piece cannot be reached, and a search finds that out by visiting all the start reaches.
	# A filter cuts pieces connected() cannot see: the native search's own pieces (a stand-in's unreachable post was 27 ms).
	var pieces := GSNpcNavPieces.groups_of(astar, data.points.size()) if filter != null and astar != null else null
	if (filter == null and not _component.is_empty() and not connected(start, goal)) or (pieces != null and pieces.labels[start] != pieces.labels[goal]):
		answer.failures += 1

		if allow_partial:
			_plan_partial(from, start, _nearest_in_component(start, to, pieces), snap_radius, astar, answer)
		return answer

	if astar != null:
		_find_native(from, to, start, goal, allow_partial, astar, answer)
		return answer

	_plan_script(from, to, start, goal, allow_partial, answer)
	return answer


## [method _plan]'s partial answer for a goal in another piece: the path to [param nearest], the point of
## [param start]'s piece nearest the goal, without the goal on its end.
func _plan_partial(from: Vector3, start: int, nearest: int, snap_radius: float, astar: AStar3D, answer: PathAnswer) -> void:
	if nearest == start:
		return

	# Partial again when a one-way link the pieces read both ways keeps [param nearest] out of reach.
	var inner := _plan(from, data.points[nearest], snap_radius, true, astar)
	answer.searches += inner.searches
	answer.failures += inner.failures
	answer.partial = true
	var partial := inner.points

	if partial.size() > 0 and not inner.partial:
		partial.remove_at(partial.size() - 1)

	answer.points = partial


## [method _plan]'s script A* half: search, then the chain walked back into [param answer].
func _plan_script(from: Vector3, to: Vector3, start: int, goal_in: int, allow_partial: bool, answer: PathAnswer) -> void:
	var goal := goal_in
	var result := _search(start, goal)
	var came_from: Dictionary = result["came_from"]
	var reached := bool(result["reached"])

	if not reached:
		answer.failures += 1

		# Detour returns a partial path to the closest node it managed to reach: walking to the
		# near side of the wall beats standing still.
		if not allow_partial:
			return

		goal = int(result["best"])

		if goal == start:
			return

		answer.partial = true

	# Walked backwards from the goal and then reversed: the search records where each point
	# was reached FROM, so the chain only runs in that direction.
	var chain := PackedInt32Array()
	var walk := goal

	while walk != start:
		chain.append(walk)
		var previous: Variant = came_from.get(walk)

		if previous == null:
			answer.failures += 1
			answer.points = PackedVector3Array()
			return

		walk = int(previous)

	chain.append(start)
	chain.reverse()

	# The caller's own ends, not the graph points nearest them, or an NPC walks back to the node
	# before setting off; and never the goal on a partial path, which would lead through the wall.
	var out := answer.points
	out.append(from)

	for i in chain:
		out.append(data.points[i])

	if not answer.partial:
		out.append(to)

	answer.points = out

## [method _plan]'s search and assembly in [param astar]. [param start] and [param goal] are
## already snapped, distinct and in one component (or a filter is set).
func _find_native(from: Vector3, to: Vector3, start: int, goal: int, allow_partial: bool, astar: AStar3D, answer: PathAnswer) -> void:
	var out := PackedVector3Array()
	var chain := GSNpcNavNativeSearch.id_path(astar, start, goal, allow_partial)

	if chain.is_empty() or chain[0] != start:
		answer.failures += 1
		return

	if chain[chain.size() - 1] != goal:
		# Short of the goal: what the script search calls its best point. As there, a partial
		# path is only handed out when asked for, and never with the goal on its end.
		answer.failures += 1

		if not allow_partial or chain.size() < 2:
			return

		answer.partial = true

	out.append(from)

	for i in chain:
		out.append(data.points[i])

	if not answer.partial:
		out.append(to)

	answer.points = out


## [param count] native searches for [param with], each built exactly as [method _native_for]
## builds it (a subclass's links included), so any of them answers as the cached one does.
## Rebuilt when the cached one is (a subclass that adds links clears [member _native]).
func _native_copies(with: GSNpcNavFilter, count: int) -> Array:
	var original := _native_for(with)
	var key := _native_key(with)
	var entry: Dictionary = _copies.get(key, _NO_ENTRY)

	if int(entry.get("of", 0)) != original.get_instance_id():
		entry = {"of": original.get_instance_id(), "list": [original]}  # perf-lint: allow alloc once per new filter signature or rebuilt graph
		_copies[key] = entry

	var list: Array = entry["list"]

	while list.size() < count:
		_native.erase(key)
		list.append(_native_for(with))
		_native[key] = original

	GSNpcNavPieces.share(original, list)
	return list.slice(0, count)


## The [AStar3D] for [param with]: every point, its arrival weight, filtered points disabled.
## Kept per filter signature (flags, costs, graph size), not per object, because a spawner hands over
## a filter per kind and a game may build a fresh one each search.
func _native_for(with: GSNpcNavFilter) -> AStar3D:
	var key := _native_key(with)
	var found: Variant = _native.get(key)

	if found != null:
		return found

	var astar := AStar3D.new()
	var n := data.points.size()
	astar.reserve_space(n)

	for i in n:
		var weight := 1.0

		if with != null:
			weight = with.cost_multiplier(data.area_of(i), data.flags_of(i))

		if _bad.has(i):
			weight *= float((_bad[i] as Array)[1])

		astar.add_point(i, data.points[i], weight)

		if with != null and not with.passes(data.area_of(i), data.flags_of(i)):
			astar.set_point_disabled(i, true)

	# The adjacency's order, which is the edge list's: connecting in the same order as the
	# script search reads its neighbours keeps a tie as close to its choice as it can be.
	for i in n:
		for next in neighbours(i):
			if next > i:
				astar.connect_points(i, next, true)

	_native[key] = astar
	return astar


func _native_key(with: GSNpcNavFilter) -> String:
	var key := "-" if with == null else "%d|%d|%s|%s" % [with.include_flags, with.exclude_flags, with.avoid_cost, with.area_costs]  # perf-lint: allow string_build a few per path batch (one per filter kind), never per NPC
	return key + "|%d|%d" % [data.points.size(), data.edges.size()]  # perf-lint: allow string_build a few per path batch (one per filter kind), never per NPC


## The nearest point this searcher is allowed to stand on.
## Not [method GSNpcNavData.nearest_point]: an NPC that cannot crouch at a crouch tunnel's mouth
## would snap onto a point it may not occupy and every path would fail at the first edge.
func _nearest_passable(p: Vector3, radius: float) -> int:
	if filter == null:
		return data.nearest_point(p, radius)

	return data.nearest_point_where(p, radius, _passes_index)


func _passes_index(index: int) -> bool:
	return filter.passes(data.area_of(index), data.flags_of(index))


## Plain A* with a straight-line heuristic.
## Returns [code]{came_from, reached, best}[/code]; best is the closest point to the goal, which a partial path is built from.
## A dictionary, not arrays sized to the graph: this runs when an NPC repaths, not every tick.
func _search(start: int, goal: int) -> Dictionary:
	var goal_position := data.points[goal]

	var came_from := {}  # perf-lint: allow alloc per repath search; may run on a worker thread, so no shared buffer
	var cost_so_far := {start: 0.0}  # perf-lint: allow alloc per repath search; may run on a worker thread, so no shared buffer

	var best_node := start
	var best_heuristic := goal_position.distance_to(data.points[start])
	var closed := {}  # perf-lint: allow alloc per repath search; may run on a worker thread, so no shared buffer

		# The open list is a binary heap of [priority, index], ordered by priority then push order, so
		# equal priorities come out as the old linear scan took them. The scan was most of a tick with
		# a horde of forty repathing on maps of several thousand points.
	var open := _Heap.new()
	open.push(goal_position.distance_to(data.points[start]), start)

	while not open.is_empty():
		var current := open.pop()

		# A node pushed twice (found again by a cheaper route) is expanded once: the
		# cheaper copy came out first, and the stale one is skipped here.
		if closed.has(current):
			continue

		closed[current] = true

		if current == goal:
			return {"came_from": came_from, "reached": true, "best": goal}  # perf-lint: allow alloc per repath search; may run on a worker thread, so no shared buffer

		var here := data.points[current]

		for next in neighbours(current):
			if filter != null and not filter.passes(
				data.area_of(next), data.flags_of(next)
			):
				continue

			var step := here.distance_to(data.points[next])

						# Step cost is length times what the destination is made of, charged on arrival, so one
						# expensive tile in the middle of cheap ground costs something.
			if filter != null:
				step *= filter.cost_multiplier(
					data.area_of(next), data.flags_of(next)
				)

			if _bad.has(next):
				step *= float((_bad[next] as Array)[1])

			var new_cost := float(cost_so_far[current]) + step

			if cost_so_far.has(next) and new_cost >= float(cost_so_far[next]):
				continue

			cost_so_far[next] = new_cost
			came_from[next] = current

			var heuristic := goal_position.distance_to(data.points[next])

			# Tracked on every node the search reaches rather than only on the ones it
			# expands, so a goal walled off behind one impassable tile still yields the
			# point on the near side of it.
			if heuristic < best_heuristic:
				best_heuristic = heuristic
				best_node = next

			open.push(new_cost + heuristic, next)

	return {"came_from": came_from, "reached": false, "best": best_node}  # perf-lint: allow alloc per repath search; may run on a worker thread, so no shared buffer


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
		_smooth().forget_legs(self)


## Whether an NPC can walk straight from [param a] to [param b]. A point graph has no polygons to
## raycast, so the corridor is sampled; see [GSNpcNavLine].
func can_walk_straight(a: Vector3, b: Vector3, corridor: float = -1.0) -> bool:
	return _line.can_walk_straight(self, a, b, corridor)


## [method can_walk_straight] (this class's, not a subclass's) on the centre line and on both flanks [param flank]
## metres to each side in the ground plane: a body, not a line. A leg under [param min_length] across tests the centre only.
## One native call for all three when GameSpice Sim answers for this filter.
func can_walk_flanked(a: Vector3, b: Vector3, corridor: float, flank: float, min_length: float) -> bool:
	return _line.can_walk_flanked(self, a, b, corridor, flank, min_length)


## Points the straight-line walk at the native walker for the current filter ([param astar] its native search).
func _bind_line(astar: AStar3D) -> void:
	_line.bind(self, astar)


## Back to the script walk until the next search or smoothing binds the native one again. A subclass that
## drops [member _native] (its links or flags changed) calls it, so a stale snapshot never answers.
func _unbind_line() -> void:
	_line.unbind()


func _crosses_cut(a: Vector3, b: Vector3) -> bool:
	return _line.crosses_cut(self, a, b)


## Removes the corners a grid put in a path: from each kept waypoint, drop everything up to the furthest one
## reachable in a line. [param lookahead] bounds the tests; [param horizon] above 0 smooths only the first points.
func smooth_path(
	path: PackedVector3Array, corridor: float = -1.0, lookahead: int = 8, horizon: int = 0
) -> PackedVector3Array:
	return _smooth().smooth_path(self, path, corridor, lookahead, horizon)


## Whether [method smooth_path] remembers each leg's [method can_walk_straight] answer. A crowd
## chasing one target smooths the same legs over and over; a subclass whose answer changes without
## the graph or the filter changing must turn this off.
var memo_legs: bool = true

## Legs remembered per filter graph before the memo starts again, so it cannot grow without end.
const LEG_MEMO_MAX := 40000


## [method find_path] with [method smooth_path] applied. What a follower wants.
func find_smooth_path(
	from: Vector3,
	to: Vector3,
	snap_radius: float = -1.0,
	allow_partial: bool = false,
	horizon: int = 0
) -> PackedVector3Array:
	var path := find_path(from, to, snap_radius, allow_partial)
	if path.size() > 2:
		return smooth_path(path, -1.0, 8, horizon)
	return path


func describe() -> Dictionary:
	return {
		"map": String(data.map_id) if data != null else "-",
		"filtered": filter != null,
		"points": data.point_count() if data != null else 0,
		"edges": data.edge_count() if data != null else 0,
		"searches": searches,
		"failures": failures,
	}


## A min-heap of (priority, index), with the push order as the tie-break.
class _Heap:
	var _priority: PackedFloat64Array = PackedFloat64Array()
	var _order: PackedInt64Array = PackedInt64Array()
	var _index: PackedInt32Array = PackedInt32Array()
	var _pushed: int = 0

	func is_empty() -> bool:
		return _index.is_empty()

	func push(priority: float, index: int) -> void:
		_priority.append(priority)
		_order.append(_pushed)
		_index.append(index)
		_pushed += 1

		var at := _index.size() - 1

		while at > 0:
			var parent := (at - 1) >> 1

			if not _less(at, parent):
				break

			_swap(at, parent)
			at = parent

	func pop() -> int:
		var top := _index[0]
		var last := _index.size() - 1
		_swap(0, last)
		_priority.resize(last)
		_order.resize(last)
		_index.resize(last)

		var at := 0

		while true:
			var left := at * 2 + 1
			var right := left + 1
			var smallest := at

			if left < last and _less(left, smallest):
				smallest = left
			if right < last and _less(right, smallest):
				smallest = right
			if smallest == at:
				break

			_swap(at, smallest)
			at = smallest

		return top

	func _less(a: int, b: int) -> bool:
		if _priority[a] != _priority[b]:
			return _priority[a] < _priority[b]
		return _order[a] < _order[b]

	func _swap(a: int, b: int) -> void:
		var p := _priority[a]
		_priority[a] = _priority[b]
		_priority[b] = p
		var o := _order[a]
		_order[a] = _order[b]
		_order[b] = o
		var i := _index[a]
		_index[a] = _index[b]
		_index[b] = i
