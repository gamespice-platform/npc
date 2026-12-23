extends "res://fixtures/walker_brain.gd"

## A walker with its own [method face], for the self-test: the native steer must leave such a brain to its script.

var faces: int = 0


func face(direction: Vector3) -> void:
	faces += 1
	super(direction)
