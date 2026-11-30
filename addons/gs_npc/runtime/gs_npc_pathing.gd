class_name GSNpcPathing
extends RefCounted
## The spawner's repath policy and the queue of repaths answered together on worker threads.

var _spawner: GSNpcSpawner
## def id -> GSNpcNavFilter, built on first use.
var _filters: Dictionary = {}
## The queued repaths, in the order asked: each one's path, query and goal at the same index.
var _paths: Array[GSNpcPath] = []
var _queries: Array[GSNpcNavGraph.PathQuery] = []
var _goals := PackedVector3Array()
var _pending: Dictionary = {}


func _init(spawner: GSNpcSpawner) -> void:
	_spawner = spawner


func reset() -> void:
	_clear_queue(_paths.size())
	_pending.clear()


func path_toward(npc: GSNpcInstance, path: GSNpcPath, goal: Vector3) -> Vector3:
	var s := _spawner

	if not s.has_nav() or npc == null or not npc.is_alive() or path == null:
		return goal

	var drift := s.repath_drift
	var interval := s.repath_interval

	if s.repath_drift_ratio > 0.0 or s.repath_interval_per_m > 0.0:
		var gap := npc.position().distance_to(goal)
		drift = maxf(drift, s.repath_drift_ratio * gap)
		interval = maxf(interval, s.repath_interval_per_m * gap)

	var now := s.now()
	var due := path.needs_repath(now, goal, interval, drift)

	if due and (s.deferred_paths or GSParallel.resolve_workers(s.path_workers) > 0):
		_enqueue(npc, path, goal)
	elif due:
		# The filter is set per search, not held on the graph: one graph serves every NPC and a
		# thing that cannot crouch asks a different question of the same points.
		s.nav.filter = filter_for(npc.def)

		var found := (
			s.nav.find_smooth_path(npc.position(), goal, s.limits.spawn_snap_radius,
				s.allow_partial_paths, s.smooth_horizon)
			if s.smooth_paths and not path.is_rough(now)
			else s.nav.find_path(npc.position(), goal, s.limits.spawn_snap_radius,
				s.allow_partial_paths)
		)

		path.set_points(found, now, goal)
		path.partial = s.nav.last_partial

	if path.is_empty():
		return goal

	return path.advance(npc.position(), goal)


func _enqueue(npc: GSNpcInstance, path: GSNpcPath, goal: Vector3) -> void:
	var key := path.get_instance_id()

	if _pending.has(key):
		return

	var s := _spawner
	_pending[key] = true
	var q := GSNpcNavGraph.PathQuery.new()
	q.from = npc.position()
	q.to = goal
	q.filter = filter_for(npc.def)
	q.snap_radius = s.limits.spawn_snap_radius
	q.allow_partial = s.allow_partial_paths
	q.smooth = s.smooth_paths and not path.is_rough(s.now())
	q.horizon = s.smooth_horizon
	_paths.append(path)
	_queries.append(q)
	_goals.append(goal)


func answer() -> void:
	var n := _paths.size()

	if n == 0:
		return

	_pending.clear()

	if not _spawner.has_nav():
		_clear_queue(n)
		return

	_spawner.nav.find_paths(_queries, _spawner.path_workers)

	for i in n:
		var q := _queries[i]
		_paths[i].set_points(q.points, _spawner.now(), _goals[i])
		_paths[i].partial = q.partial

	_clear_queue(n)


## Drops the first [param n] queued repaths: the answered ones. One queued while they were
## answered stays for the next tick, as it did when the queue was swapped out.
func _clear_queue(n: int) -> void:
	if n >= _paths.size():
		_paths.clear()
		_queries.clear()
		_goals.clear()
		return

	_paths = _paths.slice(n)
	_queries = _queries.slice(n)
	_goals = _goals.slice(n)


## Cached because it is otherwise rebuilt on every repath, for contents that never change after load.
func filter_for(def: GSNpcDef) -> GSNpcNavFilter:
	if def == null or def.nav_exclude_flags == 0:
		return null

	if _filters.has(def.id):
		return _filters[def.id]

	var filter := GSNpcNavFilter.new()
	filter.exclude_flags = def.nav_exclude_flags
	_filters[def.id] = filter

	return filter
