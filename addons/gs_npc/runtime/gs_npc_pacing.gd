class_name GSNpcPacing
extends RefCounted
## The spawner's think loop, in gs-sim's `GSSimNpcPacing`: every NPC's turn in one call a tick, and the ticks of every brain that [method GSNpcBrain.paces] counted there, so only due brains think. Off ([member GSNpcSpawner.pacing] false), every brain thinks every tick.
## The stock AI thinks natively; a brain's own [method GSNpcBrain._npc_think], [method GSNpcBrain.think] or [method GSNpcBrain.think_paced] is still called.

const NATIVE := &"GSSimNpcPacing"

var _spawner: GSNpcSpawner

var _turns: Object = null


func _init(spawner: GSNpcSpawner) -> void:
	_spawner = spawner

	if ClassDB.class_exists(NATIVE):
		_turns = ClassDB.instantiate(NATIVE)
	else:
		push_error("gs-npc: gs-sim has no GSSimNpcPacing, so no NPC thinks")


## Whether pacing is on (after the last [method sync]).
func active() -> bool:
	return _turns != null and _turns.is_on()


## Adopts the spawner's settings; between ticks only. Turning off hands every paced brain its counters back.
func sync() -> void:
	if _turns != null:
		_turns.set_on(_spawner.pacing, _spawner._npcs)


## A spawned NPC, in the spawner's order (before its brain is attached).
func added(npc: GSNpcInstance) -> void:
	if _turns != null:
		_turns.added(npc.instance_id)


## A removed NPC. Its brain is being let go, so its counters are not handed back.
func removed(npc: GSNpcInstance) -> void:
	if _turns != null:
		_turns.removed(npc.instance_id)


## [param npc]'s pacing may have changed: a brain attached, or a drive taken or let go. [param retake] reads the
## counters from the brain again even when it stays paced (a new brain).
func changed(npc: GSNpcInstance, retake: bool = false) -> void:
	if _turns != null:
		_turns.changed(npc, retake)


## A brain set its `every` to [param n] outside its own think (a stagger).
func every(npc: GSNpcInstance, n: int) -> void:
	if _turns != null:
		_turns.every(npc, n)


## One tick's thinking for every NPC, in the spawner's order. A brain that splits its think is put in [param split]
## with its gather in [param gathered].
func think(delta: float, split: Array, gathered: Array) -> void:
	if _turns != null:
		_turns.think(_spawner._npcs, delta, split, gathered)
