class_name GSNpcSteering
extends RefCounted
## A tick's [method GSNpcBrain.steer_toward] calls, moved together after every brain has thought, in one call to
## gs-sim's `GSSimNpcSteer`. Same bodies, same order. A brain that overrides one of [constant HOOKS] moves itself.
## A host that is not a [GSNpcSpawner] exposes one as `steering` and calls [method begin] and [method flush] itself.

## Off, a brain moves its body the moment it steers, one native call each. On, brains that think later in the tick
## still see it where it was, and a brain that reads its own position right after steering does too.
var enabled: bool = true

## Steers moved by the batched call, and singly ahead of it by [method settle].
var native_steered: int = 0
var settled: int = 0

const NATIVE_CLASS := &"GSSimNpcSteer"
## What the native call stands in for on a brain; a game's own version of one keeps that brain in script.
const HOOKS: PackedStringArray = ["face", "_steer_body"]

static var _native: Object = null
static var _missing := false

var _open := false
var _brains: Array[GSNpcBrain] = []
var _nodes: Array = []  # perf-lint: allow untyped_array GSSimNpcSteer.steer_any takes a plain Array
var _targets := PackedVector3Array()
var _speeds := PackedFloat64Array()
var _deltas := PackedFloat64Array()
## Brain script -> whether it overrides one of [constant HOOKS].
var _scripted: Dictionary[Script, bool] = {}


## Starts collecting this tick's steers, when [member enabled].
func begin() -> void:
	_open = enabled


## Queues [param brain]'s step; false when the brain must move its body itself, now.
func add(brain: GSNpcBrain, to: Vector3, speed: float, delta: float) -> bool:
	if not _open or _in_script(brain):
		return false

	if not (brain.npc.node is Node3D or brain.npc.node is Node2D):
		return false

	brain._steer_slot = _brains.size()
	_brains.append(brain)
	_nodes.append(brain.npc.node)
	_targets.append(to)
	_speeds.append(speed)
	_deltas.append(delta)
	return true


## Moves [param brain]'s queued step now, for a brain that turns, halts or steers again in the same tick.
func settle(brain: GSNpcBrain) -> void:
	var slot := brain._steer_slot
	brain._steer_slot = -1

	if slot < 0 or slot >= _brains.size() or _brains[slot] != brain:
		return

	_brains[slot] = null
	_nodes[slot] = null
	settled += 1
	brain._steer_body(_targets[slot], _speeds[slot], _deltas[slot])


## Moves every queued body, in the order the brains asked. An NPC that died since is left where it is.
func flush() -> void:
	_open = false

	if _brains.is_empty():
		return

	for i in _brains.size():
		var brain := _brains[i]

		if brain != null and (brain._steer_slot != i or brain.npc == null or not brain.npc.is_alive()):
			_brains[i] = null
			_nodes[i] = null

	var nat := library()

	if nat != null:
		native_steered += nat.steer_any(_nodes, _targets, _speeds, _deltas)  # perf-lint: allow dynamic_call one call for the tick's bodies

	for brain in _brains:
		if brain != null:
			brain._steer_slot = -1

	_brains.clear()
	_nodes.clear()
	_targets.clear()
	_speeds.clear()
	_deltas.clear()


func describe() -> Dictionary:  # perf-lint: allow untyped_array describe() is a plain Dictionary in every class
	return {
		"enabled": enabled,
		"native": library() != null,
		"native_steered": native_steered,
		"settled": settled,
	}


## gs-sim's `GSSimNpcSteer`, made once for every brain; null, said once, when the library is missing or too old.
static func library() -> Object:
	if _native == null and not _missing:
		if ClassDB.class_has_method(NATIVE_CLASS, &"steer_body"):
			_native = ClassDB.instantiate(NATIVE_CLASS)
		else:
			_missing = true
			push_error("gs-npc: gs-sim has no GSSimNpcSteer.steer_body, so no NPC moves")

	return _native


func _in_script(brain: GSNpcBrain) -> bool:
	var script: Script = brain.get_script()

	if not _scripted.has(script):
		_scripted[script] = GSNativeHooks.overridden(brain, GSNpcBrain, HOOKS, "npc steering")

	return _scripted[script]
