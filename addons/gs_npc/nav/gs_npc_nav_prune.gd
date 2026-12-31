class_name GSNpcNavPrune
extends RefCounted

## [method GSNpcNavData.prune] with the slack a physics test needs to keep a map joined: a blocked point slides
## clear, a level change may fall straight down a column beside its line, and a looser body test may join
## pieces the strict test split. Assign the Callables, then [method apply]. Main thread when they query physics.

## `func(p: Vector3) -> bool`: true where a body cannot stand.
var point_blocked: Callable
## `func(a: Vector3, b: Vector3) -> bool`: true where a body cannot walk from a to b.
var edge_blocked: Callable
## The same two tests for the body without its safety margin. Unset, nothing is kept loosely.
## What only these pass is kept only where it joins two pieces the strict tests left apart.
var loose_point_blocked: Callable
var loose_edge_blocked: Callable
## Metres a blocked point may slide to a spot the strict test passes; 0 drops it where it stands.
var nudge := 0.0
## An edge rising or falling more than this may also be crossed by walking to a column, dropping or
## climbing it and walking on: a straight line from a ledge to the floor below cuts through the ledge.
var climb := INF
## How far from either end that column may be.
var column_reach := 1.0

## Spots that must stay joined to the rest of the graph (spawns, posts). Where the strict and loose tests leave a piece
## holding one apart from another such piece the raw graph joined it to, the shortest cut edge that rejoins them is kept as a
## bridge: a link through a floor is better than a post no body ever reaches. Empty: nothing is bridged.
var required := PackedVector3Array()
## How far a required spot may stand from the graph point that stands for it.
var required_reach := 2.5

## What the last [method apply] did beyond dropping: points slid, and points and edges kept loosely.
var nudged := 0
var joined_points := 0
var joined_edges := 0
var bridged_edges := 0


## Prunes [param nav] in place and compacts it. Returns (points dropped, edges dropped), as
## [method GSNpcNavData.prune] does.
func apply(nav: GSNpcNavData) -> Vector2i:
	return GSSimNpcPrune.apply(self, nav)


## True when a body cannot go from [param a] to [param b] by the straight line, nor, for a rise or fall over
## [param climb], by a walk to a column within [param reach] of either end, up or down it, and a walk on.
static func level_change_blocked(edge: Callable, point: Callable, a: Vector3, b: Vector3, climb: float, reach: float = 1.0) -> bool:
	return GSSimNpcPrune.level_change_blocked(edge, point, a, b, climb, reach)
