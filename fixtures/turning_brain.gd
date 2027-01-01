extends "res://fixtures/walker_brain.gd"

## A walker with its own [method face], for the self-test: the native steer must leave such a brain to its script.

var faces: int = 0


func face(direction: Vector3) -> void:  # hot-script: rules test fixture or QA tool, not shipped play. Per-tick work here: WRITE IT IN RUST.
	faces += 1
	super(direction)
