extends "res://examples/selftest/nav_tests.gd"
## Smoothing, filter, partial path, cover and path sections.


## A graph whose reach is one-way: only points west of x=0 are reachable from anywhere.
class OneWayGraph:
	extends GSNpcNavGraph

	func connected(a: int, b: int) -> bool:
		if a < 0 or b < 0 or a >= data.points.size() or b >= data.points.size():
			return false

		return data.points[b].x < 0.0


func _test_nav_one_way() -> void:
	_section("navigation one-way pieces")

	var builder := GSNpcNavBuilder.new()
	builder.spacing = 2.0
	builder.generate_cover = false
	builder.add_floor(AABB(Vector3(-14, 0, -6), Vector3(30, 0, 12)), 0.0)

	var graph := OneWayGraph.new(builder.build(&"oneway", "digest"))
	var start := graph.data.nearest_point(Vector3(-12, 0, 0), 3.0)
	var partial := graph.find_path(Vector3(-12, 0, 0), Vector3(12, 0, 0), 3.0, true)

	_check(not partial.is_empty(), "a goal the override calls unreachable still gets a partial path")

	var end := graph.data.points[graph._nearest_in_component(start, Vector3(12, 0, 0))]
	_check(end.x < 0.0 and end.x > -2.5, "the nearest point is one connected() allows, closest to the goal", "x=%.1f" % end.x)
	_done()
	_test_nav_nearest_parity()


func _test_nav_partial() -> void:
	_section("navigation partial paths")

	# Two rooms with nothing joining them.
	var builder := GSNpcNavBuilder.new()
	builder.spacing = 2.0
	builder.generate_cover = false
	builder.add_floor(AABB(Vector3(-14, 0, -6), Vector3(10, 0, 12)), 0.0)
	builder.add_floor(AABB(Vector3(6, 0, -6), Vector3(10, 0, 12)), 0.0)

	var graph := GSNpcNavGraph.new(builder.build(&"split", "digest"))
	var from := Vector3(-12, 0, 0)
	var to := Vector3(12, 0, 0)

	_check(graph.find_path(from, to, 3.0).is_empty(), "an unreachable goal gives no path")
	_check(not graph.last_partial, "and does not claim to be partial")

	var partial := graph.find_path(from, to, 3.0, true)
	_check(not partial.is_empty(), "unless a partial path was asked for")
	_check(graph.last_partial, "which says so")

	var end := partial[partial.size() - 1]
	_check(
		end.distance_to(to) > 1.0,
		"a partial path stops short of the goal",
		"%.1f m short" % end.distance_to(to)
	)
	_check(
		end.distance_to(to) < from.distance_to(to),
		"but closer to it than where the NPC started"
	)
	_check(
		end.x < 6.0,
		"and it does not step across the gap it could not path over",
		"ended at x=%.1f" % end.x
	)

	var reachable := graph.find_path(from, Vector3(-8, 0, 4), 3.0, true)
	_check(not reachable.is_empty(), "a reachable goal is unaffected")
	_check(not graph.last_partial, "and is not reported as partial")

	# The shortcut for a goal in another piece of the graph must end where a full search does.
	# The script search has no shortcut, filtered or not, so it is the full search.
	graph.filter = GSNpcNavFilter.neutral()
	graph.use_native_search = false
	var searched := graph.find_path(from, to, 3.0, true)
	graph.use_native_search = true
	_check(not searched.is_empty() and searched[searched.size() - 1].distance_to(end) < 0.01,
		"the shortcut ends where a full search does",
		"%s against %s" % [str(end), str(searched[searched.size() - 1]) if not searched.is_empty() else "nothing"])

	# With a filter the native search's own pieces stand in for connected(), and end in the same place.
	var searches := graph.searches
	var filtered := graph.find_path(from, to, 3.0, true)
	_check(not filtered.is_empty() and graph.last_partial and filtered[filtered.size() - 1].distance_to(end) < 0.01,
		"a filtered search to another piece ends there too",
		str(filtered[filtered.size() - 1]) if not filtered.is_empty() else "nothing")
	_check(graph.searches - searches == 2, "with the one search to that point (and the goal's, short-cut)", "%d" % (graph.searches - searches))
	_check(graph.find_path(from, to, 3.0).is_empty(), "and none when no partial path is asked for")
	graph.filter = null

	# Walked to the end of a partial path, a follower waits for the interval before searching
	# again; forty zombies at a shut gate searching every tick was most of a server's second.
	var follower := GSNpcPath.new()
	follower.set_points(partial, 10.0, to)
	follower.partial = true
	follower.index = partial.size()
	_check(not follower.needs_repath(10.5, to, 1.5, 2.5),
		"a partial path walked out does not search again at once")
	_check(follower.needs_repath(11.6, to, 1.5, 2.5),
		"but does once the interval is up")
	_done()


func _test_nav_cover() -> void:
	_section("navigation cover")

	var wall := AABB(Vector3(-1, 0, -10), Vector3(2, 3, 20))
	var builder := GSNpcNavBuilder.new()
	builder.spacing = 2.0
	builder.add_floor(AABB(Vector3(-12, 0, -12), Vector3(24, 0, 24)), 0.0)
	builder.add_obstacle(wall)

	var nav := builder.build(&"cover", "digest")

	_check(nav.cover_count() > 0, "the generator records cover beside a wall",
		"%d spots" % nav.cover_count())

	var all_beside := true
	for i in nav.cover_count():
		if absf(nav.cover_positions[i].x) > 4.0:
			all_beside = false
	_check(all_beside, "and only beside it, not in the middle of the room")

	var all_horizontal := true
	for n in nav.cover_normals:
		if absf(n.y) > 0.001:
			all_horizontal = false
	_check(
		all_horizontal,
		"a cover normal is horizontal: the floor is an obstacle directly below and "
		+ "hiding behind the ground is not a thing"
	)

	# A threat to the west. The spot to take is east of the wall, with its normal
	# pointing back at the wall — which is the direction of the threat.
	var index := nav.best_cover(Vector3(6, 0, 0), Vector3(-9, 0, 0), 20.0)
	_check(index >= 0, "cover is found from a threat")
	_check(
		nav.cover_positions[index].x > 0.0,
		"on the far side of the wall from the threat",
		"x = %.1f" % nav.cover_positions[index].x
	)

	var west := nav.best_cover(Vector3(-6, 0, 0), Vector3(9, 0, 0), 20.0)
	_check(
		west >= 0 and nav.cover_positions[west].x < 0.0,
		"and the other way round when the threat moves"
	)

	var far := nav.best_cover(Vector3(6, 0, 0), Vector3(-9, 0, 0), 1.0)
	_check(far < 0, "nothing within reach means no cover, not the best of a bad lot")

	var open := GSNpcNavBuilder.new()
	open.spacing = 2.0
	open.add_floor(AABB(Vector3(-12, 0, -12), Vector3(24, 0, 24)), 0.0)
	_check(
		open.build(&"open", "digest").cover_count() == 0,
		"a room with nothing in it has nowhere to hide"
	)

	var no_hide := GSNpcNavBuilder.new()
	no_hide.spacing = 2.0
	no_hide.add_floor(
		AABB(Vector3(-12, 0, -12), Vector3(24, 0, 24)), 0.0,
		GSNpcNavData.AREA_GROUND, GSNpcNavData.Flag.NO_HIDE
	)
	no_hide.add_obstacle(wall)
	_check(
		no_hide.build(&"nohide", "digest").cover_count() == 0,
		"and a floor marked NO_HIDE generates none"
	)

	_check(
		nav.cover_position_from(Vector3(6, 0, 0), Vector3(-9, 0, 0)).x > 0.0,
		"the position helper answers the same question"
	)
	_done()


func _test_path() -> void:
	_section("path following")

	var path := GSNpcPath.new()
	var points := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(4, 0, 0), Vector3(8, 0, 0)
	])
	path.set_points(points, 0.0, Vector3(8, 0, 0))

	_check(path.current() == Vector3(4, 0, 0), "it starts at the second point")
	_check(
		path.advance(Vector3(3.5, 0, 0)) == Vector3(8, 0, 0),
		"and advances once the NPC is close enough"
	)

	var on_a_slope := GSNpcPath.new()
	on_a_slope.set_points(points, 0.0, Vector3(8, 0, 0))
	_check(
		on_a_slope.advance(Vector3(4.0, 3.0, 0.0)) == Vector3(8, 0, 0),
		"and arriving is judged horizontally",
		"a waypoint under an NPC's feet is never reached by a 3D distance test"
	)

	_check(
		not path.needs_repath(0.5, Vector3(8, 0, 0), 1.5, 2.5),
		"a path to a goal that has not moved is kept"
	)
	_check(
		path.needs_repath(0.5, Vector3(20, 0, 0), 1.5, 2.5),
		"a goal that ran forces a repath"
	)
	_check(
		path.needs_repath(9.0, Vector3(8, 0, 0), 1.5, 2.5),
		"and so does the interval, for a world that changed around a still goal"
	)
	_done()


## The same graph with connected() overridden by itself: the partial end falls back to asking it point by point (the
## rings as they were), which the pieces read must match.
class PointwiseGraph:
	extends GSNpcNavGraph

	func connected(a: int, b: int) -> bool:
		return super.connected(a, b)


func _test_nav_nearest_parity() -> void:
	_section("navigation partial end parity")

	# Seeded floors of every size scattered far apart: big rooms, and islands of a point or two far from everything.
	var rng := RandomNumberGenerator.new()
	rng.seed = 14806
	var builder := GSNpcNavBuilder.new()
	builder.spacing = 2.0
	builder.generate_cover = false

	for i in 9:
		var size := Vector3(rng.randf_range(1.0, 24.0), 0, rng.randf_range(1.0, 24.0))
		var at := Vector3(rng.randf_range(-300.0, 300.0), 0, rng.randf_range(-300.0, 300.0))
		builder.add_floor(AABB(at, size), 0.0)

	var nav := builder.build(&"parity", "digest")
	var graph := GSNpcNavGraph.new(nav)
	var pointwise := PointwiseGraph.new(nav)
	var groups := GSNpcNavPieces.grouped(graph._component)
	var count := nav.points.size()
	var same := 0
	var grouped_same := 0
	var trials := 200

	for t in trials:
		var start := rng.randi_range(0, count - 1)
		var to := Vector3(rng.randf_range(-700.0, 700.0), 0, rng.randf_range(-700.0, 700.0))
		var want := pointwise._nearest_in_component(start, to)
		same += 1 if graph._nearest_in_component(start, to) == want else 0
		grouped_same += 1 if graph._nearest_in_component(start, to, groups) == want else 0

	_check(count > 20 and groups.size_of(graph._component[0]) > 0, "the seeded floors make a graph", "%d points" % count)
	_check(same == trials, "the partial end read from pieces is the one the rings found", "%d of %d" % [same, trials])
	_check(grouped_same == trials, "and from a search's own pieces too", "%d of %d" % [grouped_same, trials])

	var froms := PackedInt32Array()
	var tos := PackedInt32Array()

	for i in 300:
		froms.append(rng.randi_range(-1, count - 1))

	for i in 3:
		tos.append(rng.randi_range(0, count - 1))

	var reaches := graph.reaching(froms, tos)
	var pointwise_reaches := pointwise.reaching(froms, tos)
	var agree := 0

	for i in froms.size():
		var want := 0

		for b in tos:
			if graph.connected(froms[i], b):
				want = 1
				break

		agree += 1 if reaches[i] == want and pointwise_reaches[i] == want else 0

	_check(agree == froms.size(), "reaching() answers per piece what connected() answers per pair", "%d of %d" % [agree, froms.size()])
	_done()
