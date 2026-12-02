extends "res://examples/selftest/definition_tests.gd"
## Nav data, builder, scale and graph sections.

func _test_nav_data() -> void:
	_section("navigation data")

	var nav := GSNpcNavData.new()
	_check(not nav.validate().ok, "empty nav data is refused")

	nav.map_id = &"test"
	nav.add_point(Vector3.ZERO)
	nav.add_point(Vector3(2, 0, 0))
	nav.connect_points(0, 1)
	_check(
		not nav.validate().ok,
		"and so is nav data with no digest",
		"nothing could then tell whether it was stale"
	)

	nav.source_digest = GSNpcNavData.digest_of([1.0, 2.0])
	_check(nav.validate().ok, "with a digest it validates")
	_check(nav.matches(GSNpcNavData.digest_of([1.0, 2.0])), "and matches its source")
	_check(
		not nav.matches(GSNpcNavData.digest_of([1.0, 2.01])),
		"and stops matching when a constant moves by a centimetre",
		"var_to_str rather than str, or the float would round to the same string"
	)

	var cache := nav.to_cache_bytes()
	_check(GSNpcNavData.from_cache_bytes(cache) != null, "a current-version cache loads")
	var old := bytes_to_var(cache.slice(4).decompress(cache.decode_u32(0), FileAccess.COMPRESSION_GZIP)) as Dictionary
	old["format"] = GSNpcNavData.FORMAT_VERSION - 1
	var raw := var_to_bytes(old)
	var old_bytes := PackedByteArray([0, 0, 0, 0]) + raw.compress(FileAccess.COMPRESSION_GZIP)
	old_bytes.encode_u32(0, raw.size())
	_check(GSNpcNavData.from_cache_bytes(old_bytes) == null, "a cache from an older version is rejected, so it is rebuilt")

	_check(not nav.connect_points(0, 9).ok, "an edge off the end is refused")

	var round_tripped := GSNpcNavData.from_dictionary(nav.to_dictionary())
	_check(
		round_tripped.point_count() == 2 and round_tripped.edge_count() == 1,
		"and nav data survives a round trip"
	)

	# Two equal ways round a block; a place marked bad is gone round by everyone until it expires.
	var diamond := GSNpcNavData.new()
	diamond.map_id = &"diamond"
	diamond.source_digest = "d"
	for p: Vector3 in [Vector3(0, 0, 0), Vector3(4, 0, 3), Vector3(4, 0, -3), Vector3(8, 0, 0)]:
		var _i := diamond.add_point(p)
	var _e := [diamond.connect_points(0, 1), diamond.connect_points(1, 3), diamond.connect_points(0, 2), diamond.connect_points(2, 3)]
	var dg := GSNpcNavGraph.new(diamond)
	var _warm := dg.find_path(Vector3.ZERO, Vector3(8, 0, 0), 1.0)
	var bad_at := dg.mark_bad(Vector3(4, 0, 3), 10.0, 6.0, 0.5)
	var around := dg.find_path(Vector3.ZERO, Vector3(8, 0, 0), 1.0)
	_check(bad_at == 1 and dg.bad_count() == 1 and around.has(Vector3(4, 0, -3)) and not around.has(Vector3(4, 0, 3)), "a point marked bad is gone round")
	dg.expire_bad(11.0)
	_check(dg.bad_count() == 0, "and forgiven when its time is up")

	# Pruning: a point a callback calls blocked goes with its edges, an edge it calls blocked goes alone.
	var dropped := diamond.prune(func(p: Vector3) -> bool: return p == Vector3(4, 0, 3), func(a: Vector3, b: Vector3) -> bool: return a == Vector3(0, 0, 0) and b == Vector3(4, 0, -3))
	_check(dropped == Vector2i(1, 3) and diamond.point_count() == 3 and diamond.edge_count() == 1, "pruning drops a blocked point, its edges and a blocked edge")
	_check(diamond.nearest_point(Vector3(8, 0, 0), 0.5) == 2 and GSNpcNavGraph.new(diamond).find_path(Vector3(4, 0, -3), Vector3(8, 0, 0), 1.0).size() >= 2, "and the rest is indexed and walkable")
	var cut_graph := GSNpcNavGraph.new(diamond)
	_check(diamond.cut_edges().size() == 6, "pruning remembers the three edges it cut", "%d" % diamond.cut_edges().size())
	_check(cut_graph._crosses_cut(Vector3(0, 0, -3), Vector3(4, 0, 0)) and not cut_graph._crosses_cut(Vector3(5, 0, -3), Vector3(8, 0, -1)), "and a leg across one is refused while a leg elsewhere is not")
	_nav_prune_slack()
	_done()


func _nav_prune_slack() -> void:
	# A point on a post slides off it instead of splitting the line.
	var line := _line_nav([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(2, 0, 0)], [0, 1, 1, 2])
	var post := GSNpcNavPrune.new()
	post.point_blocked = func(p: Vector3) -> bool: return p.distance_to(Vector3(1, 0, 0)) < 0.08
	post.nudge = 0.2
	_check(post.apply(line) == Vector2i.ZERO and post.nudged == 1 and line.edge_count() == 2, "a blocked point slides clear and keeps its edges", "%d moved" % post.nudged)
	_check(line.points[1].distance_to(Vector3(1, 0, 0)) >= 0.08 and line.points[1].distance_to(Vector3(1, 0, 0)) <= 0.2, "no further than the nudge")

	# A ledge at y 3 whose slab ends at z 0.2; the floor below runs under it. The straight line cuts the slab.
	var slab := func(a: Vector3, b: Vector3) -> bool:
		for i in 21:
			var p := a.lerp(b, i / 20.0)
			if p.y > 2.5 and p.y < 2.95 and p.z > 0.2:
				return true
		return false
	var ledge := _line_nav([Vector3(0, 3, 0), Vector3(0, 0, 2)], [0, 1])
	var straight := GSNpcNavPrune.new()
	straight.edge_blocked = slab
	_check(straight.apply(ledge) == Vector2i(0, 1), "a drop whose straight line cuts its ledge is cut without a climb rule")
	ledge = _line_nav([Vector3(0, 3, 0), Vector3(0, 0, 2)], [0, 1])
	var falls := GSNpcNavPrune.new()
	falls.edge_blocked = slab
	falls.climb = 1.0
	_check(falls.apply(ledge) == Vector2i.ZERO and ledge.edge_count() == 1, "and kept when the body can step off and fall beside it")
	_check(GSNpcNavPrune.level_change_blocked(func(_a: Vector3, _b: Vector3) -> bool: return true, Callable(), Vector3(0, 3, 0), Vector3(0, 0, 0.5), 1.0), "a drop with no clear column stays cut")

	# Two pieces joined only through a gap the strict body does not fit; a loose dead end off one piece is not kept.
	var gap := _line_nav([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(2, 0, 0), Vector3(3, 0, 0), Vector3(4, 0, 0), Vector3(0, 0, 1)], [0, 1, 1, 2, 2, 3, 3, 4, 0, 5])
	var squeeze := GSNpcNavPrune.new()
	squeeze.point_blocked = func(p: Vector3) -> bool: return p.x == 2.0 or p.z == 1.0
	squeeze.loose_point_blocked = func(_p: Vector3) -> bool: return false
	var squeezed := squeeze.apply(gap)
	_check(squeezed == Vector2i(1, 1) and squeeze.joined_points == 1 and squeeze.joined_edges == 2, "a loose gap is kept where it joins two pieces, a loose dead end is not", "%s, %d points" % [squeezed, squeeze.joined_points])
	_check(GSNpcNavGraph.new(gap).find_path(Vector3(0, 0, 0), Vector3(4, 0, 0), 0.5).size() >= 2, "and the line walks through")
	_check(gap.cut_edges().size() == 2, "the dead end's edge is remembered as cut", "%d" % gap.cut_edges().size())


	# Two pieces each holding a required spot, joined only by an edge the test blocks: the edge stays as a bridge. A piece with none is not rejoined.
	var wall := _line_nav([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(2, 0, 0), Vector3(3, 0, 0), Vector3(0, 0, 5), Vector3(1, 0, 5)], [0, 1, 1, 2, 2, 3, 0, 4, 4, 5])
	var bridge := GSNpcNavPrune.new()
	bridge.edge_blocked = func(a: Vector3, b: Vector3) -> bool: return (a.x == 1.0 and b.x == 2.0) or (a.z == 5.0 and b.z == 0.0) or (a.z == 0.0 and b.z == 5.0)
	bridge.required = PackedVector3Array([Vector3(0, 0, 0), Vector3(3, 0, 0)])
	bridge.apply(wall)
	_check(bridge.bridged_edges == 1 and wall.point_count() == 6 and wall.edge_count() == 4, "a required piece apart is bridged by the shortest cut edge, a piece with no required spot stays cut", "%d bridged, %d edges" % [bridge.bridged_edges, wall.edge_count()])

func _line_nav(points: Array, edges: Array) -> GSNpcNavData:
	var nav := GSNpcNavData.new()
	nav.map_id = &"prune"
	nav.source_digest = "p"
	for p: Vector3 in points:
		nav.add_point(p)
	for k in range(0, edges.size(), 2):
		nav.connect_points(edges[k], edges[k + 1])
	return nav


func _test_nav_builder() -> void:
	_section("navigation builder")

	var builder := GSNpcNavBuilder.new()
	builder.spacing = 2.0
	builder.add_floor(AABB(Vector3(-10, 0, -10), Vector3(20, 0, 20)), 0.0)
	builder.add_obstacle(AABB(Vector3(-1, 0, -10), Vector3(2, 3, 14)))

	var nav := builder.build(&"test_map", "digest")

	_check(nav.point_count() > 0, "a floor becomes points", "%d" % nav.point_count())
	_check(nav.edge_count() > 0, "and neighbours become edges", "%d" % nav.edge_count())
	_check(
		not nav.is_navigable(Vector3(0, 0, 0), 0.5),
		"and no point sits inside a wall"
	)

	# A cancelled build has no result, and the same builder then builds again from scratch.
	var cancelled := GSNpcNavBuilder.new()
	cancelled.spacing = 2.0
	cancelled.generate_cover = true
	cancelled.add_floor(AABB(Vector3(-10, 0, -10), Vector3(20, 0, 20)), 0.0)
	cancelled.add_obstacle(AABB(Vector3(-1, 0, -10), Vector3(2, 3, 14)))
	cancelled.begin(&"cancel_map", "digest")
	cancelled.step(0.0001)
	cancelled.cancel()
	_check(not cancelled.step(0.0) and not cancelled.is_done() and cancelled.result() == null, "a cancelled build is not done and has no result")
	_check(cancelled.is_cancelled(), "and reports cancelled")
	cancelled.clearance = 1.5
	cancelled.cover_range = 3.0
	var rebuilt := cancelled.build(&"cancel_map", "digest")
	_check(rebuilt != null and rebuilt.point_count() > 0 and not cancelled.is_cancelled(), "begin resets the cancel and the same builder builds again")
	var fresh := GSNpcNavBuilder.new()
	fresh.spacing = 2.0
	fresh.generate_cover = true
	fresh.clearance = 1.5
	fresh.cover_range = 3.0
	fresh.add_floor(AABB(Vector3(-10, 0, -10), Vector3(20, 0, 20)), 0.0)
	fresh.add_obstacle(AABB(Vector3(-1, 0, -10), Vector3(2, 3, 14)))
	_check(
		fresh.build(&"cancel_map", "digest").point_count() == rebuilt.point_count(),
		"and honours a changed clearance (obstacle cells are rebuilt)"
	)

	var two_storey := GSNpcNavBuilder.new()
	two_storey.spacing = 2.0
	two_storey.add_floor(AABB(Vector3(-4, 0, -4), Vector3(8, 0, 8)), 0.0)
	two_storey.add_floor(AABB(Vector3(-4, 0, -4), Vector3(8, 0, 8)), 6.0)

	var stacked := two_storey.build(&"stacked", "digest")
	var graph := GSNpcNavGraph.new(stacked)

	_check(
		graph.find_path(Vector3(0, 0, 0), Vector3(0, 6, 0), 2.0).is_empty(),
		"a walkway over a floor is not joined to it",
		"the single commonest thing wrong with a generated graph"
	)

	two_storey.add_link(Vector3(3, 0, 3), Vector3(3, 6, 3))
	var linked := GSNpcNavGraph.new(two_storey.build(&"stacked", "digest"))

	_check(
		not linked.find_path(Vector3(0, 0, 0), Vector3(0, 6, 0), 2.0).is_empty(),
		"and a declared link is what joins two storeys"
	)
	_nav_builder_links()
	_nav_builder_slopes()
	_done()


## Links, ladders, floors laid from different corners and edge sampling.
func _nav_builder_links() -> void:
	# A ladder stands in a wall, away from the grid: a wide reach finds the floor either side, and only at its own height.
	var shaft := GSNpcNavBuilder.new()
	shaft.spacing = 2.0
	shaft.add_floor(AABB(Vector3(-4, 0, -4), Vector3(8, 0, 8)), 0.0)
	shaft.add_floor(AABB(Vector3(-4, 0, -4), Vector3(8, 0, 8)), 6.0)
	shaft.add_link(Vector3(9, 0.1, 0), Vector3(9, 6, 0))
	var near_only := GSNpcNavGraph.new(shaft.build(&"shaft", "digest"))
	_check(near_only.find_path(Vector3(0, 0, 0), Vector3(0, 6, 0), 2.0).is_empty(), "a link end beyond twice the spacing finds no point")
	var reach := GSNpcNavBuilder.new()
	reach.spacing = 2.0
	reach.add_floor(AABB(Vector3(-4, 0, -4), Vector3(8, 0, 8)), 0.0)
	reach.add_floor(AABB(Vector3(-4, 0, -4), Vector3(8, 0, 8)), 6.0)
	reach.add_link(Vector3(7, 3, 0), Vector3(7, 6, 0), 0, 6.0, 1.0)
	_check(GSNpcNavGraph.new(reach.build(&"reach", "digest")).find_path(Vector3(0, 0, 0), Vector3(0, 6, 0), 2.0).is_empty(),
		"a link given a reach still takes only points near the height of its end (no floor within 1 m of y 3)")
	var tall := GSNpcNavBuilder.new()
	tall.spacing = 2.0
	tall.add_floor(AABB(Vector3(-4, 0, -4), Vector3(8, 0, 8)), 0.0)
	tall.add_floor(AABB(Vector3(-4, 0, -4), Vector3(8, 0, 8)), 6.0)
	tall.add_link(Vector3(7, 0.1, 0), Vector3(7, 6, 0), 0, 6.0, 1.0)
	_check(not GSNpcNavGraph.new(tall.build(&"tall", "digest")).find_path(Vector3(0, 0, 0), Vector3(0, 6, 0), 2.0).is_empty(),
		"and a link given a reach joins the floors from outside the grid")

	# A room, a doorway and a street, each laid from its own corner so their grids are offset by a fraction of
	# a step. Rounding positions to the grid merged the room's last row with the street's first and split the door.
	var offset := GSNpcNavBuilder.new()
	offset.spacing = 1.0
	offset.clearance = 0.35
	offset.add_floor(AABB(Vector3(-4.9, 0, -13.9), Vector3(9.8, 0, 7.8)), 0.0)
	offset.add_floor(AABB(Vector3(-1.1, 0, -6.3), Vector3(2.2, 0, 0.8)), 0.0)
	offset.add_floor(AABB(Vector3(-8.9, 0, -6.0), Vector3(17.8, 0, 16.0)), 0.0)
	offset.add_obstacle(AABB(Vector3(-5.2, 0, -6.0), Vector3(4.0, 3, 0.2)))
	offset.add_obstacle(AABB(Vector3(1.2, 0, -6.0), Vector3(4.0, 3, 0.2)))
	var street := offset.build(&"offset", "digest")
	var joined := GSNpcNavGraph.new(street)
	_check(not joined.find_path(Vector3(0, 0, -10), Vector3(0, 0, 5), 1.5).is_empty(),
		"floors laid from different corners still join through a doorway")

	var crowded := 0
	for i in street.points.size():
		for j in range(i + 1, street.points.size()):
			if street.points[i].distance_to(street.points[j]) < 0.5:
				crowded += 1
	_check(crowded == 0, "and overlapping floors still do not put two points in one place", "%d pairs" % crowded)

	# Edge sampling: a short diagonal must be sampled, a ramp edge must not hit a lower box.
	var sampled := GSNpcNavBuilder.new()
	sampled.spacing = 1.0
	sampled.clearance = 0.35
	sampled.add_obstacle(AABB(Vector3(-58.18, 3.54, 58.48), Vector3(0.3, 0.46, 0.3)))
	sampled.add_obstacle(AABB(Vector3(-36.5, 0, -1), Vector3(1, 2.78, 2)))
	_check(sampled._crosses_obstacle(Vector3(-57.95, 3.58, 58.05), Vector3(-57.45, 3.58, 58.75)),
		"an edge shorter than one sample step is still tested (a diagonal clipping a prop's corner is dropped)")
	_check(not sampled._crosses_obstacle(Vector3(-34.75, 2.89, -0.45), Vector3(-35.95, 3.39, -0.45)),
		"a ramp edge climbing past a box just under its feet is kept")
	_check(not sampled._crosses_obstacle(Vector3(-34.75, 2.89, 3.0), Vector3(-35.95, 3.39, 3.0)),
		"and an edge clear of every box is kept")

	# links_check_obstacles drops a link through a wall, but keeps one that is the only join (a door the floor plan needs).
	var walled := _walled_link(false)
	_check(walled.link_report().get("links", 0) == 0, "a link through an obstacle is kept when nothing else joins its floors")
	var bypass := _walled_link(true)
	_check(bypass.link_report().get("links", 0) == 1, "and dropped when the floors already join round the wall")


## Slope points, floors a gap apart and narrow walkways.
func _nav_builder_slopes() -> void:
	# A 35 degree hillside beside a flat yard: slope points climb it, a floor's step would not.
	var hillside := PackedVector3Array()
	var cliff := PackedVector3Array()
	for x in range(0, 10):
		for z in range(0, 4):
			hillside.append(Vector3(x + 0.5, (x + 0.5) * 0.7, z + 0.5))
			cliff.append(Vector3(x + 0.5, (x + 0.5) * 2.0, z + 10.5))
	var hill := GSNpcNavBuilder.new()
	hill.spacing = 1.0
	hill.add_floor(AABB(Vector3(-4, 0, 0), Vector3(4, 0, 4)), 0.35)
	hill.add_points(hillside, 1.0)
	hill.add_points(cliff, 1.0)
	var hill_graph := GSNpcNavGraph.new(hill.build(&"hill", "digest"))
	_check(not hill_graph.find_path(Vector3(-3.5, 0.35, 2), Vector3(9.5, 6.65, 2), 1.0).is_empty(),
		"slope points climb a hillside and join the floor at its foot")
	_check(hill_graph.find_path(Vector3(0.5, 1.0, 10.5), Vector3(5.5, 11.0, 10.5), 1.0).is_empty(),
		"and a slope steeper than their limit stays apart")
	var flat := GSNpcNavBuilder.new()
	flat.spacing = 1.0
	for p in hillside:
		flat.add_floor(AABB(Vector3(p.x - 0.5, 0, p.z - 0.5), Vector3(1, 0, 1)), p.y)
	_check(GSNpcNavGraph.new(flat.build(&"steps", "digest")).find_path(Vector3(0.5, 0.35, 2), Vector3(9.5, 6.65, 2), 1.0).is_empty(),
		"while the same hill as floors is a step too far per point")

	# Two rooms whose floors stop 1.5 m apart: islands until bridge_gap joins them, and a wall between them still holds.
	var bridge_goal := Vector3(3.5, 0, 0.5)
	for case in [[0.0, false, false], [2.5, false, true], [2.5, true, false]]:
		var rooms := GSNpcNavBuilder.new()
		rooms.spacing = 1.0
		rooms.bridge_gap = case[0]
		rooms.add_floor(AABB(Vector3(-3, 0, 0), Vector3(3, 0, 3)), 0.0)
		rooms.add_floor(AABB(Vector3(1.5, 0, 0), Vector3(3, 0, 3)), 0.0)
		if case[1]:
			rooms.add_obstacle(AABB(Vector3(0.6, 0, -1), Vector3(0.2, 3, 6)))
		var rooms_graph := GSNpcNavGraph.new(rooms.build(&"rooms", "digest"))
		_check(rooms_graph.find_path(Vector3(-2.5, 0, 0.5), bridge_goal, 1.0).is_empty() != case[2],
			"bridge_gap %s%s: rooms 1.5 m apart are %s" % [case[0], " with a wall between" if case[1] else "", "joined" if case[2] else "separate"])

	# A walkway cut into 0.4 m strips holds no grid point unless centre_narrow_floors puts one in the middle of each.
	for centred in [false, true]:
		var strips := GSNpcNavBuilder.new()
		strips.spacing = 1.0
		strips.centre_narrow_floors = centred
		for k in 6:
			strips.add_floor(AABB(Vector3(0, 0, k * 0.4), Vector3(3, 0, 0.4)), 0.0)
		strips.add_floor(AABB(Vector3(0, 0, -3), Vector3(3, 0, 3)), 0.0)
		strips.add_floor(AABB(Vector3(0, 0, 2.4), Vector3(3, 0, 3)), 0.0)
		_check(GSNpcNavGraph.new(strips.build(&"strips", "digest")).find_path(Vector3(1.5, 0, -2.5), Vector3(1.5, 0, 4.9), 1.0).is_empty() != centred,
			"centre_narrow_floors %s: rooms joined by a walkway of 0.4 m strips are %s" % [centred, "joined" if centred else "separate"])


func _test_nav_graph() -> void:
	_section("navigation graph")

	# A corridor bent round a wall: the straight line is blocked and the path is not.
	var builder := GSNpcNavBuilder.new()
	builder.spacing = 2.0
	builder.add_floor(AABB(Vector3(-12, 0, -12), Vector3(24, 0, 24)), 0.0)
	builder.add_obstacle(AABB(Vector3(-2, 0, -12), Vector3(4, 4, 20)))

	var graph := GSNpcNavGraph.new(builder.build(&"bent", "digest"))
	var from := Vector3(-8, 0, 0)
	var to := Vector3(8, 0, 0)
	var path := graph.find_path(from, to, 3.0)

	_check(not path.is_empty(), "a path is found around a wall", "%d points" % path.size())
	_check(
		path[0] == from and path[path.size() - 1] == to,
		"and it begins and ends where the caller actually is",
		"or an NPC walks back to the nearest node before setting off"
	)

	var straight := from.distance_to(to)
	var walked := 0.0

	for i in range(path.size() - 1):
		walked += path[i].distance_to(path[i + 1])

	_check(
		walked > straight,
		"and it is longer than the straight line, because it goes round",
		"%.1f m against %.1f m" % [walked, straight]
	)

	var blocked := false

	for i in range(path.size() - 1):
		var steps := 8
		for s in steps:
			var p := path[i].lerp(path[i + 1], float(s) / float(steps))
			if AABB(Vector3(-2, 0, -12), Vector3(4, 4, 20)).has_point(p):
				blocked = true

	_check(not blocked, "and no leg of it passes through the wall")

	var nowhere := graph.find_path(from, Vector3(500, 0, 500), 3.0)
	_check(nowhere.is_empty(), "a goal off the graph gives no path at all")
	_nav_line_native(graph)
	_done()


# The straight-line walk: native (gs-sim GSSimNavLine) exactly when the library is loaded, and the same answer
# as the script walk either way, centre line and flanks, over seeded legs round the wall.
func _nav_line_native(graph: GSNpcNavGraph) -> void:
	graph._line.bind(graph, graph._native_for(graph.filter))
	_check(
		graph._line.is_native(graph) == GSNpcNavLine.native_available(),
		"the straight-line walk is native exactly when the library is loaded",
		"native %s" % graph._line.is_native(graph)
	)

	var rng := RandomNumberGenerator.new()
	rng.seed = 1302
	var legs := 1500
	var ends := PackedVector3Array()
	var corridors := PackedFloat64Array()

	for i in legs:
		ends.append(Vector3(rng.randf_range(-13.0, 13.0), 0.0, rng.randf_range(-13.0, 13.0)))
		ends.append(Vector3(rng.randf_range(-13.0, 13.0), 0.0, rng.randf_range(-13.0, 13.0)))
		corridors.append(-1.0 if i % 3 == 0 else rng.randf_range(0.2, 2.0))

	var walked := PackedByteArray()
	walked.resize(legs * 2)

	for i in legs:
		walked[i * 2] = 1 if graph.can_walk_straight(ends[i * 2], ends[i * 2 + 1], corridors[i]) else 0
		walked[i * 2 + 1] = 1 if graph.can_walk_flanked(ends[i * 2], ends[i * 2 + 1], corridors[i], 0.35, 0.5) else 0

	graph._unbind_line()
	_check(not graph._line.is_native(graph), "and unbinding puts the script back")
	var differ := 0
	var open := 0

	for i in legs:
		var straight := graph.can_walk_straight(ends[i * 2], ends[i * 2 + 1], corridors[i])
		var flanked := graph.can_walk_flanked(ends[i * 2], ends[i * 2 + 1], corridors[i], 0.35, 0.5)
		open += 1 if straight else 0
		differ += 1 if (walked[i * 2] == 1) != straight else 0
		differ += 1 if (walked[i * 2 + 1] == 1) != flanked else 0

	_check(
		differ == 0 and open > 0 and open < legs,
		"the walk gives the script's answer on every leg, straight and flanked",
		"%d of %d differ, %d open" % [differ, legs * 2, open]
	)


## Whether any leg of a path enters a box.
func _path_enters(path: PackedVector3Array, box: AABB, samples: int = 12) -> bool:
	for i in range(path.size() - 1):
		for s in samples + 1:
			if box.has_point(path[i].lerp(path[i + 1], float(s) / float(samples))):
				return true
	return false


## Whether any waypoint of a path is inside a box.
## Not [method _path_enters]: a diagonal grid routes round a box by clipping its corner between two
## waypoints, so asking about the waypoints is the question the pathfinder answered.
func _path_visits(path: PackedVector3Array, box: AABB) -> bool:
	for point in path:
		if box.has_point(point):
			return true
	return false


func _path_length(path: PackedVector3Array) -> float:
	var total := 0.0
	for i in range(path.size() - 1):
		total += path[i].distance_to(path[i + 1])
	return total


## Two floors split by a wall, joined by one link through it; [param round_about] lays a third floor that joins them anyway.
func _walled_link(round_about: bool) -> GSNpcNavBuilder:
	var b := GSNpcNavBuilder.new()
	b.spacing = 1.0
	b.links_check_obstacles = true
	b.add_floor(AABB(Vector3(-6, 0, -3), Vector3(5, 0, 7)), 0.0)
	b.add_floor(AABB(Vector3(1, 0, -3), Vector3(5, 0, 7)), 0.0)
	if round_about:
		b.add_floor(AABB(Vector3(-6, 0, 3), Vector3(12, 0, 5)), 0.0)
	b.add_obstacle(AABB(Vector3(-0.5, 0, -3), Vector3(1, 2, 6.5)))
	b.add_link(Vector3(-1.5, 0, 0), Vector3(1.5, 0, 0))
	b.build(&"walled", "digest")
	return b


## The same builds with the passes in GameSpice Sim and in script: every point, edge and cover spot identical.
## Skipped (one line) where the library is not installed.
func _test_nav_builder_native_parity() -> void:
	_section("navigation builder: native passes match the script")

	# 45 checks either way (CHECKS): with GameSpice Sim the native passes, without it the script fallback when native is asked for.
	var installed := ClassDB.class_exists(GSNpcNavNativePasses.CLASS)
	for spacing: float in [2.0, 1.37]:
		var script_nav := _parity_build(spacing, false, 1, 0.0)
		var native := _parity_builder(spacing, true, 1)
		var native_nav := native.build(&"parity", "digest")
		_check(native.is_native() == installed, "spacing %s: native when GameSpice Sim is installed, else the script" % spacing)
		_check(script_nav.point_count() > 200 and script_nav.cover_positions.size() > 20,
			"spacing %s: the parity map has points and cover" % spacing,
			"%d points, %d cover" % [script_nav.point_count(), script_nav.cover_positions.size()])
		_parity_compare(script_nav, native_nav, "spacing %s, one worker" % spacing)
		_parity_compare(script_nav, _parity_build(spacing, true, 4, 0.0), "spacing %s, four workers" % spacing)
		_parity_compare(script_nav, _parity_build(spacing, true, 1, 0.05), "spacing %s, time-sliced" % spacing)
		_parity_compare(script_nav, _parity_build(spacing, false, 4, 0.0), "spacing %s, script on four workers" % spacing)
	GSNpcNavBuilder.native_nav = false
	var held := _parity_builder(2.0, true, 1)
	var _held_nav := held.build(&"parity", "digest")
	GSNpcNavBuilder.native_nav = true
	_check(not held.is_native(), "native_nav off keeps every build on the script passes (cvar npc_native_nav)")
	_done()


## GSNpcNavData.nearest_point_where in gs-sim (GSSimNavPoints) against the script loops: the same index on seeded
## points with lattice ties and duplicates, every radius branch (bucket walk and full scan), with and without a
## predicate. 4 checks either way (CHECKS); without the library the script answers both sides.
func _test_nav_points_native_parity() -> void:
	_section("navigation data: native nearest point matches the script")

	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var data := GSNpcNavData.new()
	data.grid_spacing = 0.9
	var pts := PackedVector3Array()
	for k in 900:
		if k % 7 == 0:
			pts.append(Vector3(float(k % 5) * 0.9, 0.0, float(floori(k / 5.0) % 5) * 0.9))
		else:
			pts.append(Vector3(rng.randf_range(-21.3, 19.7), rng.randf_range(0.0, 3.1), rng.randf_range(-18.1, 22.9)))
	data.points = pts
	data.invalidate_index()

	var installed := ClassDB.class_exists(GSNpcNavData.NATIVE_POINTS)
	_check(data.is_native_index() == installed, "native nearest point exactly when GameSpice Sim is installed",
		"native %s" % data.is_native_index())

	var odd := func(i: int) -> bool: return i % 3 != 0
	var plain_off := 0
	var picky_off := 0
	var found := 0
	for q in 1500:
		var p := Vector3(rng.randf_range(-25.0, 25.0), rng.randf_range(-0.5, 3.5), rng.randf_range(-23.0, 27.0))
		var radius: float = [-1.0, 0.45, 1.3, 3.7, 400.0][q % 5]
		var native_plain := data.nearest_point(p, radius)
		var native_picky := data.nearest_point_where(p, radius, odd)
		GSNpcNavBuilder.native_nav = false
		var script_plain := data.nearest_point(p, radius)
		var script_picky := data.nearest_point_where(p, radius, odd)
		GSNpcNavBuilder.native_nav = true
		plain_off += int(native_plain != script_plain)
		picky_off += int(native_picky != script_picky)
		found += int(script_plain >= 0)
	_check(plain_off == 0 and found > 300 and found < 1500, "nearest_point: the same index on 1500 seeded queries",
		"%d differ, %d found" % [plain_off, found])
	_check(picky_off == 0, "nearest_point_where with a predicate: the same index", "%d differ" % picky_off)

	GSNpcNavBuilder.native_nav = false
	_check(not data.is_native_index(), "npc_native_nav off answers in script")
	GSNpcNavBuilder.native_nav = true
	_done()


func _parity_build(spacing: float, native: bool, workers: int, slice_ms: float) -> GSNpcNavData:
	var builder := _parity_builder(spacing, native, workers)

	if slice_ms <= 0.0:
		return builder.build(&"parity", "digest")

	builder.begin(&"parity", "digest")
	while not builder.step(slice_ms):
		pass
	return builder.result()


## Floors at two heights, narrow strips, loose sloped points, walls, an overhead desk, a box under the feet, links
## (one through a wall) and bridged rooms: every branch the passes take, on unround coordinates.
func _parity_builder(spacing: float, native: bool, workers: int) -> GSNpcNavBuilder:
	var b := GSNpcNavBuilder.new()
	b.native_enabled = native
	b.workers = workers
	b.log_summary = false
	b.spacing = spacing
	b.clearance = 0.55
	b.cover_range = 1.7
	b.neighbour_reach = 1.6
	b.centre_narrow_floors = true
	b.links_check_obstacles = true
	b.bridge_gap = 2.5
	b.obstacle_overhead = 1.8
	b.add_floor(AABB(Vector3(-20.3, 0, -18.7), Vector3(40.1, 0, 37.9)), 0.0)
	b.add_floor(AABB(Vector3(-6.1, 0, -4.2), Vector3(9.7, 0, 8.3)), 3.2, GSNpcNavData.AREA_GROUND, GSNpcNavData.Flag.NO_HIDE)
	for k in 5:
		b.add_floor(AABB(Vector3(22.0, 0, k * 0.35), Vector3(4.1, 0, 0.35)), 0.1)
	b.add_floor(AABB(Vector3(28.6, 0, -3.0), Vector3(6.0, 0, 6.0)), 0.0)

	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var hills := PackedVector3Array()
	for k in 600:
		var x := rng.randf_range(-30.0, -21.0)
		var z := rng.randf_range(-15.0, 15.0)
		hills.append(Vector3(x, 0.35 * sin(x * 0.7) + 0.2 * cos(z * 0.9), z))
	b.add_points(hills, 0.8)
	b.add_points(PackedVector3Array([Vector3(1.0, 0.0, 1.0), Vector3(1.1, 0.05, 1.2)]), 0.5)

	b.add_obstacle(AABB(Vector3(-1.2, 0, -12.5), Vector3(0.4, 3, 15.3)))
	b.add_obstacle(AABB(Vector3(4.7, 0, 3.3), Vector3(6.2, 2.5, 0.3)))
	b.add_obstacle(AABB(Vector3(-14.0, 0.9, 6.0), Vector3(2.0, 0.1, 1.2)))
	b.add_obstacle(AABB(Vector3(8.0, -1.0, -9.0), Vector3(3.0, 0.8, 3.0)))
	for k in 12:
		b.add_obstacle(AABB(Vector3(-17.0 + k * 2.9, 0, 11.0 + (k % 3) * 1.3), Vector3(0.9, 1.1, 0.9)))

	b.add_link(Vector3(-2.9, 0, 0.1), Vector3(0.9, 0, 0.1), 0)
	b.add_link(Vector3(-5.0, 0, 0.0), Vector3(-5.0, 3.2, 0.0), 4)
	b.add_link(Vector3(-25.0, 0, 0.0), Vector3(-19.0, 0, 0.0), 0, 3.0, 2.0)
	return b


func _parity_compare(want: GSNpcNavData, got: GSNpcNavData, label: String) -> void:
	_check(got != null, "%s: a result" % label)
	if got == null:
		return
	_check(got.points == want.points, "%s: the same points" % label, "%d vs %d" % [got.points.size(), want.points.size()])
	_check(got.areas == want.areas and got.flags == want.flags, "%s: the same areas and flags" % label)
	_check(got.edges == want.edges, "%s: the same edges in the same order" % label, "%d vs %d" % [got.edges.size(), want.edges.size()])
	_check(got.cover_positions == want.cover_positions and got.cover_normals == want.cover_normals and got.cover_flags == want.cover_flags,
		"%s: the same cover" % label, "%d vs %d" % [got.cover_positions.size(), want.cover_positions.size()])
