class_name GSNpcSteering
extends RefCounted
## A tick's [method GSNpcBrain.steer_toward] calls, moved together after every brain has thought: in one
## call to gs-sim's `GSSimNpcSteer` when it is loaded, else one after another in script. Same bodies, same order.
## A host that is not a [GSNpcSpawner] exposes one as `steering` and calls [method begin] and [method flush] itself.

## Off, a brain moves its body the moment it steers. On, brains that think later in the tick still see it where it was,
## and a brain that reads its own position right after steering does too; so the host opts in.
var enabled: bool = false

## Off, [method flush] moves the bodies in script.
var native_enabled: bool = true

## Steers moved by the native call, and by script from the queue ([method settle] included).
var native_steered: int = 0
var script_steered: int = 0

const NATIVE_CLASS := &"GSSimNpcSteer"
## What the native call stands in for on a brain; a game's own version of one keeps that brain in script.
const HOOKS: PackedStringArray = ["face", "_steer_body"]

var _native: Object = null
var _open := false
## Whether a 2D body is queued, and whether the library moves those (gs-sim before `steer_any` does not).
var _flat := false
var _flat_native := false
var _brains: Array[GSNpcBrain] = []
var _nodes: Array = []  # perf-lint: allow untyped_array GSSimNpcSteer.steer takes a plain Array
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

	var flat := brain.npc.node is Node2D

	if not flat and not (brain.npc.node is Node3D):
		return false

	_flat = _flat or flat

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
	_step(brain, slot)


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

	var nat := _library()

	if _flat and not _flat_native:
		nat = null

	if nat != null:
		native_steered += nat.steer_any(_nodes, _targets, _speeds, _deltas) if _flat \
				else nat.steer(_nodes, _targets, _speeds, _deltas)

	for i in _brains.size():
		var brain := _brains[i]

		if brain == null:
			continue

		if nat != null:
			brain._steer_slot = -1
		else:
			settle(brain)

	_flat = false
	_brains.clear()
	_nodes.clear()
	_targets.clear()
	_speeds.clear()
	_deltas.clear()


func describe() -> Dictionary:  # perf-lint: allow untyped_array describe() is a plain Dictionary in every class
	return {
		"enabled": enabled,
		"native": _library() != null,
		"native_steered": native_steered,
		"script_steered": script_steered,
	}


func _step(brain: GSNpcBrain, slot: int) -> void:
	script_steered += 1
	brain._steer_body(_targets[slot], _speeds[slot], _deltas[slot])


func _library() -> Object:
	if not native_enabled:
		return null

	if _native == null and ClassDB.class_exists(NATIVE_CLASS):
		_native = ClassDB.instantiate(NATIVE_CLASS)
		_flat_native = ClassDB.class_has_method(NATIVE_CLASS, &"steer_any")

	return _native


func _in_script(brain: GSNpcBrain) -> bool:
	var script: Script = brain.get_script()

	if not _scripted.has(script):
		_scripted[script] = GSNativeHooks.overridden(brain, GSNpcBrain, HOOKS, "npc steering")

	return _scripted[script]
