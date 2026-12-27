class_name GSNpcProximity
extends RefCounted
## The spawner's "who is near" questions: live NPCs near a point, and how many near each of many points. [method count_near_each]
## reads positions once and counts in gs-sim's `GSSimCrowdGrid.count_within`: the same counts as [method npcs_near]
## per point, to the bit (f32 squared distance widened against the f64 squared radius, as Godot compares). Without the
## library every count is 0.

const NATIVE := &"GSSimCrowdGrid"

## Kept only for gs-game's npc_native_count cvar, which still binds it; nothing reads it.
static var native: bool = true

var _spawner: GSNpcSpawner

## The live NPCs' positions and the counts [method count_near_each] last gave; reused, never shrunk below their use.
var _at := PackedVector3Array()
var _counts := PackedInt32Array()

## GameSpice Sim's counter (a `GSSimCrowdGrid`), made by the first count; null: no library.
var _counter: Variant = null
var _counter_tried := false


func _init(spawner: GSNpcSpawner) -> void:
	_spawner = spawner


func npcs_near(point: Vector3, radius: float) -> Array[GSNpcInstance]:
	var out: Array[GSNpcInstance] = []  # perf-lint: allow alloc the caller keeps the list it asked for
	var radius_sq := radius * radius

	for id in _spawner._npcs:
		var npc: GSNpcInstance = _spawner._npcs[id]

		if npc.is_alive() and npc.position().distance_squared_to(point) <= radius_sq:
			out.append(npc)

	return out


func count_near_each(points: PackedVector3Array, radius: float) -> PackedInt32Array:
	var alive := 0

	if _at.size() < _spawner._npcs.size():
		_at.resize(_spawner._npcs.size())

	for id in _spawner._npcs:
		var npc: GSNpcInstance = _spawner._npcs[id]

		if npc.is_alive():
			_at[alive] = npc.position()
			alive += 1

	if _at.size() != alive:
		_at.resize(alive)

	var counter: Variant = native_counter()

	if counter != null:
		_counts = counter.count_within(points, _at, radius)
	else:
		_counts.resize(points.size())
		_counts.fill(0)

	return _counts


## The native counter, or null when the library lacks it.
func native_counter() -> Variant:
	if not _counter_tried:
		_counter_tried = true

		if ClassDB.class_exists(NATIVE) and ClassDB.class_has_method(NATIVE, &"count_within"):
			_counter = ClassDB.instantiate(NATIVE)

	return _counter
