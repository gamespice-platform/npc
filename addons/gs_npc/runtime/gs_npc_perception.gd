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
# hot-script: hook the native NPC tick does this itself; the script is for a game that overrides or calls it. Per-tick work here: WRITE IT IN RUST.
func position_of(id: StringName, fallback: Vector3) -> Vector3:
	return GSSimNpcSpawnerTick.candidate_at(self, id, fallback)


## The candidates as [GSNpcSenses.Candidate]s; rows are made into them once a tick, and only when asked.
# hot-script: hook the native NPC tick does this itself; the script is for a game that overrides or calls it. Per-tick work here: WRITE IT IN RUST.
func candidates() -> Array:  # perf-lint: allow untyped_array the spawner's list is a plain Array
	return GSSimNpcSpawnerTick.candidates(self, GSNpcSenses.Candidate)
