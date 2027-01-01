extends "res://addons/gs_npc/runtime/gs_npc_brain.gd"

## A brain for the self-test: walks at whatever it has committed to, and counts.
## Extends a path, not [code]GSNpcBrain[/code], and the suite asserts that this file loads: that is the shape a
## brain in a mounted pack must have, since a class_name in it resolves to nothing.

var thinks: int = 0
var deaths: int = 0
var damage_taken: float = 0.0


func _npc_think(delta: float) -> void:  # hot-script: rules test fixture or QA tool, not shipped play. Per-tick work here: WRITE IT IN RUST.
	thinks += 1

	if not npc.has_target():
		halt()
		return

	steer_along_path(target_position(), tune(&"speed", 4.0), delta)


func _npc_damaged(amount: float, _by: StringName) -> void:  # hot-script: rules test fixture or QA tool, not shipped play. Per-tick work here: WRITE IT IN RUST.
	damage_taken += amount


func _npc_died(_by: StringName) -> void:  # hot-script: rules test fixture or QA tool, not shipped play. Per-tick work here: WRITE IT IN RUST.
	deaths += 1
