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

## Simulated seconds of the latest [method update_target], what blindness and blocker expiry read.
var now: float = 0.0

var sight_checks: int = 0
var los_casts: int = 0

## Kept for the games that still set it; the pass is always gs-sim's.
var native_enabled: bool = true

## NPCs decided by gs-sim.
var native_decided: int = 0

const NATIVE_CLASS := &"GSSimNpcSenses"

## What a subclass may override; [method update_target] and [method perceives] are asked wherever one does.
const ASK_HOOK: PackedStringArray = ["update_target"]
const SEE_HOOK: PackedStringArray = ["perceives"]
## Methods this class no longer has: a subclass still declaring one is told, never silently ignored.
const GONE_HOOKS: PackedStringArray = ["decide", "_perceives_at", "_has_line_of_sight"]

static var _library: Object = null
static var _missing := false
static var _told: Dictionary = {}

var _blockers: Array = []
var _next_blocker: int = 1
var _packed := Packed.new()
var _due: Array[GSNpcInstance] = []


func _init() -> void:
	var script: Script = get_script()

	if script == GSNpcSenses or _told.has(script):
		return

	_told[script] = true

	for hook in GONE_HOOKS:
		if has_method(hook):
			push_error("%s overrides %s(), which GSNpcSenses no longer calls: override perceives() or update_target()" % [script.resource_path, hook])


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

	var rows := packed_blockers()
	var nat := library()
	return nat != null and nat.blocked(rows, now, from, to)  # perf-lint: allow dynamic_call GSSimNpcSenses, by name


## Whether [param npc] can perceive [param cand] right now, ignoring commitment.
## Sight is range + cone + optional occlusion; hearing is range only, so there is no perfect blind spot behind.
func perceives(npc: GSNpcInstance, cand: Candidate) -> bool:
	if npc == null or cand == null or not npc.is_alive() or npc.def == null:
		return false

	if cand.faction == npc.def.faction:
		return false

	var nat := library()
	return nat != null and nat.perceives(self, npc, cand, now, packed_blockers())  # perf-lint: allow dynamic_call GSSimNpcSenses, by name


## Picks or keeps a target for [param npc]. Returns its id, or empty for none.
## [param now_arg] is simulated seconds (kept in [member now]). Candidates within reach are tested nearest first, at most
## [param candidate_cap], plus the committed one.
func update_target(npc: GSNpcInstance, candidates: Array, now_arg: float,
		candidate_cap: int = 32) -> StringName:
	if npc == null or not npc.is_alive() or npc.def == null:
		return &""

	_packed.fill(candidates)
	# Only a pass over many keeps `sense_quiet`; this one leaves it as it was.
	var quiet := npc.sense_quiet
	_due.append(npc)
	sense(_due, _packed, candidates, now_arg, candidate_cap)
	_due.clear()
	npc.sense_quiet = quiet
	return npc.target_id


## [method update_target] for each of [param npcs] in one gs-sim call: what a game that runs its own NPCs calls once a
## tick. The answers are on the NPCs. A subclass with an [method update_target] of its own is asked per NPC.
func update_targets(npcs: Array[GSNpcInstance], candidates: Array, now_arg: float, candidate_cap: int = 32) -> void:  # perf-lint: allow untyped_array the candidates are a plain Array in every senses call
	if asks_per_npc():
		for npc in npcs:
			var _target := update_target(npc, candidates, now_arg, candidate_cap)
		return

	_packed.fill(candidates)
	sense(npcs, _packed, candidates, now_arg, candidate_cap)


## Whether this class decides one NPC at a time, by an [method update_target] of its own.
func asks_per_npc() -> bool:
	return GSNativeHooks.overridden(self, GSNpcSenses, ASK_HOOK, "npc senses")


## Whether this class has a [method perceives] of its own, which gs-sim then asks with the candidate as an object.
func sees_per_npc() -> bool:
	return GSNativeHooks.overridden(self, GSNpcSenses, SEE_HOOK, "npc sight")


## The pass over [param due] in gs-sim. [param list] is [param packed]'s candidates as objects, read only when they did
## not come as rows or [method sees_per_npc]. [param emitter], if any, emits `target_changed` right after an NPC whose
## target changed. Main thread: the pass casts rays.
func sense(due: Array[GSNpcInstance], packed: Packed, list: Array, now_arg: float, cap: int, emitter: Object = null) -> void:  # perf-lint: allow untyped_array the candidates are a plain Array in every senses call
	now = now_arg
	var nat := library()

	if nat != null:
		nat.sense(self, due, packed, list, now_arg, cap, packed_blockers(), emitter)  # perf-lint: allow dynamic_call GSSimNpcSenses, by name


## gs-sim's `GSSimNpcSenses`, or null (said once) without it: nobody perceives anything then.
static func library() -> Object:
	if _library == null and not _missing:
		if ClassDB.class_exists(NATIVE_CLASS):
			_library = ClassDB.instantiate(NATIVE_CLASS)
		else:
			_missing = true
			push_error("gs-npc needs a gs-sim with %s: no NPC perceives anything" % NATIVE_CLASS)

	return _library


## Candidates as packed arrays, built once a tick: what gs-sim ranks.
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

	## The candidates as [Candidate]s, read in gs-sim.
	func fill(candidates: Array) -> void:
		var nat := GSNpcSenses.library()

		if nat != null:
			nat.pack(self, candidates)  # perf-lint: allow dynamic_call GSSimNpcSenses, by name

	## The faction's number in [member factions], or -1 when no candidate has it.
	func faction_of(faction: StringName) -> int:
		return _faction_ids.get(faction, -1)

	## The first candidate with [param id], or -1.
	func index_of(id: StringName) -> int:
		return -1 if id == &"" else int(_index.get(id, -1))


## How far [param npc] sees, after its [member GSNpcInstance.sight_scale].
static func reach_of(npc: GSNpcInstance) -> float:
	return npc.def.sight_range * maxf(npc.sight_scale, 0.0)


## The live blockers as 5 floats each (centre xyz, radius, until), in [member _blockers] order; drops
## the expired ones.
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
