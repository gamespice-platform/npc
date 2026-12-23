class_name GSNpcPrey
extends RefCounted
## Whom a spawner's NPCs may hunt, from a game's rows or a node group to the spawner's candidate columns once a tick, and
## the loops over them. In gs-sim's `GSSimPrey` when it is loaded; the script here is the rule it is held to.
## A pack that may run beside an older gs-npc reaches it as an [Object], without naming this class.

const NATIVE_CLASS := &"GSSimPrey"
const FACTION := &"player"
const LOUDNESS := 12.0

## Off, or without the library, the script loops answer the same.
static var native: bool = true

## Gatherings done by the library, by script, and as one object per candidate (rows of several factions).
var native_fed: int = 0
var script_fed: int = 0
var object_fed: int = 0

var _spawner: GSNpcSpawner
var _native: Object = null
var _tried := false
var _names: Array = []  # perf-lint: allow untyped_array the spawner compares it by identity and takes a plain Array
## Whether [member _names] was made in this gathering, so it may still be added to.
var _names_new := false
var _positions := PackedVector3Array()
var _loudness := PackedFloat64Array()
var _faction := FACTION


func _init(spawner: GSNpcSpawner) -> void:
	_spawner = spawner


## Hands the spawner this tick's candidates from [param list]: a Dictionary each with `id` and `position`, and `faction`
## ([constant FACTION]) and `loudness` ([constant LOUDNESS]) where they differ.
func feed(list: Array) -> void:  # perf-lint: allow untyped_array a game's rows are a plain Array of Dictionaries
	var nat := library()

	if nat != null:
		var plain := Array(list, TYPE_NIL, &"", null) if list.is_typed() else list  # perf-lint: allow alloc a typed list cannot be passed to the library

		if nat.gather(plain, FACTION, LOUDNESS):
			_take_native(nat)
			return
	elif _gather(list):
		_take_script()
		return

	object_fed += 1
	_spawner.set_candidates(as_objects(list))


## [method feed] from the [Node3D]s of [param group]: each by its name, where it is.
func feed_group(tree: SceneTree, group: StringName) -> void:
	var nat := library()

	if nat != null and nat.gather_group(tree, group, FACTION, LOUDNESS):
		_take_native(nat)
		return

	_clear()
	var n := 0

	for node in tree.get_nodes_in_group(group):  # perf-lint: allow node_lookup once a tick, the group is the question
		if node is Node3D:
			_add(n, node.name, (node as Node3D).global_position, LOUDNESS)
			n += 1

	_end(n)
	_faction = FACTION
	_take_script()


## One [GSNpcSenses.Candidate] per row of [param list], for [method GSNpcSpawner.set_candidates].
static func as_objects(list: Array) -> Array:  # perf-lint: allow untyped_array the spawner's list is a plain Array
	var out: Array = []  # perf-lint: allow all the spawner's list is a plain Array

	for row: Variant in list:
		out.append(GSNpcSenses.Candidate.new(row["id"], row["position"], row.get("faction", FACTION),  # perf-lint: allow all only for rows the columns cannot hold
			float(row.get("loudness", LOUDNESS))))

	return out


## The candidates an attack reaches, nearest first, as `{id, position, d}`: within [param radius] metres on the ground
## and [param height] up or down, and ahead by at least the cosine [param cone] when that is above -1.5.
func targets_within(from: Vector3, forward: Vector3, radius: float, height: float, cone: float) -> Array:  # perf-lint: allow untyped_array the brains read plain Dictionaries
	var out: Array = []  # perf-lint: allow all the caller keeps the list it asked for
	var perception: GSNpcPerception = _spawner._perception
	var by_rows := perception.rows
	var list: Array = [] if by_rows else perception.candidates()  # perf-lint: allow all an attack asks, and only rows make an empty one
	var positions := perception.packed.positions if by_rows else _places(list)
	var nat := library()

	if nat != null:
		var hits: PackedInt32Array = nat.within(positions, from, forward, radius, height, cone)
		var away: PackedFloat64Array = nat.distances()

		for k in hits.size():
			out.append(_hit(perception, list, hits[k], positions[hits[k]], away[k]))

		return out

	var ahead := Vector3(forward.x, 0.0, forward.z).normalized()

	for i in positions.size():
		var at := positions[i]
		var d := Vector2(from.x - at.x, from.z - at.z).length()

		if d > radius or absf(at.y - from.y) > height or not at.is_finite():
			continue
		if cone > -1.5 and d > 0.5 and ahead.dot(Vector3(at.x - from.x, 0.0, at.z - from.z).normalized()) < cone:
			continue

		out.append(_hit(perception, list, i, at, d))

	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["d"] < b["d"])
	return out


## The first of [param ids] the reclaim sweep must look at itself: a living NPC without a target, past the grace, with no
## candidate within the root of [param limit_sq]. [code]0[/code] without the library.
func first_far(ids: Array, limit_sq: float) -> int:  # perf-lint: allow untyped_array Dictionary.keys() is a plain Array
	var nat := library()

	if nat == null:
		return 0

	var points := PackedVector3Array()
	var slots := PackedInt32Array()
	var grace := _spawner.limits.reclaim_grace

	for i in ids.size():
		var npc: GSNpcInstance = _spawner._npcs.get(ids[i])

		if npc != null and npc.is_alive() and not npc.has_target() and _spawner._now - npc.engaged_at >= grace:
			points.append(npc.position())
			slots.append(i)

	if slots.is_empty():
		return ids.size()

	var perception: GSNpcPerception = _spawner._perception
	var positions := perception.packed.positions if perception.rows else _places(_spawner._candidates)
	var nearest: PackedFloat64Array = nat.nearest_sq(points, positions)

	for k in slots.size():
		if nearest[k] > limit_sq:
			return slots[k]

	return ids.size()


## Whether [param owner]'s script has its own version of one of [param hooks], which [param base] defines: the caller
## then asks that instead of this class.
func replaced(owner: Object, base: Script, hooks: PackedStringArray) -> bool:
	return GSNativeHooks.overridden(owner, base, hooks, "npc prey")


## The `GSSimPrey` in use, or null: [member native] is off or the library lacks it.
func library() -> Object:
	if not native:
		return null

	if not _tried:
		_tried = true

		if ClassDB.class_exists(NATIVE_CLASS):
			_native = ClassDB.instantiate(NATIVE_CLASS)

	return _native


func _take_native(nat: Object) -> void:
	native_fed += 1
	_spawner.set_candidate_rows(nat.names(), nat.positions(), nat.loudness(), nat.faction())


func _take_script() -> void:
	script_fed += 1
	_spawner.set_candidate_rows(_names, _positions, _loudness, _faction)


## [param list] as columns; false when a row has another shape or the factions differ.
func _gather(list: Array) -> bool:  # perf-lint: allow untyped_array as in feed
	_clear()

	for i in list.size():
		if not (list[i] is Dictionary):
			return false

		var row: Dictionary = list[i]  # perf-lint: allow untyped_array a game's row mixes value types
		var id: Variant = row.get("id")  # perf-lint: allow untyped_var a game's row may hold either string type
		var at: Variant = row.get("position")  # perf-lint: allow untyped_var checked on the next line
		var faction: Variant = row.get("faction", FACTION)  # perf-lint: allow untyped_var as id
		var loudness: Variant = row.get("loudness", LOUDNESS)  # perf-lint: allow untyped_var a whole number is allowed

		if not (id is String or id is StringName) or not (at is Vector3) or not (faction is String or faction is StringName) \
				or not (loudness is float or loudness is int):
			return false

		var side: StringName = faction

		if i > 0 and side != _faction:
			return false

		_faction = side
		_add(i, id, at, loudness)

	_end(list.size())
	return true


func _clear() -> void:
	_faction = FACTION
	_names_new = false
	_positions = PackedVector3Array()
	_loudness = PackedFloat64Array()


## The names are written to a new Array from the first one that differs, never into the one the spawner holds.
func _add(i: int, id: StringName, at: Vector3, loudness: float) -> void:
	_positions.append(at)
	_loudness.append(loudness)

	if not _names_new:
		if i < _names.size() and _names[i] == id:
			return

		_names = _names.slice(0, i)
		_names_new = true

	_names.append(id)


func _end(n: int) -> void:
	if _names.size() > n:
		_names = _names.slice(0, n)


## Where each of [param list]'s candidates is; a missing one is infinitely far, so it is never reached nor nearest.
func _places(list: Array) -> PackedVector3Array:  # perf-lint: allow untyped_array the spawner's list is a plain Array
	var out := PackedVector3Array()
	out.resize(list.size())

	for i in list.size():
		var cand := list[i] as GSNpcSenses.Candidate
		out[i] = cand.position if cand != null else Vector3.INF

	return out


func _hit(perception: GSNpcPerception, list: Array, i: int, at: Vector3, d: float) -> Dictionary:  # perf-lint: allow untyped_array as in targets_within
	var id: StringName = perception.packed.names[i] if perception.rows else (list[i] as GSNpcSenses.Candidate).id
	return {"id": id, "position": at, "d": d}  # perf-lint: allow alloc one per target hit
