class_name GSNpcPerception
extends RefCounted
## The spawner's perception pass (ranking candidates, committing targets) and the reclaim sweep.

var s: GSNpcSpawner
var packed := GSNpcSenses.Packed.new()
## The NPCs due to sense this tick and the native pass's node list; filled and emptied by [method perceive].
var _due: Array[GSNpcInstance] = []
var _nodes: Array = []  # perf-lint: allow untyped_array GSSimSenses.perceive takes a plain Array and refuses Array[Node]

## Whether the candidates came as rows ([method take_rows]): [member packed] then holds them, not the spawner's list.
var rows := false
var _listed := false
var _faction := &""

func _init(spawner: GSNpcSpawner) -> void:
	s = spawner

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
	_due.clear()

	for id in s._npcs:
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

## Answer codes of `GSSimSenses.perceive`.
const _KEEP := -1
const _CLEAR := -2
const _SEEN := 1
const _SINCE := 2
const _QUIET := 4

## The pass in GameSpice Sim: the same answers as the script loop above, applied in the same order.
func _perceive_native(nat: Object, due: Array[GSNpcInstance]) -> void:
	var n := due.size()
	var senses := s.senses
	var now := s._now
	senses.now = now
	var npc_f := PackedFloat64Array()
	var npc_i := PackedInt32Array()
	var nodes := _nodes
	npc_f.resize(n * 13)
	npc_i.resize(n * 4)
	nodes.resize(n)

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
		nodes[k] = npc.node

	var out: PackedInt32Array = nat.perceive(now, s.limits.sense_candidate_cap, npc_f, npc_i, nodes,
		packed.positions, packed.loudness, packed.factions, packed.firsts, senses.packed_blockers())
	nodes.clear()
	senses.native_decided += n

	if senses.native_verify:
		_verify_native(due, out)
		return

	for k in n:
		var npc := due[k]
		var before := npc.target_id
		_apply(npc, out[k * 2], out[k * 2 + 1], now)

		if npc.target_id != before:
			s.target_changed.emit(npc, npc.target_id)  # perf-lint: allow emit_in_loop one per NPC whose target changed; listeners act on each

	senses.sight_checks += out[n * 2]
	senses.los_casts += out[n * 2 + 1]

## Writes one native answer onto [param npc], as [method GSNpcSenses.decide] would have.
func _apply(npc: GSNpcInstance, target: int, flags: int, now: float) -> void:
	npc.sense_quiet = (flags & _QUIET) != 0

	if target == _CLEAR:
		npc.target_id = &""
	elif target >= 0:
		npc.target_id = packed.names[target] if rows else (s._candidates[target] as GSNpcSenses.Candidate).id

	if flags & _SEEN:
		npc.target_seen_at = now
		npc.engaged_at = now

	if flags & _SINCE:
		npc.target_since = now

## The script pass over [param due] with every NPC's state compared against the native answer
## [param out] first applied to a copy; the script's answer is what stays.
func _verify_native(due: Array[GSNpcInstance], out: PackedInt32Array) -> void:
	var senses := s.senses
	var now := s._now
	var n := due.size()
	var checks := senses.sight_checks
	var casts := senses.los_casts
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

	var list := candidates()
	var orders := GSNpcSenses.rank_many(0, n, here, sight, hearing, own, packed.positions,
		packed.loudness, packed.factions, s.limits.sense_candidate_cap)

	for k in n:
		var npc := due[k]
		var before := npc.target_id
		var want := GSNpcInstance.new()
		want.target_id = npc.target_id
		want.target_seen_at = npc.target_seen_at
		want.engaged_at = npc.engaged_at
		want.target_since = npc.target_since
		_apply(want, out[k * 2], out[k * 2 + 1], now)
		npc.sense_quiet = orders[k].is_empty()
		var after := senses.decide(npc, list, orders[k], packed.index_of(npc.target_id), now)

		if want.target_id != npc.target_id or want.target_seen_at != npc.target_seen_at \
				or want.engaged_at != npc.engaged_at or want.target_since != npc.target_since \
				or want.sense_quiet != npc.sense_quiet:
			senses.native_mismatches += 1

		if after != before:
			s.target_changed.emit(npc, after)  # perf-lint: allow emit_in_loop one per NPC whose target changed; listeners act on each

	if senses.sight_checks - checks != out[n * 2] or senses.los_casts - casts != out[n * 2 + 1]:
		senses.native_mismatches += 1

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

	for id in ids:
		var found: Variant = s._npcs.get(id)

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
