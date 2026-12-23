class_name GSNpcSensesBatch
extends RefCounted
## Many NPCs' senses in one call to gs-sim's `GSSimSenses`: what [GSNpcPerception] asks for a spawner's due NPCs and
## [method GSNpcSenses.update_targets] for a game that keeps its own. Main thread: the pass casts rays.

## Answer codes of `GSSimSenses.perceive`.
const _KEEP := -1
const _CLEAR := -2
const _SEEN := 1
const _SINCE := 2
const _QUIET := 4

var _packed := GSNpcSenses.Packed.new()
var _due: Array[GSNpcInstance] = []
var _nodes: Array = []  # perf-lint: allow untyped_array GSSimSenses.perceive takes a plain Array and refuses Array[Node]
var _keys := PackedInt64Array()
var _order := PackedInt32Array()


## [method GSNpcSenses.update_target] for each of [param npcs], in order.
func update(senses: GSNpcSenses, npcs: Array[GSNpcInstance], candidates: Array, now: float, cap: int) -> void:  # perf-lint: allow untyped_array the candidates are a plain Array in every senses call
	for npc in npcs:
		if npc != null and npc.is_alive() and npc.def != null:
			_due.append(npc)

	if _due.is_empty():
		return

	_packed.fill(candidates)
	var nat := senses.native()

	if nat != null:
		perceive(senses, nat, _due, _packed, candidates, now, cap, null)
	else:
		for npc in _due:
			_decide(senses, npc, _packed, candidates, now, cap)

	_due.clear()


## The native pass over [param due], each living and with a definition. [param list] holds [param packed]'s candidates as
## objects; it is not read when they came as rows, unless verifying. [param spawner], if any, emits
## `target_changed` right after an NPC whose target changed.
func perceive(senses: GSNpcSenses, nat: Object, due: Array[GSNpcInstance], packed: GSNpcSenses.Packed, list: Array,  # perf-lint: allow untyped_array the candidates are a plain Array in every senses call
		now: float, cap: int, spawner: GSNpcSpawner) -> void:
	var n := due.size()
	senses.now = now
	var npc_f := PackedFloat64Array()
	var npc_i := PackedInt32Array()
	npc_f.resize(n * 13)
	npc_i.resize(n * 4)
	_nodes.resize(n)

	for k in n:
		var npc := due[k]
		var def := npc.def
		var at := npc.position()
		var facing := npc.facing()
		var f := k * 13
		npc_f[f] = at.x
		npc_f[f + 1] = at.y
		npc_f[f + 2] = at.z
		npc_f[f + 3] = facing.x
		npc_f[f + 4] = facing.y
		npc_f[f + 5] = facing.z
		npc_f[f + 6] = def.eye_height
		npc_f[f + 7] = GSNpcSenses.reach_of(npc)
		npc_f[f + 8] = def.hearing_range
		npc_f[f + 9] = def.sight_half_angle_deg
		npc_f[f + 10] = def.sight_half_angle()
		npc_f[f + 11] = npc.blind_until
		npc_f[f + 12] = npc.target_seen_at
		var j := k * 4
		npc_i[j] = packed.faction_of(def.faction)
		npc_i[j + 1] = packed.index_of(npc.target_id)
		npc_i[j + 2] = 1 if npc.has_target() else 0
		npc_i[j + 3] = 1 if def.require_line_of_sight else 0
		_nodes[k] = npc.node

	var out: PackedInt32Array = nat.perceive(now, cap, npc_f, npc_i, _nodes,
		packed.positions, packed.loudness, packed.factions, packed.firsts, senses.packed_blockers())
	_nodes.clear()
	senses.native_decided += n

	if senses.native_verify:
		_verify(senses, due, packed, list, now, cap, spawner, out)
		return

	for k in n:
		var npc := due[k]
		var before := npc.target_id
		_apply(npc, out[k * 2], out[k * 2 + 1], now, packed, list)

		if npc.target_id != before and spawner != null:
			spawner.target_changed.emit(npc, npc.target_id)  # perf-lint: allow emit_in_loop one per NPC whose target changed; listeners act on each

	senses.sight_checks += out[n * 2]
	senses.los_casts += out[n * 2 + 1]


## Writes one native answer onto [param npc], as [method GSNpcSenses.decide] would have.
func _apply(npc: GSNpcInstance, target: int, flags: int, now: float, packed: GSNpcSenses.Packed, list: Array) -> void:  # perf-lint: allow untyped_array the candidates are a plain Array in every senses call
	npc.sense_quiet = (flags & _QUIET) != 0

	if target == _CLEAR:
		npc.target_id = &""
	elif target >= 0:
		npc.target_id = (list[target] as GSNpcSenses.Candidate).id if packed.names.is_empty() else packed.names[target]

	if flags & _SEEN:
		npc.target_seen_at = now
		npc.engaged_at = now

	if flags & _SINCE:
		npc.target_since = now


## One NPC ranked and decided in script, the rule the native pass is held to.
func _decide(senses: GSNpcSenses, npc: GSNpcInstance, packed: GSNpcSenses.Packed, list: Array, now: float,  # perf-lint: allow untyped_array the candidates are a plain Array in every senses call
		cap: int) -> void:
	GSNpcSenses.rank_into(npc.position(), GSNpcSenses.reach_of(npc), npc.def.hearing_range,
		packed.faction_of(npc.def.faction), packed.positions, packed.loudness, packed.factions, cap, _keys, _order)
	npc.sense_quiet = _order.is_empty()
	var _target := senses.decide(npc, list, _order, packed.index_of(npc.target_id), now)


## The script pass over [param due] with every NPC's state compared against the native answer
## [param out] first applied to a copy; the script's answer is what stays.
func _verify(senses: GSNpcSenses, due: Array[GSNpcInstance], packed: GSNpcSenses.Packed, list: Array, now: float,  # perf-lint: allow untyped_array the candidates are a plain Array in every senses call
		cap: int, spawner: GSNpcSpawner, out: PackedInt32Array) -> void:
	var n := due.size()
	var checks := senses.sight_checks
	var casts := senses.los_casts

	for k in n:
		var npc := due[k]
		var before := npc.target_id
		var want := GSNpcInstance.new()  # perf-lint: allow alloc only while verifying
		want.target_id = npc.target_id
		want.target_seen_at = npc.target_seen_at
		want.engaged_at = npc.engaged_at
		want.target_since = npc.target_since
		_apply(want, out[k * 2], out[k * 2 + 1], now, packed, list)
		_decide(senses, npc, packed, list, now, cap)

		if want.target_id != npc.target_id or want.target_seen_at != npc.target_seen_at \
				or want.engaged_at != npc.engaged_at or want.target_since != npc.target_since \
				or want.sense_quiet != npc.sense_quiet:
			senses.native_mismatches += 1

		if npc.target_id != before and spawner != null:
			spawner.target_changed.emit(npc, npc.target_id)  # perf-lint: allow emit_in_loop one per NPC whose target changed; listeners act on each

	if senses.sight_checks - checks != out[n * 2] or senses.los_casts - casts != out[n * 2 + 1]:
		senses.native_mismatches += 1
