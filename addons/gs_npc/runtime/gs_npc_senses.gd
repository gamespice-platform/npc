class_name GSNpcSenses
extends RefCounted

## What an NPC can perceive, and what it has committed to chasing, with hysteresis: "nearest visible enemy" every
## tick flips between two close players, so a target is acquired at one threshold and dropped at a weaker one after a grace.
## Candidates are plain data (id, position, faction, loudness), so this never mentions combat, net or a player class.

## A perception candidate. Built by the game, not by this addon.
class Candidate:
	extends RefCounted

	var id: StringName = &""
	var position: Vector3 = Vector3.ZERO
	var faction: StringName = &""

		## How loud it is right now, in metres of audibility. 0 is silent.
		## A radius, because that is what a game already has: a sprinter is heard further than a crouching player.
	var loudness: float = 0.0

	func _init(p_id: StringName = &"", p_pos: Vector3 = Vector3.ZERO,
			p_faction: StringName = &"", p_loudness: float = 0.0) -> void:
		id = p_id
		position = p_pos
		faction = p_faction
		loudness = p_loudness


## How much closer a rival must be before an NPC will switch to it. 1.0 = no stickiness.
## The acquire/drop asymmetry: at 0.6 a rival must be 40% nearer, so two players together cannot make it oscillate.
var switch_ratio: float = 0.6

## Seconds an NPC keeps chasing a target it can no longer perceive.
## Measured from the last sighting; without it a doorway is a perfect escape.
var commitment_grace: float = 3.0

## Set false to skip line-of-sight raycasts wholesale, whatever the definition says.
var line_of_sight_enabled: bool = true

## Physics collision mask used for the occlusion raycast.
var occlusion_mask: int = 1

## Tests the committed target first and then only rivals near enough to beat it, which picks
## exactly what the full nearest-first pass picks with fewer rays. False runs that full pass.
var prune_by_held: bool = true

## Simulated seconds of the latest [method update_target] / [method decide], what blindness and blocker expiry read.
var now: float = 0.0

var sight_checks: int = 0
var los_casts: int = 0

## Runs [GSNpcPerception]'s whole pass (ranking and [method decide]) in gs-sim's `GSSimSenses` when loaded: same targets,
## timestamps, rays and counters to the bit. Off, no library (web), or a subclass (it may override [method decide] or
## [method _perceives_at]) keeps this script.
var native_enabled: bool = true

## With [member native_enabled]: runs the script pass as well and counts in
## [member native_mismatches] every NPC whose native answer differs (the script's answer is kept).
var native_verify: bool = false

## NPCs (and counter totals) the native pass answered differently from the script under [member native_verify].
var native_mismatches: int = 0

## NPCs decided by the native pass (or checked against it under [member native_verify]).
var native_decided: int = 0

const NATIVE_CLASS := &"GSSimSenses"

var _native: Object = null
var _ray := PhysicsRayQueryParameters3D.new()
## The ray's exclusion lists, reused (the setter copies them, so no Array is built per cast).
var _ray_self: Array[RID] = [RID()]
var _ray_none: Array[RID] = []
var _blockers: Array = []
var _next_blocker: int = 1
## [method update_target]'s buffers, refilled per call (main thread only) so the per-NPC path allocates nothing.
var _one_packed := Packed.new()
var _one_keys := PackedInt64Array()
var _one_order := PackedInt32Array()
## [method update_targets]'s [GSNpcSensesBatch], loaded by path: it names this class, and a loop of names never unloads.
var _batch: RefCounted = null
var _one_due: Array[GSNpcInstance] = []


## Registers a sight-blocking sphere (smoke) and returns its id. Sight only; hearing passes through.
## [param seconds] <= 0 lasts until [method remove_sight_blocker].
func add_sight_blocker(center: Vector3, radius: float, seconds: float = 0.0) -> int:
	var id := _next_blocker
	_next_blocker += 1
	_blockers.append({"id": id, "center": center, "radius": maxf(radius, 0.0),  # perf-lint: allow alloc once per smoke cloud added
		"until": now + seconds if seconds > 0.0 else INF})
	return id


func remove_sight_blocker(id: int) -> void:
	for i in _blockers.size():
		if _blockers[i]["id"] == id:
			_blockers.remove_at(i)
			return


func clear_sight_blockers() -> void:
	_blockers.clear()


## Whether a sight line between two points passes through any live blocker.
func sight_blocked(from: Vector3, to: Vector3) -> bool:
	if _blockers.is_empty():
		return false

	var seg := to - from
	var len2 := seg.length_squared()

	for i in range(_blockers.size() - 1, -1, -1):
		var b: Dictionary = _blockers[i]
		if now >= b["until"]:
			_blockers.remove_at(i)
			continue
		var c: Vector3 = b["center"]
		var t := 0.0 if len2 < 0.000001 else clampf((c - from).dot(seg) / len2, 0.0, 1.0)
		if (from + seg * t).distance_squared_to(c) <= b["radius"] * b["radius"]:
			return true

	return false


## Whether [param npc] can perceive [param cand] right now, ignoring commitment.
## Sight is range + cone + optional occlusion; hearing is range only, so there is no perfect blind spot behind.
func perceives(npc: GSNpcInstance, cand: Candidate) -> bool:
	if npc == null or cand == null or not npc.is_alive() or npc.def == null:
		return false

	if cand.faction == npc.def.faction:
		return false

	return _perceives_at(npc, cand, cand.position - npc.position())


## [method perceives] past the faction test, with the offset already taken.
func _perceives_at(npc: GSNpcInstance, cand: Candidate, to_target: Vector3) -> bool:
	sight_checks += 1

	var distance := to_target.length()

	if distance <= 0.0001:
		return true

	# Hearing first: one compare and no raycast.
	if distance <= minf(npc.def.hearing_range, cand.loudness):
		return true

	if now < npc.blind_until:
		return false

	if distance > npc.def.sight_range * maxf(npc.sight_scale, 0.0):
		return false

	if sight_blocked(npc.position() + Vector3.UP * npc.def.eye_height, cand.position):
		return false

	if npc.def.sight_half_angle_deg < 180.0:
		var angle := npc.facing().angle_to(to_target / distance)
		if angle > npc.def.sight_half_angle():
			return false

	if npc.def.require_line_of_sight and line_of_sight_enabled:
		return _has_line_of_sight(npc, cand)

	return true


func _has_line_of_sight(npc: GSNpcInstance, cand: Candidate) -> bool:
	if not (npc.node is Node3D):
				# A 2D NPC has no 3D physics world to cast through, and "blocked" would blind it permanently.
				# A 2D game wanting occlusion sets `line_of_sight` false on the definition and tests itself.
		return true

	var world := (npc.node as Node3D).get_world_3d()  # perf-lint: allow singleton_lookup each NPC's own world; NPCs may live in different viewports

	if world == null:
		# No physics world means no walls to be blocked by. Returning false here would
		# blind every NPC in a scene that has not been added to a viewport yet, which
		# is exactly the state a spawner is in for one frame after it spawns one.
		return true

	los_casts += 1

	# One query reused (main thread only), from the eyes: see [member GSNpcDef.eye_height].
	_ray.from = npc.position() + Vector3.UP * npc.def.eye_height
	_ray.to = cand.position
	_ray.collision_mask = occlusion_mask
	# By RID, which is what `exclude` takes; a body that is not a CollisionObject3D is not in
	# the physics world, so it needs no exclusion.
	if npc.node is CollisionObject3D:
		_ray_self[0] = (npc.node as CollisionObject3D).get_rid()
		_ray.exclude = _ray_self
	elif not _ray.exclude.is_empty():
		_ray.exclude = _ray_none

	return world.direct_space_state.intersect_ray(_ray).is_empty()  # perf-lint: allow singleton_lookup the space of this NPC's world, read once per cast


## Picks or keeps a target for [param npc]. Returns its id, or empty for none.
## [param now_arg] is simulated seconds (kept in [member now]). Candidates within reach are tested nearest first, at most
## [param candidate_cap], plus the committed one.
func update_target(npc: GSNpcInstance, candidates: Array, now_arg: float,
		candidate_cap: int = 32) -> StringName:
	if npc == null or not npc.is_alive() or npc.def == null:
		return &""

	now = now_arg
	var packed := _one_packed
	packed.fill(candidates)
	var nat := native()

	if nat != null:
		# Only the spawner's pass keeps `sense_quiet`; this one leaves it as it was.
		var quiet := npc.sense_quiet
		_one_due.append(npc)
		_batched().perceive(self, nat, _one_due, packed, candidates, now_arg, candidate_cap, null)
		_one_due.clear()
		npc.sense_quiet = quiet
		return npc.target_id

	var held := packed.index_of(npc.target_id)
	rank_into(npc.position(), reach_of(npc), npc.def.hearing_range, packed.faction_of(npc.def.faction),
		packed.positions, packed.loudness, packed.factions, candidate_cap, _one_keys, _one_order)
	return decide(npc, candidates, _one_order, held, now_arg)


## [method update_target] for each of [param npcs] in one pass, native when [method native] answers: what a game that
## runs its own NPCs calls once a tick. The answers are on the NPCs. A subclass gets one [method update_target] each.
func update_targets(npcs: Array[GSNpcInstance], candidates: Array, now_arg: float, candidate_cap: int = 32) -> void:  # perf-lint: allow untyped_array the candidates are a plain Array in every senses call
	if get_script() != GSNpcSenses:
		for npc in npcs:
			var _target := update_target(npc, candidates, now_arg, candidate_cap)
		return

	now = now_arg
	_batched().update(self, npcs, candidates, now_arg, candidate_cap)


func _batched() -> RefCounted:
	if _batch == null:
		_batch = load("res://addons/gs_npc/runtime/gs_npc_senses_batch.gd").new()

	return _batch


## Candidates as packed arrays, built once a tick on the main thread: what [method rank] reads,
## on any thread.
class Packed:
	extends RefCounted

	var positions := PackedVector3Array()
	var loudness := PackedFloat64Array()
	var factions := PackedInt32Array()
	## Each candidate's id as the index of the first candidate with it (-1 for a missing one).
	var firsts := PackedInt32Array()
	## The ids of [method fill_rows], as the caller's own Array; empty after [method fill].
	var names: Array = []  # perf-lint: allow untyped_array compared by identity, as the native Array comes
	var _faction_ids: Dictionary = {}
	var _index: Dictionary = {}

	## [method fill] from columns, everybody of [param faction]. Ids and factions are kept while [param p_names] is the
	## same Array; the columns are taken as they are.
	func fill_rows(p_names: Array, p_positions: PackedVector3Array, p_loudness: PackedFloat64Array, faction: StringName) -> void:  # perf-lint: allow untyped_array as above
		positions = p_positions
		loudness = p_loudness

		if is_same(p_names, names) and factions.size() == p_names.size() and (names.is_empty() or _faction_ids.has(faction)):
			return

		names = p_names
		var n := names.size()
		factions.resize(n)
		factions.fill(0)
		firsts.resize(n)
		_faction_ids.clear()
		_index.clear()

		if n > 0:
			_faction_ids[faction] = 0

		for i in n:
			firsts[i] = _index.get_or_add(names[i], i)

	func fill(candidates: Array) -> void:
		names = []  # perf-lint: allow alloc drops the caller's rows; a list and rows are never mixed in one tick
		var n := candidates.size()
		positions.resize(n)
		loudness.resize(n)
		factions.resize(n)
		firsts.resize(n)
		_faction_ids.clear()
		_index.clear()

		for i in n:
			var cand := candidates[i] as Candidate

			if cand == null:
				factions[i] = -2
				loudness[i] = 0.0
				firsts[i] = -1
				continue

			positions[i] = cand.position
			loudness[i] = cand.loudness
			factions[i] = _faction_ids.get_or_add(cand.faction, _faction_ids.size())
			firsts[i] = _index.get_or_add(cand.id, i)

	## The faction's number in [member factions], or -1 when no candidate has it.
	func faction_of(faction: StringName) -> int:
		return _faction_ids.get(faction, -1)

	## The first candidate with [param id], or -1.
	func index_of(id: StringName) -> int:
		return -1 if id == &"" else int(_index.get(id, -1))


## How far [param npc] sees, after its [member GSNpcInstance.sight_scale].
static func reach_of(npc: GSNpcInstance) -> float:
	return npc.def.sight_range * maxf(npc.sight_scale, 0.0)


## The candidates an NPC at [param here] could perceive by range alone, nearest first, at most
## [param cap] (0 = all of them): [method rank_many] for one NPC.
static func rank(here: Vector3, sight: float, hearing: float, own_faction: int,
		packed: Packed, cap: int) -> PackedInt32Array:
	var order := PackedInt32Array()  # perf-lint: allow alloc one-NPC convenience; update_target ranks into its own buffers
	rank_into(here, sight, hearing, own_faction, packed.positions, packed.loudness, packed.factions, cap,
		PackedInt64Array(), order)  # perf-lint: allow alloc one-NPC convenience; update_target ranks into its own buffers
	return order


## [method rank] for NPCs [param from] to [param to] (exclusive) of the per-NPC arrays, one
## [PackedInt32Array] each. Pure over packed data, so it may run on a worker thread.
static func rank_many(from: int, to: int, here: PackedVector3Array, sight: PackedFloat64Array,
		hearing: PackedFloat64Array, own: PackedInt32Array, positions: PackedVector3Array,
		loudness: PackedFloat64Array, factions: PackedInt32Array, cap: int) -> Array:
	var out: Array = []  # perf-lint: allow alloc the chunk's result; runs on worker threads, so no shared buffer
	var keys := PackedInt64Array()  # perf-lint: allow alloc one sort buffer per chunk, reused for each NPC in it

	for j in range(from, to):
		var order := PackedInt32Array()  # perf-lint: allow alloc each NPC's answer is kept in the result
		rank_into(here[j], sight[j], hearing[j], own[j], positions, loudness, factions, cap, keys, order)
		out.append(order)

	return out


## One NPC's [method rank] into caller-owned buffers: [param order] is resized and overwritten with the
## answer, [param keys] is scratch. Allocates nothing once the buffers have grown; pure, so any thread.
static func rank_into(at: Vector3, seen: float, heard: float, mine: int, positions: PackedVector3Array,
		loudness: PackedFloat64Array, factions: PackedInt32Array, cap: int, keys: PackedInt64Array,
		order: PackedInt32Array) -> void:
	var _cleared := keys.resize(0)

	for i in positions.size():
		var f := factions[i]

		if f == mine or f == -2:
			continue

		var d2 := at.distance_squared_to(positions[i])
		var reach := maxf(seen, minf(heard, loudness[i]))

		# Out of reach is never perceived, so it never takes a slot of the cap.
		if d2 > reach * reach and d2 > 0.00000001:
			continue

		# Distance in 1/1024 m^2 above the index: one native sort is the nearest-first order.
		var _pushed := keys.push_back((int(d2 * 1024.0) << 20) | i)

	keys.sort()
	var _sized := order.resize(keys.size() if cap <= 0 else mini(keys.size(), cap))

	for r in order.size():
		order[r] = keys[r] & 0xFFFFF


## Commits [param npc] given [param order] from [method rank] over [param candidates]:
## tests in order until one is perceived (the nearest, so nothing further can be better), and
## the committed candidate ([param held], its index or -1) too. Main thread: it casts rays.
func decide(npc: GSNpcInstance, candidates: Array, order: PackedInt32Array, held: int,
		now_arg: float) -> StringName:
	now = now_arg
	if npc == null or not npc.is_alive() or npc.def == null:
		return &""

	var here := npc.position()
	var best: Candidate = null
	var best_distance := INF
	var committed: Candidate = null
	var committed_distance := INF
	var held_tested := false
	var held_cand: Candidate = null

	if held >= 0 and held < candidates.size():
		held_cand = candidates[held] as Candidate
		if held_cand != null and (held_cand.id != npc.target_id or held_cand.faction == npc.def.faction):
			held_cand = null

	if prune_by_held and held_cand != null:
		# Held and perceived: only a rival under switch_ratio of its distance can change the
		# answer, so the pass stops after the last such rival in order. Not perceived: the
		# full pass below, which reuses this result instead of casting again.
		if _perceives_at(npc, held_cand, held_cand.position - here):
			return _decide_held(npc, candidates, order, held, held_cand)
		held_tested = true

	for index in order:
		var cand := candidates[index] as Candidate

		if index == held:
			if held_tested and prune_by_held:
				continue
			held_tested = true

		if _perceives_at(npc, cand, cand.position - here):
			best = cand
			best_distance = here.distance_to(cand.position)

			if index == held:
				committed = cand
				committed_distance = best_distance
			break

	if not held_tested and held_cand != null and _perceives_at(npc, held_cand, held_cand.position - here):
		committed = held_cand
		committed_distance = here.distance_to(held_cand.position)

	return _commit(npc, best, best_distance, committed, committed_distance)


## The commitment half of [method decide]: stickiness, grace and the first commitment.
func _commit(npc: GSNpcInstance, best: Candidate, best_distance: float, committed: Candidate,
		committed_distance: float) -> StringName:
	if committed != null:
		npc.target_seen_at = now
		npc.engaged_at = now

		# The stickiness. A rival has to beat the committed target by the ratio, not
		# merely tie with it, or two candidates at the same range flip every tick.
		if best != null and best.id != committed.id \
				and best_distance < committed_distance * switch_ratio:
			npc.target_id = best.id
			npc.target_since = now
			return npc.target_id

		return npc.target_id

	if npc.has_target():
		# Committed target not perceived this pass. Keep chasing until the grace
		# expires — but a perceived rival ends it immediately, because an NPC that
		# ignored the player hitting it to chase one that left is worse than either.
		if best != null:
						# A different rival is a new commitment and the reaction time restarts. Guarded on the id:
						# re-perceiving the SAME target after a gap would otherwise restart the clock for ever.
			if npc.target_id != best.id:
				npc.target_since = now

			npc.target_id = best.id
			npc.target_seen_at = now
			npc.engaged_at = now
			return npc.target_id

		if now - npc.target_seen_at < commitment_grace:
			return npc.target_id

		npc.target_id = &""
		return &""

	if best != null:
		# The first commitment: nothing was held, and something is now.
		npc.target_id = best.id
		npc.target_seen_at = now
		npc.engaged_at = now
		npc.target_since = now

	return npc.target_id


## [method decide] once the held target is perceived: the first perceived in [param order] up
## to the last rival nearer than switch_ratio of its distance, which is what the full pass's
## first perceived would be wherever the answer could differ.
func _decide_held(npc: GSNpcInstance, candidates: Array, order: PackedInt32Array, held: int,
		held_cand: Candidate) -> StringName:
	var here := npc.position()
	var limit := here.distance_to(held_cand.position) * switch_ratio
	var last := -1

	for r in order.size():
		if here.distance_to((candidates[order[r]] as Candidate).position) < limit:
			last = r

	npc.target_seen_at = now
	npc.engaged_at = now

	for r in last + 1:
		var index := order[r]

		if index == held:
			break

		var cand := candidates[index] as Candidate

		if _perceives_at(npc, cand, cand.position - here):
			if cand.id != held_cand.id and here.distance_to(cand.position) < limit:
				npc.target_id = cand.id
				npc.target_since = now
			break

	return npc.target_id


## The native pass, configured with these settings, or null when it is off, not loaded, or this is a subclass.
func native() -> Object:
	if not native_enabled or get_script() != GSNpcSenses or not ClassDB.class_exists(NATIVE_CLASS):
		return null

	if _native == null:
		_native = ClassDB.instantiate(NATIVE_CLASS)

	_native.configure(switch_ratio, commitment_grace, line_of_sight_enabled, prune_by_held, occlusion_mask)
	return _native


## The live blockers as 5 floats each (centre xyz, radius, until), in [member _blockers] order; drops
## the expired ones, as [method sight_blocked] would before it read them.
func packed_blockers() -> PackedFloat64Array:
	var out := PackedFloat64Array()

	for i in range(_blockers.size() - 1, -1, -1):
		if now >= _blockers[i]["until"]:
			_blockers.remove_at(i)

	for b: Dictionary in _blockers:
		var c: Vector3 = b["center"]
		out.append(c.x)
		out.append(c.y)
		out.append(c.z)
		out.append(b["radius"])
		out.append(b["until"])

	return out


func describe() -> Dictionary:
	return {
		"switch_ratio": switch_ratio,
		"grace": commitment_grace,
		"sight_checks": sight_checks,
		"los_casts": los_casts,
	}
