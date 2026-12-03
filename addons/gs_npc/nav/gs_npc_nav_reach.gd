class_name GSNpcNavReach
extends RefCounted

## What a [GSNpcNavGraph]'s points reach, asked per piece rather than per point: where a partial path ends ([method
## nearest]) and which points reach any of a set ([method reaching]). Per piece when [method
## GSNpcNavGraph._pieces_reached] names the pieces; point by point through [method GSNpcNavGraph.connected] when it
## does not (a subclass whose answer differs inside a piece).

static var _lock := Mutex.new()


## [param graph]'s components grouped by piece, kept on the graph and regrouped whenever the labels changed (a subclass
## relabels without telling). Locked: partial plans run on the search workers.
static func component_groups(graph: GSNpcNavGraph) -> GSNpcNavPieces:
	_lock.lock()
	var out: GSNpcNavPieces = graph.get_meta(&"gs_component_groups") if graph.has_meta(&"gs_component_groups") else null

	if out == null or out.labels.size() != graph._component.size() or out.labels != graph._component:
		out = GSNpcNavPieces.grouped(graph._component)
		graph.set_meta(&"gs_component_groups", out)

	_lock.unlock()
	return out


## For each of [param froms], 1 when it reaches ([method GSNpcNavGraph.connected]) any of [param tos], else 0. One pass
## over the tos per piece of the froms rather than per pair: a director's spawn points against its survivors was
## 136 000 calls a refresh.
static func reaching(graph: GSNpcNavGraph, froms: PackedInt32Array, tos: PackedInt32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(froms.size())
	out.fill(0)

	if froms.is_empty() or tos.is_empty():
		return out

	var component := graph._component
	var count := component.size()
	var memo := PackedByteArray()
	var by_piece := count > 0 and not graph._pieces_reached(maxi(component[0], 0)).is_empty()

	if by_piece:
		memo.resize(count)
		memo.fill(0)

	for i in froms.size():
		var a := froms[i]

		if by_piece and (a < 0 or a >= count or component[a] < 0):
			continue

		var known := memo[component[a]] if by_piece else 0

		if known == 0:
			known = 2

			for b in tos:
				if graph.connected(a, b):
					known = 1
					break

			if by_piece:
				memo[component[a]] = known

		out[i] = 1 if known == 1 else 0

	return out


## The point [param start] reaches nearest [param to], the end of a partial path: the one a full search stops at, found
## without searching everything the start reaches. [param groups] (a filtered search's [GSNpcNavPieces]) stands in for
## [method GSNpcNavGraph.connected] when given. Rings out from the goal, or reads the reached pieces' own points once
## that is fewer (a small island far from the goal: 69 ms of rings on a 588 000 point map).
static func nearest(graph: GSNpcNavGraph, start: int, to: Vector3, groups: GSNpcNavPieces = null) -> int:
	var data := graph.data
	var filter := graph.filter
	var reached := PackedInt32Array()  # perf-lint: allow alloc once per partial plan
	var own := -1
	var pieces := groups

	if pieces != null and start >= 0 and start < pieces.labels.size() and pieces.labels[start] >= 0:
		own = pieces.labels[start]
		reached.append(own)
	elif start >= 0 and start < graph._component.size() and graph._component[start] >= 0:
		own = graph._component[start]
		reached = graph._pieces_reached(own)
		pieces = component_groups(graph) if not reached.is_empty() else null
	else:
		pieces = null

	# The largest ring the scan reads: nothing further than it ends a partial path.
	var radius := maxf(data.spacing(), 1.0) * 2.0
	var limit := _scan_limit(radius)

	if limit < 0.0:
		return start

	var reach_size := 0
	var mask := PackedByteArray()  # perf-lint: allow alloc once per partial plan

	if pieces != null:
		for label in reached:
			reach_size += pieces.size_of(label)

		if reached.size() > 1:
			mask.resize(pieces.first.size())
			mask.fill(0)

			for label in reached:
				mask[label] = 1

	var scanned := 0

	while radius < 4096.0:
		if pieces != null and scanned >= reach_size:
			return _nearest_of_pieces(graph, start, to, pieces, reached, limit * limit)

		var best := -1
		var best_sq := INF
		var ring := data.points_within(to, radius)
		scanned += ring.size()

		for index in ring:
			if pieces == null:
				if not graph.connected(start, index):
					continue
			elif mask.is_empty():
				if pieces.labels[index] != own:
					continue
			else:
				var label := pieces.labels[index]

				if label < 0 or mask[label] == 0:
					continue

			if filter != null and not filter.passes(data.area_of(index), data.flags_of(index)):
				continue

			var d := data.points[index].distance_squared_to(to)

			if d < best_sq or (d == best_sq and index < best):
				best_sq = d
				best = index

		if best >= 0:
			return best

		radius *= 2.0

	return start


## [method nearest] by reading the points of [param reached] (pieces of [param pieces]): the nearest within
## [param limit_sq] of [param to] that the filter passes, the least index on a tie, [param start] when none is.
static func _nearest_of_pieces(
	graph: GSNpcNavGraph, start: int, to: Vector3, pieces: GSNpcNavPieces, reached: PackedInt32Array, limit_sq: float
) -> int:
	var data := graph.data
	var filter := graph.filter
	var best := -1
	var best_sq := INF

	for label in reached:
		for k in range(pieces.first[label], pieces.first[label + 1]):
			var index := pieces.order[k]

			if filter != null and not filter.passes(data.area_of(index), data.flags_of(index)):
				continue

			var d := data.points[index].distance_squared_to(to)

			if d <= limit_sq and (d < best_sq or (d == best_sq and index < best)):
				best_sq = d
				best = index

	return best if best >= 0 else start


## The largest ring radius [method nearest] reads from [param radius] (doubling below 4 096 m); -1 when none.
static func _scan_limit(radius: float) -> float:
	var limit := -1.0
	var r := radius

	while r < 4096.0:
		limit = r
		r *= 2.0

	return limit
