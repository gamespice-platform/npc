class_name GSNpcNavNativeSearch
extends RefCounted

## GameSpice Sim's copy of one filter's [AStar3D] ([code]GSSimNavSearch[/code]): [method AStar3D.get_id_path]'s answers (scores, heap, ties,
## neighbour order) without the engine's linear open-list scan, most of a 12-16 ms path on a 600k point map. The [AStar3D] answers with no library, on web or [code]npc_native_nav[/code] off.
## Kept as meta on its [AStar3D], so a rebuilt search drops it. Loaded on the main thread ([method prepare]), then read-only and shared by path workers.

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
