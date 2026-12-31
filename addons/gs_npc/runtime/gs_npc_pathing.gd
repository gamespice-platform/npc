class_name GSNpcPathing
extends RefCounted
## The queue of a spawner's repaths, filled by gs-sim's `GSSimNpcPaths` and answered together by `GSSimNpcSpawnerTick`.

## What gs-sim makes a query and a filter from.
var _query_class: GDScript = GSNpcNavGraph.PathQuery
var _filter_class: GDScript = GSNpcNavFilter
## def id -> GSNpcNavFilter, built on first use.
var _filters: Dictionary = {}
## The queued repaths, answered in gs-sim after the brains think, in the order asked: each one's path, query and goal at the same index.
var _paths: Array[GSNpcPath] = []
var _queries: Array[GSNpcNavGraph.PathQuery] = []
var _goals := PackedVector3Array()
var _pending: Dictionary = {}


func reset() -> void:
	_paths.clear()
	_queries.clear()
	_goals.clear()
	_pending.clear()
