class_name GSNpcSteering
extends RefCounted
## A tick's [method GSNpcBrain.steer_toward] calls, moved together after every brain has thought, in one call to
## gs-sim's `GSSimNpcSteer`. Same bodies, same order. A brain with its own `face` or `_steer_body` moves itself.
## A host that is not a [GSNpcSpawner] exposes one as `steering` and calls [method begin] and [method flush] itself.

## Off, a brain moves its body the moment it steers, one native call each. On, brains that think later in the tick
## still see it where it was, and a brain that reads its own position right after steering does too.
var enabled: bool = true

## Steers moved by the batched call, and singly ahead of it because the brain steered again.
var native_steered: int = 0
var settled: int = 0

const NATIVE_CLASS := &"GSSimNpcSteer"
## gs-sim's `GSSimNpcSteer`, made once for every brain; null without the library.
static var native: Object = GSNativeHooks.make(NATIVE_CLASS, "no NPC moves")

var _open := false
var _brains: Array[GSNpcBrain] = []
var _nodes: Array = []  # perf-lint: allow untyped_array GSSimNpcSteer.steer_any takes a plain Array
var _targets := PackedVector3Array()
var _speeds := PackedFloat64Array()
var _deltas := PackedFloat64Array()


## Starts collecting this tick's steers, when [member enabled].
# native-twin: GSSimNpcSteer.open_queue
func begin() -> void:
	if native != null:
		native.open_queue(self)


## Moves every queued body, in the order the brains asked. An NPC that died since is left where it is.
# native-twin: GSSimNpcSteer.flush_queue
func flush() -> void:
	if native != null:
		native.flush_queue(self)


func describe() -> Dictionary:  # perf-lint: allow untyped_array describe() is a plain Dictionary in every class
	return {
		"enabled": enabled,
		"native": native != null,
		"native_steered": native_steered,
		"settled": settled,
	}
