class_name GSNpcNetSync
extends RefCounted

## What an NPC has to tell every client, and how to get it there.
## GameSpice Net is not imported (a script naming a missing class_name fails to parse): types are strings a bridge
## resolves with `GSNetVar.Type[spec.type]`. All interpolated, nothing predicted. Health is a percentage.

## gs-sim's `GSSimNpcSync`, which reads and writes the replicated fields; null without the library.
static var _native: Object = GSNativeHooks.make(&"GSSimNpcSync", "no NPC state is replicated")

## Health as 0-100. Seven bits, because a client only ever draws a bar with it.
const HEALTH_BITS := 7

## Yaw quantised over a full turn. Nine bits is 0.7 degrees, which is under the angle
## a player can tell apart on a body thirty metres away.
const YAW_BITS := 9

## The behaviour state a client needs in order to pick an animation.
const STATE_BITS := 4

## What a client does with an NPC. Deliberately small and deliberately about
## APPEARANCE rather than about decisions: a client picks an animation with this, and
## a client that knew an NPC was "flanking" would be a client that could be read.
enum State {
	IDLE,
	MOVING,
	ATTACKING,
	HURT,
	DEAD,
}


## One bit per limb ([constant GSNpcLimbs.MAX_LIMBS]): set when it has been severed.
const LIMB_BITS := 8


## The one extra field of an NPC with [GSNpcLimbs]: `net_limbs`, filled from `GSNpcLimbs.mask()` and applied
## with `apply_mask()`. Kept out of [method specs] so a game without limbs declares nothing new.
static func limb_specs() -> Array[Dictionary]:
	return [{"property": &"net_limbs", "type": "UINT", "bits": LIMB_BITS, "interpolated": false}]


static func specs() -> Array[Dictionary]:
	return [
				# Position as three floats, not a packed vector: GameSpice Net quantises per property and a game's
				# world extent is its own, so one packed type would force the larger bit count on both.
				# The bridge sets the range.
		{"property": &"net_x", "type": "FLOAT", "bits": 0, "interpolated": true},
		{"property": &"net_y", "type": "FLOAT", "bits": 0, "interpolated": true},
		{"property": &"net_z", "type": "FLOAT", "bits": 0, "interpolated": true},
		{"property": &"net_yaw", "type": "UINT", "bits": YAW_BITS, "interpolated": true},
		{
			"property": &"net_health",
			"type": "UINT",
			"bits": HEALTH_BITS,
			"interpolated": false,
		},
		{
			"property": &"net_state",
			"type": "UINT",
			"bits": STATE_BITS,
			"interpolated": false,
		},
	]


static func properties() -> Array[StringName]:
	var out: Array[StringName] = []

	for spec in specs():
		out.append(spec["property"])

	return out


## Copies an NPC's state onto a replicating object.
## [param state] is the game's: GameSpice NPC does not know whether an NPC is mid-swing.
# native-twin: GSSimNpcSync.pull
static func pull(npc: GSNpcInstance, into: Object, state: int = State.IDLE) -> void:
	if _native != null:
		_native.pull(npc, into, state)


## Writes replicated state onto a mirroring node. The client half of [method pull].
## Never call this on an NPC this peer is the authority for: writing a received position onto
## something simulated locally makes the measured correction the whole replay distance. Right on every client, wrong on the server.
# native-twin: GSSimNpcSync.apply
static func apply(node: Node3D, from: Object) -> void:
	if _native != null:
		_native.apply(node, from)


## The NPC's facing as a yaw in radians, 0 to TAU.
# native-twin: GSSimNpcSync.yaw_of
static func yaw_of(npc: GSNpcInstance) -> float:
	return _native.yaw_of(npc) if _native != null else 0.0


# native-twin: GSSimNpcSync.quantise_yaw
static func quantise_yaw(yaw: float) -> int:
	return _native.quantise_yaw(yaw) if _native != null else 0


# native-twin: GSSimNpcSync.dequantise_yaw
static func dequantise_yaw(value: int) -> float:
	return _native.dequantise_yaw(value) if _native != null else 0.0


## Health as 0-100, rounded up so a live NPC never reads as 0.
## Up, not to nearest: a client drawing "0" over something still swinging at a player lies to them.
# native-twin: GSSimNpcSync.quantise_health
static func quantise_health(npc: GSNpcInstance) -> int:
	return _native.quantise_health(npc) if _native != null else 0
