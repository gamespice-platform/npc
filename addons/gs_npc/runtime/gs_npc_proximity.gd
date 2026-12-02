class_name GSNpcProximity
extends RefCounted
## The spawner's "who is near" questions: the live NPCs near one point, and how many stand near each of many points.
## [method count_near_each] reads every NPC's position once and counts natively when GameSpice Sim's
## `GSSimCrowdGrid.count_within` is loaded: the same counts as [method npcs_near] per point, to the bit (the f32
## squared distance widened and compared with the f64 squared radius, as Godot compares them).

const NATIVE := &"GSSimCrowdGrid"

## Count in gs-sim when its library has the counter. Off, or without the library (the web build), the script loop
## counts the same. The cvar npc_native_count sets it; read on each count.
static var native: bool = true

var _spawner: GSNpcSpawner

## The live NPCs' positions and the counts [method count_near_each] last gave; reused, never shrunk below their use.
var _at := PackedVector3Array()
var _counts := PackedInt32Array()

## GameSpice Sim's counter (a `GSSimCrowdGrid`), made the first time a count may use it; null: the script counts.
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
		_counts = count_within(points, _at, radius, _counts)

	return _counts


## The script count: for each of [param points], how many of [param at] are within [param radius] in 3D, written to
## [param out] (resized) and returned. The reference the native counter is checked against.
static func count_within(points: PackedVector3Array, at: PackedVector3Array, radius: float, out: PackedInt32Array) -> PackedInt32Array:
	var radius_sq := radius * radius
	var n := at.size()

	if out.size() != points.size():
		out.resize(points.size())

	for i in points.size():
		var point := points[i]
		var count := 0

		for j in n:
			if at[j].distance_squared_to(point) <= radius_sq:
				count += 1

		out[i] = count

	return out


## The native counter when [member native] is on and the library has one, else null.
func native_counter() -> Variant:
	if not native:
		return null

	if not _counter_tried:
		_counter_tried = true

		if ClassDB.class_exists(NATIVE) and ClassDB.class_has_method(NATIVE, &"count_within"):
			_counter = ClassDB.instantiate(NATIVE)

	return _counter
