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


func _waived(native_class: StringName) -> bool:
	return not ClassDB.class_exists(native_class) and OS.has_environment("CI")


func _test_update_targets() -> void:
	_section("senses: update_targets")

	var def := GSNpcDef.make(&"seer", BODY)
	def.require_line_of_sight = true
	def.sight_range = 30.0
	var alone := GSNpcSenses.new()
	var script := GSNpcSenses.new()
	script.native_enabled = false
	var native := GSNpcSenses.new()
	native.native_verify = true
	var counting := CountingSenses.new()
	var all: Array[GSNpcSenses] = [alone, script, native, counting]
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
	var differ := PackedInt32Array([0, 0, 0])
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

		for g in range(1, 4):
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
