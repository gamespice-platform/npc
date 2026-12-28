class_name GSNpcPerception
extends RefCounted
## The spawner's perception pass (ranking candidates, committing targets) and the reclaim sweep.

const TURNS_CLASS := &"GSSimNpcTurns"
var s: GSNpcSpawner
var packed := GSNpcSenses.Packed.new()
## The NPCs due to sense this tick; filled and emptied by [method perceive].
var _due: Array[GSNpcInstance] = []
## gs-sim's `GSSimNpcTurns`, which finds the due NPCs in one call; null without it, and nobody senses.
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

	if _turns == null:
		return

	# Staggered by dictionary position, never instance id: ids of one wave are consecutive and would put the whole
	# wave on the same tick.
	var period := maxi(s.limits.sense_period_ticks, 1)
	var quiet_period := period * maxi(s.limits.sense_quiet_mult, 1)
	_due.assign(_turns.due(s._npcs, s._ticks, period, quiet_period))

	if _due.is_empty():
		return

	_perceive_due(_due)
	_due.clear()


## Senses for the due NPCs: one gs-sim call, or for a [GSNpcSenses] subclass with an `update_target` its own.
func _perceive_due(due: Array[GSNpcInstance]) -> void:
	var senses := s.senses
	var cap := s.limits.sense_candidate_cap

	if senses.asks_per_npc():
		var asked := candidates()

		for npc in due:
			var before := npc.target_id
			var after := senses.update_target(npc, asked, s._now, cap)
			npc.sense_quiet = after == &"" and before == &""

			if after != before:
				s.target_changed.emit(npc, after)  # perf-lint: allow emit_in_loop one per NPC whose target changed; listeners act on each
		return

	if not rows:
		packed.fill(s._candidates)

	# Rows are made into objects only for a subclass that looks at them.
	var list: Array = candidates() if senses.sees_per_npc() else s._candidates  # perf-lint: allow untyped_array the spawner's list is a plain Array
	senses.sense(due, packed, list, s._now, cap, s)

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

	# One removal at a time: a listener of a removal may change the rest.
	var i: int = prey.first_far(ids, 0, limit_sq)

	while i < ids.size():
		var npc: GSNpcInstance = s._npcs[ids[i]]
		s.reclaim_count += 1
		s.remove(npc.instance_id, GSNpcSpawner.REASON_RECLAIMED)
		i = prey.first_far(ids, i + 1, limit_sq)
