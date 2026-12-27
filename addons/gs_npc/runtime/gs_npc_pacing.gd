class_name GSNpcPacing
extends RefCounted
## The spawner's think pacing: counts ticks for every brain that [method GSNpcBrain.paces] in one batch in gs-sim's `GSSimThinkPacer`, so only due brains are called. Off ([member GSNpcSpawner.pacing] false), or without the library, every brain is called every tick.
## Exactly the brains' own counting: same ticks, seconds and spawner order through spawns, removals, staggers and possessions mid-tick.
## A brain changing another's pacing commits the rows before it and rereads the rest of the due list.

const NATIVE := &"GSSimThinkPacer"

var _spawner: GSNpcSpawner

## The `GSSimThinkPacer`; null while pacing is off.
var _pacer: Object = null
var _on := false
var _warned := false

## The NPC thinking now (0 between turns), the rows thought since the last commit, and their new `every`.
var _cur := 0
var _thought := PackedInt64Array()
var _everies := PackedInt64Array()
## This tick's due list from the read point on, the seconds each owes, and where the loop is in it.
var _due := PackedInt64Array()
var _owe := PackedFloat64Array()
var _q := 0
## The thinking NPC's own pacing changed during its turn: applied when the turn ends.
var _cur_changed := false


func _init(spawner: GSNpcSpawner) -> void:
	_spawner = spawner


## Whether pacing is on (after the last [method sync]).
func active() -> bool:
	return _on


## Adopts the spawner's settings; between ticks only. Turning off hands every paced brain its counters back.
func sync() -> void:
	var s := _spawner
	var has_native := ClassDB.class_exists(NATIVE)
	var on := s.pacing and has_native

	if s.pacing and not has_native and not _warned:
		_warned = true
		GSLog.warn(GSNpcSpawner.CHANNEL, "think pacing asked for but gs-sim is not loaded; every brain thinks every tick")

	if on == _on:
		return

	if _on:
		_give_back()

	_on = on
	_pacer = null

	if not on:
		return

	_pacer = ClassDB.instantiate(NATIVE)

	for id in s._npcs:
		_pacer.add(id)
		var npc: GSNpcInstance = s._npcs[id]

		if _wants(npc):
			_toggle(npc, true)


func _give_back() -> void:
	var s := _spawner

	for id in s._npcs:
		var npc: GSNpcInstance = s._npcs[id]
		var r: PackedFloat64Array = _pacer.row(id)

		if r.size() == 4 and r[3] != 0.0 and npc.brain is GSNpcBrain:
			(npc.brain as GSNpcBrain)._pace_give(int(r[0]), r[1], int(r[2]))


static func _wants(npc: GSNpcInstance) -> bool:
	if npc == null or not (npc.brain is GSNpcBrain):
		return false

	var brain := npc.brain as GSNpcBrain
	return brain.paces() and brain.drive == null


func _toggle(npc: GSNpcInstance, on: bool) -> void:
	var brain := npc.brain as GSNpcBrain

	if on:
		var c: Array = brain._pace_take()
		_pacer.set_paced(npc.instance_id, true, int(c[0]), float(c[1]), int(c[2]))
		return

	var old: PackedFloat64Array = _pacer.set_paced(npc.instance_id, false, 0, 0.0, 1)

	if old.size() == 3 and brain != null:
		brain._pace_give(int(old[0]), old[1], int(old[2]))


## A spawned NPC, in the spawner's order (before its brain is attached).
func added(npc: GSNpcInstance) -> void:
	if _on:
		_pacer.add(npc.instance_id)


## A removed NPC. Its brain is being let go, so its counters are not handed back.
func removed(npc: GSNpcInstance) -> void:
	if _on:
		_pacer.remove(npc.instance_id)


## [param npc]'s pacing may have changed: a brain attached, or a drive taken or let go. [param retake] reads the
## counters from the brain again even when it stays paced (a new brain).
func changed(npc: GSNpcInstance, retake: bool = false) -> void:
	if not _on or npc == null:
		return

	var id := npc.instance_id
	var r: PackedFloat64Array = _pacer.row(id)

	if r.is_empty():
		return

	var want := _wants(npc)

	if want == (r[3] != 0.0) and not (want and retake):
		return

	var looping: bool = _pacer.looping()

	if looping and id == _cur:
		_cur_changed = true
		return

	if looping:
		_commit_before()

	_toggle(npc, want)

	if looping:
		_reread()


## A brain set its `every` to [param n] outside its own think (a stagger).
func every(npc: GSNpcInstance, n: int) -> void:
	if not _on or npc == null or not _wants(npc):
		return

	var id := npc.instance_id

	# Its own think's result overwrites it.
	if id == _cur:
		return

	var looping: bool = _pacer.looping()

	if looping:
		_commit_before()

	_pacer.set_every(id, n)

	if looping:
		_reread()


func _commit_before() -> void:
	_pacer.commit_to(_cur, false, _thought, _everies)
	_thought = PackedInt64Array()
	_everies = PackedInt64Array()


func _reread() -> void:
	_due = _pacer.due_after(_cur)
	_owe = _pacer.owed()
	_q = 0


## One tick's thinking for every NPC, in the spawner's order: a paced brain that is due gets
## [method GSNpcBrain.think_paced], an unpaced one [method GSNpcBrain.think] or its gather into [param split].
## Pacing off, every brain is called and counts for itself.
func think(delta: float, split: Array, gathered: Array) -> void:
	if not _on:
		# A copy, because a brain may kill its NPC — a suicide bomber is the obvious one —
		# and removing from the dictionary being iterated skips every other NPC.
		for id in _spawner._npcs.keys():
			_call(id, -1.0, delta, split, gathered)
		return

	_due = _pacer.advance(delta)
	_owe = _pacer.owed()
	_q = 0
	_thought = PackedInt64Array()
	_everies = PackedInt64Array()

	while _q < _due.size():
		var id := _due[_q]
		var owed := _owe[_q]
		_q += 1
		_cur = id
		var npc := _call(id, owed, delta, split, gathered)

		if npc == null:
			_cur = 0
			continue

		if _cur_changed:
			_cur_changed = false
			_pacer.commit_to(id, true, _thought, _everies)
			_thought = PackedInt64Array()
			_everies = PackedInt64Array()
			var r: PackedFloat64Array = _pacer.row(id)

			if not r.is_empty() and _wants(npc) != (r[3] != 0.0):
				_toggle(npc, _wants(npc))

			_reread()

		_cur = 0

	_pacer.settle(_thought, _everies)
	_thought = PackedInt64Array()
	_everies = PackedInt64Array()


# Thinks for NPC [param id] if it is alive with a brain, and returns it (null otherwise). [param owed] >= 0
# is a paced turn owing that many seconds; below 0, an unpaced one of [param delta].
func _call(id: int, owed: float, delta: float, split: Array, gathered: Array) -> GSNpcInstance:
	var found: Variant = _spawner._npcs.get(id)

	if not (found is GSNpcInstance):
		return null

	var npc: GSNpcInstance = found

	if not npc.is_alive() or npc.brain == null:
		return null

	var brain := npc.brain as GSNpcBrain

	if owed >= 0.0:
		_everies.append(brain.think_paced(owed))
		_thought.append(id)
	elif brain.splits_think():
		brain.age += delta
		split.append(brain)
		gathered.append(brain._npc_gather(delta))
	else:
		brain.think(delta)

	return npc
