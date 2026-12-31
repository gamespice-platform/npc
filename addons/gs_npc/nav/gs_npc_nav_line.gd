class_name GSNpcNavLine
extends RefCounted

## Straight-line walkability over a [GSNpcNavGraph]: the sampled corridor test, the prune's cut edges and the
## neighbour-sector check, all GameSpice Sim's ([code]GSSimNavLine[/code]). Holds only the bound walker; the graph passes
## itself in, so there is no reference cycle. [method GSNpcNavGraph.can_walk_straight] is the public door.
## A filter's walker is kept on that filter's [AStar3D] (meta [code]gs_line[/code]), so whatever rebuilds the native search
## (a new filter, flags, links) drops the walker with it, as it drops the leg memo.

## GameSpice Sim's walker for [member _native_filter] (an object with [code]walk[/code]), or null before [method bind].
var _native_line: Variant = null
var _native_filter: GSNpcNavFilter = null
## The process frame [member _native_line] was loaded on, for a graph with [member GSNpcNavGraph.memo_legs] off.
var _loaded_frame := -1


## Points the walk at the walker for the current filter ([param astar] is its search), loading its snapshot the first
## time (every time with [member GSNpcNavGraph.memo_legs] off). Main thread only, no path worker running.
func bind(g: GSNpcNavGraph, astar: AStar3D) -> void:
	GSSimNavSearch.bind_line(self, g, astar)


## Drops the bound walker until the next [method bind]. A graph that drops its native searches calls it.
func unbind() -> void:
	_native_line = null
	_native_filter = null


## Forgets what a rebuilt graph no longer matches.
func clear() -> void:
	unbind()
