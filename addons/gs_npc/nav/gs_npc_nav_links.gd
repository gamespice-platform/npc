class_name GSNpcNavLinks
extends RefCounted

## [GSNpcNavBuilder]'s links pass: the extra links a generator asked for (a ladder, a drop, a teleport) snapped
## to their nearest points, links through an obstacle kept only where the floor plan needs them, and the
## bridges across small gaps between pieces. Static; the builder owns the state.


## Places the links from the builder's cursor on; returns whether the pass finished (false when the time
## slice ended first).
static func step(b: GSNpcNavBuilder) -> bool:
	while b._cursor < b._links.size():
		var pair: Array = b._links[b._cursor]
		b._cursor += 1
		var from := _link_end(b, pair, 0)
		var to := _link_end(b, pair, 1)

		if from >= 0 and to >= 0 and from != to and b.links_check_obstacles and b._crosses_obstacle(b._nav.points[from], b._nav.points[to]):
			b._deferred_links.append([from, to, pair])
		elif from >= 0 and to >= 0 and from != to:
			_connect_link(b, from, to, pair)
		elif from >= 0 and from == to:
			pass	# both ends snap to one point: nothing to join, and not a miss
		else:
			b._unlinked += 1
			if b._unlinked_examples.size() < GSNpcNavBuilder.LINK_EXAMPLES:
				b._unlinked_examples.append("%s -> %s" % [pair[0], pair[1]])

		if (b._cursor & 63) == 0 and b._timed_out():
			return false

	_keep_needed_deferred_links(b)

	if b._unlinked > 0 and b.log_summary:
		GSLog.warn(GSNpcNavBuilder.CHANNEL, "navigation links found no point at one end", b.link_report())

	if b.bridge_gap > 0.0:
		_bridge_pieces(b)

	return true


static func _link_end(b: GSNpcNavBuilder, pair: Array, end: int) -> int:
	var reach: float = pair[3] if pair.size() > 3 else 0.0
	var nav := b._nav

	if reach <= 0.0:
		return nav.nearest_point(pair[end], b.spacing * 2.0)

	var at: Vector3 = pair[end]
	var tolerance: float = pair[4]
	return nav.nearest_point_where(at, reach, func(p: int) -> bool: return absf(nav.points[p].y - at.y) <= tolerance)


static func _connect_link(b: GSNpcNavBuilder, from: int, to: int, pair: Array) -> void:
	b._nav.connect_points(from, to)

	# Flags are per point and a link is an edge, so the flags land on both ends.
	var link_flags := int(pair[2]) if pair.size() > 2 else 0
	if link_flags != 0:
		b._nav.add_flags(from, link_flags)
		b._nav.add_flags(to, link_flags)


## A link through an obstacle stays only when it is the one thing joining its two ends: a shortcut through a wall is dropped, a door or lift link the floor plan needs is trusted.
static func _keep_needed_deferred_links(b: GSNpcNavBuilder) -> void:
	if b._deferred_links.is_empty():
		return

	var parent := GSNpcNavIndex.pieces(b._nav, b._nav.points.size())

	for d: Array in b._deferred_links:
		var from: int = d[0]
		var to: int = d[1]
		var pair: Array = d[2]

		if GSNpcNavIndex.piece_of(parent, from) != GSNpcNavIndex.piece_of(parent, to):
			_connect_link(b, from, to, pair)
			GSNpcNavIndex.join_pieces(parent, from, to)
		else:
			b._unlinked += 1
			if b._unlinked_examples.size() < GSNpcNavBuilder.LINK_EXAMPLES:
				b._unlinked_examples.append("%s -> %s (obstacle)" % [pair[0], pair[1]])

	b._deferred_links.clear()


## Joins the nearest pairs of points across pieces, shortest first, one join for each pair of pieces.
static func _bridge_pieces(b: GSNpcNavBuilder) -> void:
	var nav := b._nav
	var points := nav.points
	var parent := GSNpcNavIndex.pieces(nav, points.size())

	var found: Array[Vector3] = []

	for i in points.size():
		for j in nav.points_within(points[i], b.bridge_gap):
			if j <= i or GSNpcNavIndex.piece_of(parent, i) == GSNpcNavIndex.piece_of(parent, j):
				continue

			if absf(points[i].y - points[j].y) > b._rise(points[i], points[j], b._slopes[i], b._slopes[j]):
				continue

			if not b._crosses_obstacle(points[i], points[j]):
				found.append(Vector3(points[i].distance_to(points[j]), i, j))

	found.sort_custom(func(x: Vector3, y: Vector3) -> bool: return x.x < y.x or (x.x == y.x and (x.y < y.y or (x.y == y.y and x.z < y.z))))
	var bridged := 0

	for pair in found:
		if GSNpcNavIndex.piece_of(parent, int(pair.y)) != GSNpcNavIndex.piece_of(parent, int(pair.z)):
			nav.connect_points(int(pair.y), int(pair.z))
			GSNpcNavIndex.join_pieces(parent, int(pair.y), int(pair.z))
			bridged += 1

	if bridged > 0 and b.log_summary:
		GSLog.debug(GSNpcNavBuilder.CHANNEL, "navigation pieces bridged", {"bridges": bridged, "gap": b.bridge_gap})
