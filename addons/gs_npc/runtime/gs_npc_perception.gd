class_name GSNpcPerception
extends RefCounted
## The spawner's perception pass (ranking candidates, committing targets) and the reclaim sweep.

const TURNS_CLASS := &"GSSimNpcTurns"
## What the script loop walks when the library has named the due NPCs.
const NOBODY: Dictionary = {}

var s: GSNpcSpawner
var packed := GSNpcSenses.Packed.new()
## The NPCs due to sense this tick; filled and emptied by [method perceive].
var _due: Array[GSNpcInstance] = []
var _batch := GSNpcSensesBatch.new()
## gs-sim's `GSSimNpcTurns`, which finds the due NPCs in one call; null without it.
var _turns: Object = ClassDB.instantiate(TURNS_CLASS) if ClassDB.class_exists(TURNS_CLASS) else null

## Whether the candidates came as rows ([method take_rows]): [member packed] then holds them, not the spawner's list.
var rows := false
var _listed := false
var _faction := &""

## The spawner's [GSNpcPrey]: a game's rows as this tick's candidates, and the loops over them. By path, since that
## class names this one.
var prey: RefCounted

func _init(spawner: GSNpcSpawner) -> void:
	s = spawner
	prey = load("res://addons/gs_npc/runtime/gs_npc_prey.gd").new(spawner)

## The candidates of this tick as columns: [param names] (StringNames), where each is, how loud, all of [param faction].
## Hand the same Array while who is in it stays the same: the names are only looked at when it is another one.
func take_rows(names: Array, positions: PackedVector3Array, loudness: PackedFloat64Array, faction: StringName) -> void:  # perf-lint: allow untyped_array compared by identity, as the native Array comes
	if positions.size() != names.size() or loudness.size() != names.size():
		push_error("GSNpcSpawner.set_candidate_rows: the columns differ in length")
		return

	rows = true
	_listed = false
	_faction = faction
	packed.fill_rows(names, positions, loudness, faction)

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

func perceive() -> void:
	if s.senses == null or s.limits == null:
		return

	var period := maxi(s.limits.sense_period_ticks, 1)
	var quiet_period := period * maxi(s.limits.sense_quiet_mult, 1)
	var slot := 0
	_due.assign(_due if _turns == null else _turns.due(s._npcs, s._ticks, period, quiet_period))

	for id in s._npcs if _turns == null else NOBODY:
		var npc: GSNpcInstance = s._npcs[id]

		if not npc.is_alive():
			continue

		# Staggered by dictionary position, never instance id: ids of one wave are consecutive
		# and would put the whole wave on the same tick.
		slot += 1

		var every := quiet_period if npc.sense_quiet and not npc.has_target() else period

		if (slot + s._ticks) % every != 0 or npc.def == null:
			continue

		_due.append(npc)

	if _due.is_empty():
		return

	_perceive_due(_due)
	_due.clear()


## Senses for the due NPCs, natively when GameSpice Sim is there.
func _perceive_due(due: Array[GSNpcInstance]) -> void:
	if not rows:
		packed.fill(s._candidates)

	var nat: Object = s.senses.native()

	if nat != null:
		_perceive_native(nat, due)
		return

	var n := due.size()
	var here := PackedVector3Array()
	var sight := PackedFloat64Array()
	var hearing := PackedFloat64Array()
	var own := PackedInt32Array()
	here.resize(n)
	sight.resize(n)
	hearing.resize(n)
	own.resize(n)

	for i in n:
		var npc := due[i]
		here[i] = npc.position()
		sight[i] = GSNpcSenses.reach_of(npc)
		hearing[i] = npc.def.hearing_range
		own[i] = packed.faction_of(npc.def.faction)

	var cap := s.limits.sense_candidate_cap
	var positions := packed.positions
	var loudness := packed.loudness
	var factions := packed.factions
	var chunks := ceili(float(n) / GSNpcSpawner.SENSE_CHUNK)
	var task := func(c: int) -> Array:
		return GSNpcSenses.rank_many(c * GSNpcSpawner.SENSE_CHUNK, mini(n, (c + 1) * GSNpcSpawner.SENSE_CHUNK),
			here, sight, hearing, own, positions, loudness, factions, cap)
	var ranked := GSParallel.run(task, chunks, &"npc.senses", s.sense_workers)
	var list := candidates()

	for c in chunks:
		var orders := ranked[c] as Array

		for k in orders.size():
			var npc := due[c * GSNpcSpawner.SENSE_CHUNK + k]
			var before := npc.target_id
			npc.sense_quiet = orders[k].is_empty()
			var after := s.senses.decide(npc, list, orders[k],
				packed.index_of(npc.target_id), s._now)

			if after != before:
				s.target_changed.emit(npc, after)  # perf-lint: allow emit_in_loop one per NPC whose target changed; listeners act on each

## The pass in GameSpice Sim: the same answers as the script loop above, applied in the same order.
func _perceive_native(nat: Object, due: Array[GSNpcInstance]) -> void:
	# Rows are made into objects only for the script pass beside a verified one.
	var list: Array = s._candidates  # perf-lint: allow untyped_array the spawner's list is a plain Array

	if s.senses.native_verify:
		list = candidates()

	_batch.perceive(s.senses, nat, due, packed, list, s._now, s.limits.sense_candidate_cap, s)

func reclaim() -> void:
	if s.limits == null or s.limits.reclaim_distance <= 0.0:
		return

	if s.candidate_count() == 0:
		# Nobody to be far from. Reclaiming here would empty a server the moment its
		# last player disconnected, and a dedicated server between rounds is exactly
		# that — with the wave it is about to hand the next player already spawned.
		return

	var ids: Array = s._npcs.keys()
	var limit_sq := s.limits.reclaim_distance * s.limits.reclaim_distance

	# From the first one too far, the script looks at each itself: a listener of a removal may change the rest.
	for i in range(prey.first_far(ids, limit_sq), ids.size()):
		var found: Variant = s._npcs.get(ids[i])

		if not (found is GSNpcInstance):
			continue

		var npc: GSNpcInstance = found

		if not npc.is_alive() or npc.has_target():
			continue

		if s._now - npc.engaged_at < s.limits.reclaim_grace:
			continue

		var nearest_sq := INF
		var position := npc.position()

		if rows:
			for at in packed.positions:
				nearest_sq = minf(nearest_sq, position.distance_squared_to(at))
		else:
			for entry in s._candidates:
				var cand := entry as GSNpcSenses.Candidate

				if cand != null:
					nearest_sq = minf(nearest_sq, position.distance_squared_to(cand.position))

		if nearest_sq > limit_sq:
			s.reclaim_count += 1
			s.remove(npc.instance_id, GSNpcSpawner.REASON_RECLAIMED)
