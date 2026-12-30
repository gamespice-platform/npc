class_name GSNpcPerception
extends RefCounted
## The spawner's candidates of this tick. Who looks at them, and the reclaim sweep, are gs-sim's `GSSimNpcSpawnerTick`.

var s: GSNpcSpawner
var packed := GSNpcSenses.Packed.new()

## Whether the candidates came as rows ([method GSNpcSpawner.set_candidate_rows]): [member packed] then holds them, not the spawner's list.
var rows := false
var _listed := false
var _faction := &""

## The spawner's [GSNpcPrey]: a game's rows as this tick's candidates, and the loops over them. By path, since that
## class names this one.
var prey: RefCounted

func _init(spawner: GSNpcSpawner) -> void:
	s = spawner
	prey = load("res://addons/gs_npc/runtime/gs_npc_prey.gd").new(spawner)

## Where the candidate [param id] is, or [param fallback].
func position_of(id: StringName, fallback: Vector3) -> Vector3:
	if not rows:
		var found: Variant = s._candidate_positions.get(id)
		return found if found is Vector3 else fallback

	var at := packed.index_of(id)
	return packed.positions[at] if at >= 0 else fallback

## The candidates as [GSNpcSenses.Candidate]s; rows are made into them once a tick, and only when asked.
func candidates() -> Array:  # perf-lint: allow untyped_array the spawner's list is a plain Array
	if rows and not _listed:
		_listed = true
		var made: Array = []  # perf-lint: allow all the spawner's list is a plain Array, made only when asked for

		for i in packed.names.size():
			made.append(GSNpcSenses.Candidate.new(packed.names[i], packed.positions[i], _faction, packed.loudness[i]))  # perf-lint: allow alloc only for a caller that wants objects

		s._candidates = made

	return s._candidates
