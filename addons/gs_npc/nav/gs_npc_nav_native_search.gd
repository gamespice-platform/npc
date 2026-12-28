class_name GSNpcNavNativeSearch
extends RefCounted

## GameSpice Sim's copy of one filter's [AStar3D] ([code]GSSimNavSearch[/code]): [method AStar3D.get_id_path]'s answers (scores, heap, ties,
## neighbour order) without the engine's linear open-list scan, most of a 12-16 ms path on a 600k point map. The [AStar3D] (the engine's C++) answers when the library did not load.
## Kept as meta on its [AStar3D], so a rebuilt search drops it. Loaded on the main thread ([method prepare]), then read-only and shared by path workers.

const NATIVE_CLASS := &"GSSimNavSearch"
const _META := &"gs_search"


## Loads [param astar]'s native copy the first time and lends it to each of [param copies] (the per-worker
## searches of the same filter, built as it was). Main thread, before any worker searches.
# native-twin: GSSimNavSearch.prepare
static func prepare(astar: AStar3D, copies: Array = []) -> void:
	if astar != null and ClassDB.class_exists(NATIVE_CLASS):
		ClassDB.class_call_static(NATIVE_CLASS, &"prepare", astar, copies)


## Whether [param astar] searches natively right now.
static func is_native(astar: AStar3D) -> bool:
	return astar != null and astar.has_meta(_META) and astar.get_meta(_META) is RefCounted


## [method AStar3D.get_id_path], natively when [method prepare] loaded a copy.
static func id_path(astar: AStar3D, start: int, goal: int, allow_partial: bool) -> PackedInt64Array:
	if astar.has_meta(_META):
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

