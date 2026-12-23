@tool
class_name GSNpcSpawner
extends Node

## Spawns, senses, thinks, hurts and reclaims. The node a game with NPCs adds.
## Server-authoritative, NPCs not predicted (pathfinder and solver are not reproducible); see [GSNpcNetSync].
## It does not own the tick: the game calls [method tick] at its fixed rate, so a suite can step it a thousand times.

const CHANNEL := "npc"

## An NPC entered the world.
signal spawned(npc: GSNpcInstance)

## One left it. [param reason] is one of the REASON_* constants.
signal removed(npc: GSNpcInstance, reason: StringName)

## An NPC took damage. Fired after the health has already been reduced.
signal damaged(npc: GSNpcInstance, amount: float, by: StringName)

## Its health reached zero. Fired before [signal removed], while the node still exists.
## Separate from [signal removed]: dying scores and drops loot, reclaiming is a director tidying up.
signal died(npc: GSNpcInstance, by: StringName)

## An NPC committed to something new, or let go. [param target] may be empty.
signal target_changed(npc: GSNpcInstance, target: StringName)

## A spawn was refused, and why.
signal refused(owner_id: StringName, npc_id: StringName, reason: String)

const REASON_KILLED := &"killed"
const REASON_RECLAIMED := &"reclaimed"
const REASON_LEFT := &"left"
const REASON_CLEANUP := &"cleanup"
const REASON_ADMIN := &"admin"

@export_group("Content")

@export var catalogue: GSNpcCatalogue = null

@export var limits: GSNpcLimits = null

@export_group("Wiring")

## Where spawned NPCs are added. Defaults to this node.
@export var world_ref: GSNodeRef = null

@export_group("Role")

## Whether this spawner may actually create NPCs. False on a client.
## Every mutating method refuses first on a non-authoritative spawner: a client that could spawn fills the world.
@export var authoritative: bool = false

## Whether this spawner serves a 2D world.
## One flag set beside `authoritative`: a spawner serves one world. [method spawn_group] and [GSNpcDirector]
## read it; [method spawn] and [method spawn_2d] stay separate, since a Vector3 caller and a Vector2 caller differ.
@export var two_dimensional: bool = false

@export_group("Randomness")

## The session's seed for NPC choices: every NPC's [member GSNpcInstance.seed] is derived from it.
## A game sets it from its own session or match seed so a replay can be given the recorded run's.
## Left at zero, the same spawns make the same choices, which is what a suite wants.
@export var seed_base: int = 0

## The game's own stable number for an NPC, or none. `func(npc: GSNpcInstance) -> int`.
## Called once per spawn before the brain is bound; usually the entity id. Zero or no callable falls back to the
## spawn count. A [Callable] because naming GameSpice Entity would break parsing without it. Never return `get_instance_id()`.
var seed_source: Callable = Callable()

@export_group("Navigation")

## Remove the corners the grid put in a path that the world does not have.
## On: a two-metre grid turns in eight directions, so NPCs would walk a visible staircase.
## Off is for a game whose own follower smooths.
@export var smooth_paths: bool = true

## How many of a path's first points are smoothed; 0 smooths all of it.
## A follower walks a few metres of a path before repathing, so the far end is smoothed for nobody, and
## smoothing whole paths was most of a path's cost on a fifteen-thousand-point map. 16 suits a 1.5 s repath.
@export var smooth_horizon: int = 0

## Walk toward an unreachable goal rather than standing still.
## On, as in [method GSNpcBrain.steer_along_path]: an NPC that stops dead when the generator missed a corner
## is a bug nobody can see the cause of.
@export var allow_partial_paths: bool = true

@export_group("Perception")

## Physics collision mask the line-of-sight raycast uses.
@export_flags_3d_physics var occlusion_mask: int = 1

## Navigation for the map currently loaded, or null for a game that paths its own way.
var nav: GSNpcNavGraph = null

## Path -> the scene or brain script loaded from it, held for as long as the spawner lives. See [method warm].
var _held: Dictionary = {}

## Shared perception. One object, because its tuning is the world's rather than an NPC's — two NPCs that gave up
## on a target at different ranges would be a game design decision, and it belongs in the definition.
var senses: GSNpcSenses = null

## Worker threads ranking candidates for a perception pass ([method GSNpcSenses.rank], over
## packed data); rays and commitment stay on this thread. 0 inline, -1 automatic. A host copies
## its own setting here (GameSpice Server's [code]sv_threads_npc[/code]); off on a machine without threads.
var sense_workers: int = 0

## NPCs ranked per worker task: fewer, larger tasks keep the fork cheap.
const SENSE_CHUNK := 16

## How far a goal may move before a path is recomputed, in metres.
var repath_drift: float = 2.5

## The goal may also move this share of the distance to it before a repath: a chaser far off
## does not need a new route for every step its quarry takes. 0 is [member repath_drift] alone.
var repath_drift_ratio: float = 0.0

## Seconds between forced repaths even when the goal has not moved.
var repath_interval: float = 1.5

## Seconds per metre to the goal added to the forced repath: a far NPC re-plans less often than
## one at its quarry's heels. 0 is [member repath_interval] alone.
var repath_interval_per_m: float = 0.0

## Worker threads answering a tick's repaths together ([method GSNpcNavGraph.find_paths]).
## 0 searches inline. Above 0 (-1 automatic) a repath is queued and answered after every brain has thought,
## so that think follows the old path. A host copies GameSpice Server's `sv_threads_npc` here.
var path_workers: int = 0

## Queue every repath and answer it after the brains think even at [member path_workers] 0, so a run
## gets the same paths at any worker count. Off, 0 workers searches inline, a tick earlier than pooled.
var deferred_paths: bool = false

## Worker threads for the decide step of brains that [method GSNpcBrain.splits_think] and are thread safe.
## 0 decides inline. The result is identical either way: apply runs in NPC order after the join.
var think_workers: int = 0

## [member think_workers] when set, else [member GSNpcLimits.think_workers].
func effective_think_workers() -> int:
	if think_workers != 0 or limits == null:
		return think_workers
	return limits.think_workers


## Count the ticks of brains that [method GSNpcBrain.paces] in one batch per tick, and call only the ones due
## (see [GSNpcPacing]). Off, every brain is called every tick and counts for itself. Same thoughts either way.
var pacing: bool = false

## Hold the pacing natively (gs-sim's `GSSimThinkPacer`) when it is loaded; the script pacer otherwise.
var pacing_native: bool = true

## Check every native pacer answer bit for bit against the script pacer ([member pacing_mismatches]); for suites.
var pacing_verify: bool = false

## Pacer answers compared, and how many differed, under [member pacing_verify].
var pacing_checked: int = 0
var pacing_mismatches: int = 0


# The helpers by path, not by name: each names this class back, and a script loop stays in memory
# for good (Godot 4.7). Their classes: GSNpcPathing, GSNpcPacing, GSNpcPerception, GSNpcSpawning, GSNpcProximity.
var _pathing: RefCounted = load("res://addons/gs_npc/runtime/gs_npc_pathing.gd").new(self)
var _pacing: RefCounted = load("res://addons/gs_npc/runtime/gs_npc_pacing.gd").new(self)
var _perception: RefCounted = load("res://addons/gs_npc/runtime/gs_npc_perception.gd").new(self)
var _spawning: RefCounted = load("res://addons/gs_npc/runtime/gs_npc_spawning.gd").new(self)
var _proximity: RefCounted = load("res://addons/gs_npc/runtime/gs_npc_proximity.gd").new(self)

## The tick's steers in one batch (a [GSNpcSteering]), off until `steering.enabled`.
var steering: RefCounted = load("res://addons/gs_npc/runtime/gs_npc_steering.gd").new()

## Instance id -> GSNpcInstance.
var _npcs: Dictionary = {}

## Kind id -> how many of that kind are alive. Kept rather than counted, because the
## per-kind cap is checked on every spawn and a director spawning a wave asks it
## dozens of times in one tick.
var _by_kind: Dictionary = {}

## Owner id -> Array[int] of instance ids.
var _by_owner: Dictionary = {}

## Owner id -> simulated seconds when they last spawned one.
var _last_spawn: Dictionary = {}

## What the NPCs can perceive this tick. Rebuilt by the host; never cached across
## ticks, because a candidate list held across ticks is a list of where people were.
var _candidates: Array = []
var _split: Array[GSNpcBrain] = []  ## This tick's split-think brains; filled and emptied by [method _think].
var _gathered: Array[Variant] = []  ## What each of [member _split] gathered.
const _NO_IDS: Array = []  ## No NPC ids. Read only.

## Candidate id -> position, for [method candidate_position]. Rebuilt with the list.
var _candidate_positions: Dictionary = {}

## Simulated seconds. Advanced by [method tick], never a wall clock.
var _now: float = 0.0

## Whole simulated ticks. What perception staggering is keyed on.
var _ticks: int = 0

var _world: Node = null

var spawn_count: int = 0

var refusal_count: int = 0
var kill_count: int = 0
var reclaim_count: int = 0


func _ready() -> void:
	if Engine.is_editor_hint():
		return

	limits = limits if limits != null else GSNpcLimits.new()
	senses = senses if senses != null else GSNpcSenses.new()

	senses.occlusion_mask = occlusion_mask

	var valid := limits.validate()

	if not valid.ok:
		GSLog.warn(CHANNEL, "npc limits are not usable", {"why": valid.error.message})


## Adopts navigation for the map now loaded. Null clears it.
## Called on every map change: navigation is per map, and a stale graph walks NPCs through walls,
## which is worse than none.
func set_nav_data(data: GSNpcNavData) -> GSResult:
	_pathing.reset()

	if data == null:
		nav = null
		return GSResult.success(null)

	var graph := GSNpcNavGraph.new()
	var built := graph.rebuild(data)

		# Logged here, where a nav file meets the running server. Refused is WARN (NPCs walk straight at goals;
		# regenerate the file); adopted is INFO once per map, since "NPCs walk through walls" is first answered
		# by whether navigation loaded at all.
	if not built.ok:
		nav = null
		GSLog.warn(CHANNEL, "navigation refused; npcs will walk straight at goals", {
			"map": String(data.map_id), "why": built.error.message,
		})
		return built.wrap("Navigation for this map was refused.")

	nav = graph

	GSLog.info(CHANNEL, "navigation adopted", {
		"map": String(data.map_id),
		"points": data.point_count(),
		"edges": data.edge_count(),
	})

	return GSResult.success(nav)


func has_nav() -> bool:
	return nav != null and nav.is_ready()


## The next point [param npc] should walk toward to reach [param goal].
## Called by [GSNpcBrain.steer_along_path]. Recomputes the path when drifted or expired, and returns
## the goal itself when there is no navigation, which is the documented fallback.
func path_toward(npc: GSNpcInstance, path: GSNpcPath, goal: Vector3) -> Vector3:
	return _pathing.path_toward(npc, path, goal)


## Answers every repath queued this tick, on [member path_workers]; [method tick] calls it after
## the brains think. The paths get exactly what an inline search would have given them.
func answer_paths() -> void:
	_pathing.answer()


## What the NPCs may perceive this tick. Called by the host before [method tick].
## Pushed, not pulled, which keeps GameSpice Combat and Net out: an id, a position, a faction and a loudness each.
func set_candidates(candidates: Array) -> void:
	_perception.rows = false
	_candidates = candidates
	_candidate_positions.clear()

	for entry in candidates:
		var cand := entry as GSNpcSenses.Candidate

		if cand != null:
			_candidate_positions[cand.id] = cand.position


## [method set_candidates] as columns, all of [param faction]: see [method GSNpcPerception.take_rows].
func set_candidate_rows(names: Array, positions: PackedVector3Array, loudness: PackedFloat64Array, faction: StringName) -> void:  # perf-lint: allow untyped_array kept and compared by identity, as the native Array comes
	_perception.take_rows(names, positions, loudness, faction)


## Every candidate's position from the last [method set_candidates] (what a level-of-detail scheduler measures from).
func candidate_positions() -> Array:
	return Array(_perception.packed.positions) if _perception.rows else _candidate_positions.values()  # perf-lint: allow alloc asked by a scheduler, and values() makes one too


## Where a candidate was when the list was last set, or [param fallback].
func candidate_position(id: StringName, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	return _perception.position_of(id, fallback)


func candidate_count() -> int:
	return _perception.packed.positions.size() if _perception.rows else _candidates.size()


## The candidates last set, as the same array (rows are made into one when asked). Treat it as read-only.
func candidates() -> Array:
	return _perception.candidates()


## One simulated tick: perceive, think, reclaim.
## Perception first so a brain thinks about this tick's world; reclaim last so an NPC that acquired
## a target this tick is not reclaimed for having had none.
func tick(delta: float) -> void:
	if not authoritative:
		return

	_now += delta
	_ticks += 1

	_perception.perceive()
	_think(delta)
	_perception.reclaim()


func _think(delta: float) -> void:
	_split.clear(); _gathered.clear()
	_pacing.sync()
	steering.begin()
	_pacing.think(delta, _split, _gathered)

	if not _split.is_empty():
		_decide_and_apply(_split, _gathered)
		_split.clear(); _gathered.clear()  # A removed NPC's brain is not kept until the next tick.

	steering.flush()
	answer_paths()


## [param npc]'s brain set its think interval to [param every] outside its own think (a stagger); see
## [method GSNpcBrain.pace_every]. Nothing to do unless [member pacing] is on.
func pace_every(npc: GSNpcInstance, every: int) -> void:
	_pacing.every(npc, every)


## [param npc]'s brain may have started or stopped pacing (a drive taken or let go).
func pace_changed(npc: GSNpcInstance) -> void:
	_pacing.changed(npc)


## Whether pacing is on and held natively, as of the last tick.
func pacing_is_native() -> bool:
	return _pacing.native()


## Decide for every gathered brain (pooled when allowed and every brain is thread safe), then apply in gather order.
func _decide_and_apply(split: Array, gathered: Array) -> void:
	var pooled := split.all(func(b: GSNpcBrain) -> bool: return b.is_thread_safe())
	var intents := GSParallel.run(
		func(i: int) -> Variant: return (split[i] as GSNpcBrain)._npc_decide(gathered[i]),
		split.size(), &"npc_think", effective_think_workers() if pooled else 0,
		func(a: Variant, b: Variant) -> String: return "" if var_to_str(a) == var_to_str(b) else "%s vs %s" % [a, b]  # perf-lint: allow string_build GSParallel calls it only in verify mode
	)

	for i in split.size():
		var brain: GSNpcBrain = split[i]

		# An earlier apply may have killed this NPC (a blast); its intent is dropped, as a dead brain's think is.
		if brain.npc != null and brain.npc.is_alive():
			brain._npc_apply(intents[i])


## Spawns one NPC. Null on refusal, with [signal refused] emitted.
func spawn(
	npc_id: StringName,
	at: Vector3,
	owner_id: StringName = &"",
	orientation: Basis = Basis.IDENTITY
) -> GSNpcInstance:
	return _spawning.spawn(npc_id, at, owner_id, orientation)


## The same spawn, into a 2D world.
## The plane is XZ: `at` is `(x, y)` and becomes `(x, 0, y)` inside this addon. A 2D definition should
## set `line_of_sight` false: there is no 3D physics world to cast through.
func spawn_2d(
	npc_id: StringName,
	at: Vector2,
	owner_id: StringName = &"",
	rotation: float = 0.0
) -> GSNpcInstance:
	return _spawning.spawn_2d(npc_id, at, owner_id, rotation)


## The seed an NPC gets for [param subject], a stable per-spawn number. Above 1, always.
## Two stream names, so the game's number 5 and this spawner's fifth spawn are different seeds
## when seed_source answers for some NPCs and not others.
func seed_for(subject: int, from_game: bool = false) -> int:
	return _spawning.seed_for(subject, from_game)


## Spawns up to [param count] of one kind around [param at]. Returns what was made.
## Capped by [member GSNpcLimits.burst_cap] (0 = unlimited): a director asking for a wave versus a bug asking for ten thousand.
func spawn_group(
	npc_id: StringName,
	at: Vector3,
	count: int,
	spread: float = 3.0,
	owner_id: StringName = &""
) -> Array[GSNpcInstance]:
	return _spawning.spawn_group(npc_id, at, count, spread, owner_id)


## Whether one more of [param def] may exist right now.
func may_spawn(def: GSNpcDef, owner_id: StringName = &"") -> GSResult:
	return _spawning.may_spawn(def, owner_id)


## Where an NPC asked for at [param at] would actually stand.
## Separate from [method spawn] so a director can ask first: a wave with three legal positions of eight
## should spawn three, not eight in a wall.
func place(at: Vector3) -> GSResult:
	return _spawning.place(at)


## Builds and attaches the brain named by the definition.
## Loaded by path, as in [GSNpcBrain]: a class_name cannot be resolved inside a mounted pack.
func attach_brain(npc: GSNpcInstance) -> GSResult:
	return _spawning.attach_brain(npc)


func _refuse(owner_id: StringName, npc_id: StringName, reason: String) -> void:
	refusal_count += 1
	refused.emit(owner_id, npc_id, reason)


## Hurts an NPC. Returns how much health it actually lost.
## Handled here when GameSpice Combat is absent; a game with GameSpice Combat calls [method report_death] from its health
## component instead. Both end at the same [signal died], so scoring is written once.
func damage(instance_id: int, amount: float, by: StringName = &"") -> float:
	if not authoritative or amount <= 0.0:
		return 0.0

	var npc := get_npc(instance_id)

	if npc == null or not npc.is_alive():
		return 0.0

	var before := npc.health
	npc.health = maxf(npc.health - amount, 0.0)

		# Being hurt is being engaged, from wherever: otherwise an NPC shot from beyond its sight range
		# is a reclaim candidate while being killed.
	npc.engaged_at = _now

		# The brain is told before the signal, and at all: `GSNpcBrain._npc_damaged` was once declared and
		# called by nothing, so NPCs never flinched, called for help or fled, with no error anywhere.
	if npc.brain != null:
		(npc.brain as GSNpcBrain).damaged(before - npc.health, by)

	damaged.emit(npc, before - npc.health, by)

	if npc.health <= 0.0:
		report_death(instance_id, by)

	return before - npc.health


## Declares an NPC dead. Called by [method damage], or by a game whose health is
## GameSpice Combat's.
func report_death(instance_id: int, by: StringName = &"") -> bool:
	var npc := get_npc(instance_id)

	if npc == null or not npc.alive:
		return false

	npc.health = 0.0
	kill_count += 1

	# Announced while the node still exists, and the brain is told before anything
	# else: dropping a loot bag needs a position, and after `remove` there is none.
	if npc.brain != null:
		(npc.brain as GSNpcBrain).died(by)

	died.emit(npc, by)

	return remove(instance_id, REASON_KILLED)


## Heals an NPC, never above its definition's maximum.
func heal(instance_id: int, amount: float) -> float:
	var npc := get_npc(instance_id)

	if npc == null or not npc.is_alive() or amount <= 0.0:
		return 0.0

	var before := npc.health
	npc.health = minf(npc.health + amount, npc.def.max_health)

	return npc.health - before


func remove(instance_id: int, reason: StringName = REASON_ADMIN) -> bool:
	if not authoritative:
		return false

	var found: Variant = _npcs.get(instance_id)

	if not (found is GSNpcInstance):
		return false

	var npc: GSNpcInstance = found

	_npcs.erase(instance_id)
	_pacing.removed(npc)

	if _by_kind.has(npc.def.id):
		var left := int(_by_kind[npc.def.id]) - 1

		if left <= 0:
			_by_kind.erase(npc.def.id)
		else:
			_by_kind[npc.def.id] = left

	if _by_owner.has(npc.owner_id):
		(_by_owner[npc.owner_id] as Array).erase(instance_id)

		# Announced BEFORE the node is freed, so a listener holding a reference (netcode, a wave counter)
		# lets go while it still exists.
	removed.emit(npc, reason)

		# Marked dead immediately, not at free: queue_free() is deferred, so `is_instance_valid` stays true
		# and a reclaimed NPC would keep counting against the budget for the rest of the frame.
	npc.alive = false
	_unbind(npc)

	if npc.node != null and is_instance_valid(npc.node):
		npc.node.queue_free()

	return true


## Breaks the NPC <-> brain cycle. See [method GSNpcBrain.unbind].
## Called from [method remove] and when this spawner is freed. Clearing only `npc.brain` is not the fix:
## the brain's own context points back at the brain.
func _unbind(npc: GSNpcInstance) -> void:
	if npc == null:
		return

	if npc.brain is GSNpcBrain:
		(npc.brain as GSNpcBrain).unbind()

	npc.brain = null


## Everything still bound when the spawner goes away.
## PREDELETE, not `_exit_tree`: a spawner reparented during a map change must keep its NPCs thinking.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return

	for id in _npcs:
		var npc: Variant = _npcs[id]

		if npc is GSNpcInstance:
			_unbind(npc)


## Removes everything one owner spawned. Returns how many went.
func clear_owner(owner_id: StringName, reason: StringName = REASON_CLEANUP) -> int:
	var found: Variant = _by_owner.get(owner_id)

	if not (found is Array):
		return 0

	# Copied before iterating: remove() mutates this array, and iterating a list while
	# removing from it skips every other entry.
	var ids: Array = (found as Array).duplicate()
	var count := 0

	for id in ids:
		if remove(int(id), reason):
			count += 1

	_by_owner.erase(owner_id)
	_last_spawn.erase(owner_id)

	return count


## Loads every catalogue kind's scene and brain script now, and holds them. Returns how many resources were loaded.
## A kind's first spawn compiles its brain (30 ms a kind in a measured game), a hitch a host avoids by calling
## this while a map loads. Held, because a resource nothing references is freed and recompiled on the next spawn.
func warm() -> int:
	var count := 0

	if catalogue == null:
		return count

	for def: GSNpcDef in catalogue.npcs:
		if def == null or not def.enabled:
			continue

		for path: String in [def.scene_path, def.brain_script_path]:
			if path != "" and not _held.has(path) and ResourceLoader.exists(path):
				if _resource(path) != null:
					count += 1

	return count


## [param path] loaded once and held. See [method warm].
func _resource(path: String) -> Resource:
	var found: Variant = _held.get(path)

	if found != null:
		return found

	var loaded := load(path)

	if loaded != null:
		_held[path] = loaded

	return loaded


func clear_all(reason: StringName = REASON_ADMIN) -> int:
	var ids: Array = _npcs.keys()
	var count := 0

	for id in ids:
		if remove(int(id), reason):
			count += 1

	return count


## Called by the host when a player disconnects.
func owner_left(owner_id: StringName) -> int:
	if limits != null and not limits.clean_up_on_leave:
		# Kept, but disowned: the NPCs stay and stop counting against a budget nobody
		# is using. A persistent world wants exactly this, and without the disown the
		# budget of a departed player is held for ever.
		_by_owner.erase(owner_id)
		_last_spawn.erase(owner_id)
		return 0

	return clear_owner(owner_id, REASON_LEFT)


func get_npc(instance_id: int) -> GSNpcInstance:
	var found: Variant = _npcs.get(instance_id)
	return found if found is GSNpcInstance else null


## The NPC a node belongs to, or null. For a shot that hit something.
func npc_for_node(node: Node) -> GSNpcInstance:
	if node == null:
		return null

	# Walks up, because a physics query hits a collider that may be a child of the
	# NPC's own root — which is what a body with several shapes looks like.
	var walk := node

	while walk != null:
		var found: Variant = _npcs.get(walk.get_instance_id())

		if found is GSNpcInstance:
			return found

		walk = walk.get_parent()

	return null


func world_count() -> int:
	return _npcs.size()


func world_cost() -> int:
	var total := 0

	for id in _npcs:
		total += (_npcs[id] as GSNpcInstance).def.cost

	return total


func count_of(npc_id: StringName) -> int:
	return int(_by_kind.get(npc_id, 0))


func count_in_faction(faction: StringName) -> int:
	var total := 0

	for id in _npcs:
		if (_npcs[id] as GSNpcInstance).def.faction == faction:
			total += 1

	return total


## Every live NPC. A copy, because callers walk it to decide what to remove.
func all_npcs() -> Array[GSNpcInstance]:
	var out: Array[GSNpcInstance] = []  # perf-lint: allow alloc a copy by contract: callers remove while walking it

	for id in _npcs:
		var npc: GSNpcInstance = _npcs[id]

		if npc.is_alive():
			out.append(npc)

	return out


func npcs_of(owner_id: StringName) -> Array[GSNpcInstance]:
	var out: Array[GSNpcInstance] = []  # perf-lint: allow alloc a copy by contract: callers remove while walking it
	var found: Variant = _by_owner.get(owner_id, _NO_IDS)

	if not (found is Array):
		return out

	for id in (found as Array):
		var npc: Variant = _npcs.get(int(id))

		if npc is GSNpcInstance:
			out.append(npc)

	return out


## Live NPCs within [param radius] of [param point]. For an explosion, or a director.
func npcs_near(point: Vector3, radius: float) -> Array[GSNpcInstance]:
	return _proximity.npcs_near(point, radius)


## How many live NPCs are within [param radius] of each of [param points], in order: npcs_near's size for each, to the
## bit, from one read of every position (native with gs-sim; [GSNpcProximity]). The array is reused by the next call.
func count_near_each(points: PackedVector3Array, radius: float) -> PackedInt32Array:
	return _proximity.count_near_each(points, radius)


## Simulated seconds this spawner has run for. What a director's pacing counts in.
func now() -> float:
	return _now


func _resolve_world() -> GSResult:
	if world_ref == null:
		return GSResult.success(self)

	if _world != null and is_instance_valid(_world):
		return GSResult.success(_world)

	var resolved := world_ref.resolve(self)

	if not resolved.ok:
		return resolved.wrap("Could not find where to put spawned NPCs.")

	_world = resolved.value

	return GSResult.success(_world)


func describe() -> Dictionary:
	return {
		"authoritative": authoritative,
		"npcs": _npcs.size(),
		"cost": world_cost(),
		"kinds": _by_kind.size(),
		"spawned": spawn_count,
		"killed": kill_count,
		"reclaimed": reclaim_count,
		"refused": refusal_count,
		"seed_base": seed_base,
		"seeded_by": "game" if seed_source.is_valid() else "spawn count",
		"nav": nav.describe() if has_nav() else "none",
		"path_workers": GSParallel.resolve_workers(path_workers),
		"deferred_paths": deferred_paths,
		"think_workers": GSParallel.resolve_workers(effective_think_workers()),
		"limits": limits.describe_summary() if limits != null else "none",
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()

	out.append("npcs         %d (%d cost)" % [_npcs.size(), world_cost()])
	out.append("limits       %s" % (limits.describe_summary() if limits != null else "none"))
	out.append("navigation   %s" % ("%d points" % nav.data.point_count() if has_nav() else "none"))
	out.append("spawned %d  killed %d  reclaimed %d  refused %d" % [
		spawn_count, kill_count, reclaim_count, refusal_count
	])

	for kind in _by_kind:
		out.append("  %-16s %d" % [String(kind), int(_by_kind[kind])])

	return out
