class_name GSNpcPrey
extends RefCounted
## Whom a spawner's NPCs may hunt, from a game's rows or a node group to the spawner's candidate columns once a tick, and
## the loops over them. The loops are gs-sim's `GSSimPrey`; without it nobody is found.
## A pack that may run beside an older gs-npc reaches it as an [Object], without naming this class.

const NATIVE_CLASS := &"GSSimPrey"
const FACTION := &"player"
const LOUDNESS := 12.0

## Gatherings done by the library, and as one object per candidate (rows of several factions).
var native_fed: int = 0
var object_fed: int = 0

var _spawner: GSNpcSpawner
var _native: Object = null
var _tried := false


func _init(spawner: GSNpcSpawner) -> void:
	_spawner = spawner


## Hands the spawner this tick's candidates from [param list]: a Dictionary each with `id` and `position`, and `faction`
## ([constant FACTION]) and `loudness` ([constant LOUDNESS]) where they differ.
func feed(list: Array) -> void:  # perf-lint: allow untyped_array a game's rows are a plain Array of Dictionaries
	var nat := library()

	if nat != null:
		nat.feed(self, list, GSNpcSenses.Candidate)


## [method feed] from the [Node3D]s of [param group]: each by its name, where it is.
func feed_group(tree: SceneTree, group: StringName) -> void:
	var nat := library()

	if nat != null:
		nat.feed_group(self, tree, group)


## One [GSNpcSenses.Candidate] per row of [param list], for [method GSNpcSpawner.set_candidates].
# native-twin: GSSimPrey.rows_as
static func as_objects(list: Array) -> Array:  # perf-lint: allow untyped_array the spawner's list is a plain Array
	return ClassDB.class_call_static(&"GSSimPrey", &"rows_as", list, GSNpcSenses.Candidate, FACTION, LOUDNESS) if ClassDB.class_exists(NATIVE_CLASS) else list.slice(0, 0)


## The candidates an attack reaches, nearest first, as `{id, position, d}`: within [param radius] metres on the ground
## and [param height] up or down, and ahead by at least the cosine [param cone] when that is above -1.5.
func targets_within(from: Vector3, forward: Vector3, radius: float, height: float, cone: float) -> Array:  # perf-lint: allow untyped_array the brains read plain Dictionaries
	var out: Array = []  # perf-lint: allow all the caller keeps the list it asked for
	var perception: GSNpcPerception = _spawner._perception
	var by_rows := perception.rows
	var list: Array = [] if by_rows else perception.candidates()  # perf-lint: allow all an attack asks, and only rows make an empty one
	var positions := perception.packed.positions if by_rows else _places(list)
	var nat := library()

	if nat == null:
		return out

	var hits: PackedInt32Array = nat.within(positions, from, forward, radius, height, cone)
	var away: PackedFloat64Array = nat.distances()

	for k in hits.size():
		out.append(_hit(perception, list, hits[k], positions[hits[k]], away[k]))

	return out


## Whether [param owner]'s script has its own version of one of [param hooks], which [param base] defines: the caller
## then asks that instead of this class.
func replaced(owner: Object, base: Script, hooks: PackedStringArray) -> bool:
	return GSNativeHooks.overridden(owner, base, hooks, "npc prey")


## The `GSSimPrey` in use, or null when the library lacks it.
func library() -> Object:
	if not _tried:
		_tried = true

		if ClassDB.class_exists(NATIVE_CLASS):
			_native = ClassDB.instantiate(NATIVE_CLASS)

	return _native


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
