extends "res://examples/selftest/path_worker_tests.gd"

## The batched native passes against the script they stand in for: [method GSNpcSenses.update_targets] and
## [GSNpcSteering]. Only CI, which has no gs-sim, may waive the native half.

const TURNING_BRAIN := "res://fixtures/turning_brain.gd"


## A subclass, whose [method update_target] the batch must still ask.
class CountingSenses extends GSNpcSenses:
	var asked := 0

	func update_target(npc: GSNpcInstance, candidates: Array, now_arg: float, cap: int = 32) -> StringName:
		asked += 1
		return super(npc, candidates, now_arg, cap)


func _test_native_passes() -> void:
	_test_senses_native()
	_test_update_targets()
	_test_steering()
	_test_steering_flat()
	_test_turns()
	_test_prey()
	_test_reclaim_native()


func _waived(native_class: StringName) -> bool:
	return not ClassDB.class_exists(native_class) and OS.has_environment("CI")


func _test_update_targets() -> void:
	_section("senses: update_targets")

	var def := GSNpcDef.make(&"seer", BODY)
	def.require_line_of_sight = true
	def.sight_range = 30.0
	var alone := GSNpcSenses.new()
	alone.native_enabled = false
	var single := GSNpcSenses.new()
	var script := GSNpcSenses.new()
	script.native_enabled = false
	var native := GSNpcSenses.new()
	native.native_verify = true
	var counting := CountingSenses.new()
	var all: Array[GSNpcSenses] = [alone, script, native, counting, single]
	var groups: Array = []

	for senses in all:
		senses.commitment_grace = 0.05
		senses.add_sight_blocker(Vector3(6.0, 1.0, 3.0), 2.0)
		var group: Array[GSNpcInstance] = []

		for i in 30:
			group.append(_loose_npc(def, Vector3(float(i % 6) * 3.0, 0, floorf(i / 6.0) * 3.0)))

		groups.append(group)

	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var differ := PackedInt32Array([0, 0, 0, 0])
	var committed := 0

	for t in 30:
		var list: Array = []

		for i in 20:
			list.append(_candidate(StringName("c%d" % i),
				Vector3(rng.randf_range(-30.0, 50.0), 0, rng.randf_range(-30.0, 40.0))))

		var now := t / 60.0

		for npc: GSNpcInstance in groups[0]:
			alone.update_target(npc, list, now, 4)
			committed += 1 if npc.has_target() else 0

		for npc: GSNpcInstance in groups[4]:
			single.update_target(npc, list, now, 4)

		for g in range(1, 5):
			if g < 4:
				all[g].update_targets(groups[g], list, now, 4)

			for i in 30:
				var want: GSNpcInstance = groups[0][i]
				var got: GSNpcInstance = groups[g][i]

				if got.target_id != want.target_id or got.target_seen_at != want.target_seen_at \
						or got.target_since != want.target_since:
					differ[g - 1] += 1

	print("  native senses: %d decided, %d mismatched" % [native.native_decided, native.native_mismatches])
	_check(committed > 100, "one update_target per NPC finds targets (%d commitments)" % committed)
	_check(differ[0] == 0, "update_targets in script answers the same", "%d differ" % differ[0])
	_check(differ[1] == 0, "and with the library", "%d differ" % differ[1])
	_check(_waived(GSNpcSenses.NATIVE_CLASS) or (native.native_decided == 900 and native.native_mismatches == 0),
		"every NPC went through the native pass and matched the script beside it",
		"%d decided, %d mismatched" % [native.native_decided, native.native_mismatches])
	_check(differ[3] == 0, "and so does one update_target per NPC with the library", "%d differ" % differ[3])
	_check(_waived(GSNpcSenses.NATIVE_CLASS) or single.native_decided == 900, "which decided each of them",
		"%d decided" % single.native_decided)
	_check(counting.asked == 900 and differ[2] == 0, "a subclass is asked once per NPC, as its override expects",
		"%d asked, %d differ" % [counting.asked, differ[2]])

	for group: Array in groups:
		for npc: GSNpcInstance in group:
			npc.node.free()

	_done()


func _test_steering() -> void:
	_section("steering: moved together")

	# One frame for all three, so move_and_slide steps by the same delta in each.
	var inline := _steer_run(false, false)
	var queued := _steer_run(true, false)
	var native := _steer_run(true, true)
	print("  native steering: %d steered, %d differ from script" % [native[1], _steer_differ(inline[0], native[0])])
	_check(inline[1] == 0 and inline[2] == 0, "off, no steer is queued")
	_check(queued[2] == 600, "on, every steer waits for the flush", "%d steered" % queued[2])
	_check(_steer_differ(inline[0], queued[0]) == 0, "and the script flush leaves every body where an inline steer does")
	_check(_waived(GSNpcSteering.NATIVE_CLASS) or native[1] == 600, "gs-sim moves every queued body",
		"%d native, %d script" % [native[1], native[2]])
	_check(_steer_differ(inline[0], native[0]) == 0, "to the same place, velocity and facing as the script",
		"%d differ" % _steer_differ(inline[0], native[0]))
	_check(native[3] > 1.0, "and they did move", "%.3f m" % native[3])
	_check_steer_order()
	_done()


## Twenty walkers over 30 ticks: [states, native steers, script steers, metres moved by velocity].
func _steer_run(enabled: bool, native: bool) -> Array:
	var spawner := _spawner()
	spawner.steering.enabled = enabled
	spawner.steering.native_enabled = native
	var npcs: Array[GSNpcInstance] = []

	for i in 20:
		npcs.append(spawner.spawn(&"walker", Vector3(i * 10.0, 50.0, 0)))
		npcs[i].target_id = &"runner"

	var speed := 0.0

	for t in 30:
		spawner.set_candidates([_candidate(&"runner", Vector3(100.0 + t, 50.0, 12.0 - t))])

		for npc in npcs:
			npc.target_id = &"runner"

		spawner.tick(1.0 / 60.0)

	var states: Array = []

	for npc in npcs:
		var body := npc.node as CharacterBody3D
		states.append([body.global_transform, body.velocity])
		speed += Vector2(body.velocity.x, body.velocity.z).length()

	var out := [states, spawner.steering.native_steered, spawner.steering.script_steered, speed]
	spawner.free()
	return out


func _steer_differ(a: Array, b: Array) -> int:
	var differ := 0

	for i in a.size():
		var same: bool = (a[i][0] as Transform3D).is_equal_approx(b[i][0]) and \
			(a[i][1] as Vector3).is_equal_approx(b[i][1])
		differ += 0 if same else 1

	return differ


## What a brain does after steering in the same tick finds the body moved, and an overridden face stays in script.
func _check_steer_order() -> void:
	var spawner := _spawner()
	spawner.steering.enabled = true
	var def := GSNpcDef.make(&"seer", BODY)
	var brain: GSNpcBrain = load(BRAIN).new()
	var npc := _loose_npc(def)
	brain.bind(npc, spawner)
	spawner.steering.begin()
	brain.steer_toward(Vector3(10, 0, 0), 4.0, 0.5)
	_check(npc.position() == Vector3.ZERO, "a queued steer has not moved the body yet")
	brain.face(Vector3.BACK)
	spawner.steering.flush()
	_check(npc.position().is_equal_approx(Vector3(2, 0, 0)) and npc.facing().is_equal_approx(Vector3.BACK),
		"turning after it moves the body first and keeps the turn", "%s %s" % [npc.position(), npc.facing()])

	var turning: GSNpcBrain = load(TURNING_BRAIN).new()
	var other := _loose_npc(def)
	turning.bind(other, spawner)
	spawner.steering.begin()
	turning.steer_toward(Vector3(10, 0, 0), 4.0, 0.5)
	_check(turning.get(&"faces") == 1 and other.position().is_equal_approx(Vector3(2, 0, 0)),
		"a brain with its own face moves at once, through it", "%s faces" % turning.get(&"faces"))
	spawner.steering.flush()
	brain.unbind()
	turning.unbind()
	npc.node.free()
	other.node.free()
	spawner.free()


## The same for 2D bodies: the script flush, then the library when it has `steer_any`.
func _test_steering_flat() -> void:
	_section("steering: 2D bodies moved together")
	var inline := _flat_run(false, false)
	var queued := _flat_run(true, false)
	var native := _flat_run(true, true)
	_check(queued[2] == 200 and queued[0] == inline[0], "queued in script, every 2D body ends where an inline steer puts it",
		"%d steered" % queued[2])
	_check(native[0] == inline[0], "and with the library")
	_check(_waived(GSNpcSteering.NATIVE_CLASS) or not ClassDB.class_has_method(GSNpcSteering.NATIVE_CLASS, &"steer_any")
		or native[1] == 200, "which moved each of them", "%d native, %d script" % [native[1], native[2]])
	_check((inline[0][0] as Transform2D).origin != Vector2.ZERO, "and they did move")
	_done()


## Ten 2D bodies of two kinds over 20 ticks: [transforms, native steers, script steers].
func _flat_run(enabled: bool, native: bool) -> Array:
	var spawner := _spawner()
	spawner.steering.enabled = enabled
	spawner.steering.native_enabled = native
	var def := GSNpcDef.make(&"seer", BODY)
	var brains: Array[GSNpcBrain] = []
	var states: Array = []

	for i in 10:
		var body: Node2D = CharacterBody2D.new() if i % 2 == 0 else Node2D.new()
		_world.add_child(body)
		body.global_position = Vector2(0.0, i * 500.0)
		var npc := GSNpcInstance.new()
		npc.def = def
		npc.node = body
		npc.health = def.max_health
		var brain: GSNpcBrain = load(BRAIN).new()
		brain.bind(npc, spawner)
		brains.append(brain)

	for t in 20:
		if enabled:
			spawner.steering.begin()

		for i in 10:
			brains[i].steer_toward(Vector3(300.0 - t * 20.0, 0.0, i * 500.0 + 90.0), 60.0, 1.0 / 60.0)

		spawner.steering.flush()

	for brain in brains:
		var body := brain.npc.node as Node2D
		states.append(body.global_transform)
		brain.unbind()
		body.free()

	var out := [states, spawner.steering.native_steered, spawner.steering.script_steered]
	spawner.free()
	return out


## Who looks each tick, from the library and from the script's loop: the living, one tick in the period, the quiet less.
func _test_turns() -> void:
	_section("perception: whose turn it is")
	var spawner := _spawner()
	spawner.limits.sense_period_ticks = 3
	spawner.limits.sense_quiet_mult = 2
	var perception := GSNpcPerception.new(spawner)
	var native: Object = perception._turns
	var looks := 0
	var differ := 0

	for i in 12:
		var npc := spawner.spawn(&"walker", Vector3(i * 10.0, 50.0, 0))
		npc.sense_quiet = i % 3 != 0
		npc.target_id = &"runner" if i % 4 == 0 else &""
		npc.alive = i != 5

	for t in 12 if native != null else 0:
		var want: Array = []
		var slot := 0

		for npc: GSNpcInstance in spawner._npcs.values():
			if npc.is_alive():
				slot += 1
				if (slot + t) % (6 if npc.sense_quiet and not npc.has_target() else 3) == 0:
					want.append(npc)

		looks += want.size()
		differ += 0 if native.due(spawner._npcs, t, 3, 6) == want else 1

	_check(_waived(GSNpcPerception.TURNS_CLASS) or (looks > 0 and differ == 0), "the library names the same NPCs",
		"%d looks, %d ticks differ" % [looks, differ])
	spawner.free()
	_done()


func _test_prey() -> void:
	_section("prey: rows and groups as candidates")
	var rows: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 5

	for i in 40:
		var at := Vector3(rng.randf_range(-12.0, 12.0), rng.randf_range(-5.0, 5.0), rng.randf_range(-12.0, 12.0))
		rows.append({"id": "p%d" % i, "position": at})

		if i % 3 == 0:
			rows[i]["loudness"] = i

	var bodies: Array[Node3D] = []

	for i in 5:
		var body := Node3D.new()
		body.name = "Prey%d" % i
		_world.add_child(body)
		body.global_position = Vector3(i * 2.0, 0.0, 1.0)
		body.add_to_group(&"gs_npc_test_prey")
		bodies.append(body)

	var script := _prey_run(rows, false)
	var native := _prey_run(rows, true)
	_check((script[0] as Array).size() == 40 and (script[1] as Array).size() == 5, "every row and every body is a candidate")
	_check((script[2] as Array).size() > 2 and (script[3] as Array).size() < (script[2] as Array).size(),
		"an attack reaches some of them, a cone fewer", "%d, %d" % [script[2].size(), script[3].size()])
	_check(script[4] == PackedInt32Array([0, 2, 1]), "one gathering each, and objects only for rows of two factions", str(script[4]))
	_check(script[5], "the names stay one Array while who is there stays the same")
	_check(native.slice(0, 4) == script.slice(0, 4) and native[5], "the library gathers and reaches the same")
	_check(_waived(GSNpcPrey.NATIVE_CLASS) or native[4] == PackedInt32Array([2, 0, 1]), "and it was the library", str(native[4]))

	for body in bodies:
		body.free()

	_done()


## [rows fed, group fed, targets around, targets ahead, [native, script, object] gatherings, names kept].
func _prey_run(rows: Array, native: bool) -> Array:
	GSNpcPrey.native = native
	var spawner := _spawner()
	var perception: GSNpcPerception = spawner._perception
	var prey: GSNpcPrey = perception.prey
	var packed := perception.packed
	var out: Array = []
	prey.feed(rows)
	out.append(_listed(spawner))
	var around := prey.targets_within(Vector3.ZERO, Vector3.FORWARD, 8.0, 3.5, -2.0)
	var ahead := prey.targets_within(Vector3.ZERO, Vector3.FORWARD, 8.0, 3.5, 0.5)
	var names: Array = packed.names
	prey.feed_group(get_tree(), &"gs_npc_test_prey")
	out.append(_listed(spawner))
	out.append_array([around, ahead])
	var counts := PackedInt32Array([prey.native_fed, prey.script_fed])
	prey.feed([rows[0], {"id": &"other", "position": Vector3.ONE, "faction": &"wolves"}])
	counts.append(prey.object_fed)
	out.append(counts)
	prey.feed(rows)
	names = packed.names
	prey.feed(rows)
	out.append(is_same(names, packed.names))
	spawner.free()
	GSNpcPrey.native = true
	return out


func _listed(spawner: GSNpcSpawner) -> Array:
	var out: Array = []

	for cand: GSNpcSenses.Candidate in spawner._perception.candidates():
		out.append([cand.id, cand.position, cand.faction, cand.loudness])

	return out


## Who is left after the sweep, with a listener that takes one more away while it runs.
func _test_reclaim_native() -> void:
	_section("reclaim: the native sweep")
	var script := _reclaim_run(false)
	var native := _reclaim_run(true)
	_check(script.size() > 5 and script.size() < 30, "the sweep takes some", "%d left" % script.size())
	_check(native == script, "and the library leaves the same ones", "%d and %d left" % [native.size(), script.size()])
	_done()


func _reclaim_run(native: bool) -> Array:
	GSNpcPrey.native = native
	var limits := _limits()
	limits.reclaim_distance = 40.0
	limits.reclaim_grace = 0.0
	limits.per_kind_cap = 0
	var spawner := _spawner(limits)
	var npcs: Array[GSNpcInstance] = []

	for i in 30:
		npcs.append(spawner.spawn(&"walker", Vector3(i * 3.0, 0.0, 300.0 if i % 4 == 0 else 0.0)))

	spawner.removed.connect(func(_npc: Variant, _reason: Variant = null) -> void:
		if npcs[3].is_alive():
			spawner.remove(npcs[3].instance_id))
	spawner.set_candidates([_candidate(&"p", Vector3.ZERO)])
	spawner._now = 100.0
	spawner._perception.reclaim()
	var left: Array = []

	for i in npcs.size():
		if npcs[i].is_alive():
			left.append(i)

	spawner.free()
	GSNpcPrey.native = true
	return left
