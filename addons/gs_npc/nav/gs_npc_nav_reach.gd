class_name GSNpcNavReach
extends RefCounted

## What a [GSNpcNavGraph]'s points reach, asked per piece: where a partial path ends ([method nearest]) and which points reach
## any of a set ([method reaching]). GameSpice Sim's `GSSimNavReach` walks the points; it asks the graph
## [method GSNpcNavGraph._pieces_reached] once a piece, and [method GSNpcNavGraph.connected] only for a subclass naming none.

const NATIVE := &"GSSimNavReach"

static var _lock := Mutex.new()
static var _native: Object = null


## The library's one instance (stateless, so search workers share it); null without it.
static func native() -> Object:
	if _native != null:
		return _native

	_lock.lock()

	if _native == null:
		if ClassDB.class_exists(NATIVE):
			_native = ClassDB.instantiate(NATIVE)
		else:
			push_error("GSNpcNavReach: reach queries need GameSpice Sim (gs_sim), which is not loaded.")

	_lock.unlock()
	return _native


## For each of [param froms], 1 when it reaches ([method GSNpcNavGraph.connected]) any of [param tos], else 0.
static func reaching(graph: GSNpcNavGraph, froms: PackedInt32Array, tos: PackedInt32Array) -> PackedByteArray:
	var sim := native()

	if sim == null:
		var out := PackedByteArray()
		out.resize(froms.size())
		return out

	return sim.reaching(graph, froms, tos)


## The point [param start] reaches nearest [param to] (a partial path's end, as a full search finds it). [param groups] (a filtered
## search's [GSNpcNavPieces]) replaces [method GSNpcNavGraph.connected] when given.
static func nearest(graph: GSNpcNavGraph, start: int, to: Vector3, groups: GSNpcNavPieces = null) -> int:
	var sim := native()
	return start if sim == null else sim.nearest(graph, start, to, groups)
