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
	return ClassDB.class_call_static(NATIVE_CLASS, &"targets_within", self, from, forward, radius, height, cone) if ClassDB.class_exists(NATIVE_CLASS) else []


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
