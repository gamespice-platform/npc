class_name GSNpcSpawning
extends RefCounted
## The spawner's spawn path: refusal checks, placement, instantiation, seeding and the brain.

const CHANNEL := "npc"
var s: GSNpcSpawner
## Spawns adopted so far, the fallback subject of [method seed_for]. Never reset, so a
## second round on the same spawner does not replay the first round's choices.
var _spawn_serial: int = 0


func _init(spawner: GSNpcSpawner) -> void:
	s = spawner


## Spawns one NPC. Null on refusal, with [signal refused] emitted.
# hot-script: rules runs when an NPC spawns or a game asks for the list. Per-tick work here: WRITE IT IN RUST.
func spawn(
	npc_id: StringName,
	at: Vector3,
	owner_id: StringName = &"",
	orientation: Basis = Basis.IDENTITY
) -> GSNpcInstance:
	return GSSimNpcSpawnerTick.spawn(self, npc_id, at, owner_id, orientation)


## The same spawn, into a 2D world.
## The plane is XZ: `at` is `(x, y)` and becomes `(x, 0, y)` inside this addon. A 2D definition should
## set `line_of_sight` false: there is no 3D physics world to cast through.
# hot-script: rules runs when an NPC spawns or a game asks for the list. Per-tick work here: WRITE IT IN RUST.
func spawn_2d(
	npc_id: StringName,
	at: Vector2,
	owner_id: StringName = &"",
	rotation: float = 0.0
) -> GSNpcInstance:
	return GSSimNpcSpawnerTick.spawn_2d(self, npc_id, at, owner_id, rotation)


## The seed an NPC gets for [param subject], a stable per-spawn number. Above 1, always.
## Two stream names, so the game's number 5 and this spawner's fifth spawn are different seeds
## when seed_source answers for some NPCs and not others.
func seed_for(subject: int, from_game: bool = false) -> int:
	return GSSimNpcSpawnerTick.seed_for(self, subject, from_game)


## Spawns up to [param count] of one kind around [param at]. Returns what was made.
## Capped by [member GSNpcLimits.burst_cap] (0 = unlimited): a director asking for a wave versus a bug asking for ten thousand.
# hot-script: rules runs when an NPC spawns or a game asks for the list. Per-tick work here: WRITE IT IN RUST.
func spawn_group(
	npc_id: StringName,
	at: Vector3,
	count: int,
	spread: float = 3.0,
	owner_id: StringName = &""
) -> Array[GSNpcInstance]:
	var out: Array[GSNpcInstance] = []
	var wanted := count if s.limits == null or s.limits.burst_cap <= 0 else mini(count, s.limits.burst_cap)

	for i in wanted:
				# A deterministic ring, not random jitter: two servers replaying the same decisions place a
				# wave identically, which makes a horde reproducible in a suite.
		var angle := TAU * float(i) / float(maxi(wanted, 1))
		var offset := Vector3(cos(angle), 0.0, sin(angle)) * spread
		var made := spawn_2d(npc_id, GSNpcInstance.from_plane(at + offset), owner_id) \
			if s.two_dimensional else spawn(npc_id, at + offset, owner_id)

		if made != null:
			out.append(made)

	return out


## Whether one more of [param def] may exist right now.
func may_spawn(def: GSNpcDef, owner_id: StringName = &"") -> GSResult:
	if s.limits == null:
		return GSResult.success(null)

	if s.limits.spawn_interval > 0.0 and s._last_spawn.has(owner_id):
		var elapsed := s._now - float(s._last_spawn[owner_id])

		if elapsed < s.limits.spawn_interval:
			return GSResult.fail(
				GSError.CODE_RATE_LIMITED,
				"Spawning too fast.",
				"%.2f s of %.2f s" % [elapsed, s.limits.spawn_interval]  # perf-lint: allow string_build only when a spawn is refused
			)

	if s.limits.world_budget > 0 and s.world_cost() + def.cost > s.limits.world_budget:
		return GSResult.fail(
			GSError.CODE_QUOTA,
			"The world is at its NPC budget.",
			"%d of %d" % [s.world_cost(), s.limits.world_budget]  # perf-lint: allow string_build only when a spawn is refused
		)

	if s.limits.per_kind_cap > 0 and s.count_of(def.id) >= s.limits.per_kind_cap:
		return GSResult.fail(
			GSError.CODE_QUOTA,
			"There are already as many of those as this server allows.",
			"%d of %d" % [s.count_of(def.id), s.limits.per_kind_cap]  # perf-lint: allow string_build only when a spawn is refused
		)

	return GSResult.success(null)


## Where an NPC asked for at [param at] would actually stand.
## Separate from [method spawn] so a director can ask first: a wave with three legal positions of eight
## should spawn three, not eight in a wall.
func place(at: Vector3) -> GSResult:
	if s.limits == null or not s.limits.require_navigable_spawn:
		return GSResult.success(at)

	if not s.has_nav():
				# No navigation is not "off the navigation": a game that paths its own way has no GSNpcNavData and
				# every spawn point is legal. Refusing would make `require_navigable_spawn` mean "refuse every
				# spawn on a map with no nav data".
		return GSResult.success(at)

		# Asked for the INDEX, not the snapped position: `snap()` returns its input when nothing is within
		# the radius, and the distance from a point to itself is zero, so a spawn two hundred metres off
		# the graph measured as perfect.
	var index := s.nav.data.nearest_point(at, s.limits.spawn_snap_radius)

	if index < 0:
		return GSResult.fail(
			GSError.CODE_INVALID,
			"There is nowhere to stand there.",
			"nothing navigable within %.1f m" % s.limits.spawn_snap_radius  # perf-lint: allow string_build only when a spawn is refused
		)

	return GSResult.success(s.nav.data.points[index])


## Builds and attaches the brain named by the definition.
## Loaded by path, as in [GSNpcBrain]: a class_name cannot be resolved inside a mounted pack.
# hot-script: rules runs on an event: once per spawn. Per-tick work here: WRITE IT IN RUST.
func attach_brain(npc: GSNpcInstance) -> GSResult:
	if npc == null or npc.def == null:
		return GSResult.fail(GSError.CODE_INVALID, "No NPC to give a brain to.")

	if npc.def.brain_script_path == "":
		return GSResult.success(null)

	if not s._held.has(npc.def.brain_script_path) and not ResourceLoader.exists(npc.def.brain_script_path):
		return GSResult.fail(
			GSError.CODE_IO, "That brain script is not here.",
			npc.def.brain_script_path
		)

	var script: Resource = s._resource(npc.def.brain_script_path)

	if not (script is GDScript):
		return GSResult.fail(
			GSError.CODE_INVALID, "That brain is not a GDScript.",
			npc.def.brain_script_path
		)

	var made: Variant = (script as GDScript).new()

	if not (made is GSNpcBrain):
		return GSResult.fail(
			GSError.CODE_INVALID,
			"A brain must extend gs_npc_brain.gd.",
			npc.def.brain_script_path
		)

	npc.brain = made
	(made as GSNpcBrain).bind(npc, s)
	s._pacing.changed(npc, true)

	return GSResult.success(made)