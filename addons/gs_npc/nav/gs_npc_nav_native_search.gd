class_name GSNpcNavNativeSearch
extends RefCounted

## GameSpice Sim's copy of one filter's [AStar3D] ([code]GSSimNavSearch[/code]): the same search, answering what
## [method AStar3D.get_id_path] answers (scores, heap, ties and neighbour order are the engine's), without the
## engine's linear open-list scan on every cheaper route found. On a 600 thousand point map that scan and the
## pointer-chasing were most of a 12-16 ms path. The [AStar3D] stays the answer with no library, on the web build,
## or with [code]npc_native_nav[/code] off ([member GSNpcNavBuilder.native_nav]).
##
## The copy lives on its [AStar3D] as meta, so whatever rebuilds the search (a new filter, flags, links) drops the
## copy with it. Loaded on the main thread ([method prepare]); read-only after, so the path workers share it.

const NATIVE_CLASS := &"GSSimNavSearch"
const _META := &"gs_search"


## Whether the native search may run: the library is loaded and [code]npc_native_nav[/code] is on.
static func available() -> bool:
	return GSNpcNavBuilder.native_nav and ClassDB.class_exists(NATIVE_CLASS)


## Loads [param astar]'s native copy the first time and lends it to each of [param copies] (the per-worker
## searches of the same filter, built as it was). Main thread, before any worker searches.
static func prepare(astar: AStar3D, copies: Array = []) -> void:
	if astar == null or not available():
		return

	if not astar.has_meta(_META):
		var sim: Variant = _load(astar)
		astar.set_meta(_META, sim if sim != null else false)

	var held: Variant = astar.get_meta(_META)

	for other: AStar3D in copies:
		if other != astar:
			other.set_meta(_META, held)


## Whether [param astar] searches natively right now.
static func is_native(astar: AStar3D) -> bool:
	return astar != null and GSNpcNavBuilder.native_nav and astar.has_meta(_META) and astar.get_meta(_META) is RefCounted


## [method AStar3D.get_id_path], natively when [method prepare] loaded a copy and the switch is on.
static func id_path(astar: AStar3D, start: int, goal: int, allow_partial: bool) -> PackedInt64Array:
	if GSNpcNavBuilder.native_nav and astar.has_meta(_META):
		var sim: Variant = astar.get_meta(_META)

		if sim is RefCounted:
			return sim.id_path(start, goal, allow_partial)

	return astar.get_id_path(start, goal, allow_partial)


## Keeps the native copy's weight in step after [param astar]'s changed (the graph's stall marks).
static func sync_weight(astar: AStar3D, index: int) -> void:
	if astar.has_meta(_META):
		var sim: Variant = astar.get_meta(_META)

		if sim is RefCounted:
			sim.set_weight(index, astar.get_point_weight_scale(index))


static func _load(astar: AStar3D) -> Variant:
	var sim: Object = ClassDB.instantiate(NATIVE_CLASS)

	if sim == null or not sim.load_astar(astar):
		return null

	return sim
