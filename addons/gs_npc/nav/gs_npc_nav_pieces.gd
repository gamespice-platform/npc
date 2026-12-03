class_name GSNpcNavPieces
extends RefCounted

## Which piece of a native search's graph each point is in, so [method GSNpcNavGraph.find_path] can tell a
## filtered search's goal is unreachable without searching everything the start reaches to find out.


## Each point's piece in [param astar] (points 0 to [param count] - 1; -1 a disabled point), by union-find over its
## connections read both ways, the least index of a piece naming it. Kept on the search itself, so a rebuilt or
## copied search has its own; built on its first filtered plan, after any links a subclass added to it.
static func of(astar: AStar3D, count: int) -> PackedInt32Array:
	if astar.has_meta(&"gs_pieces"):
		return astar.get_meta(&"gs_pieces")

	var root := PackedInt32Array()
	root.resize(count)

	for i in count:
		root[i] = i if astar.has_point(i) and not astar.is_point_disabled(i) else -1

	for i in count:
		if root[i] < 0:
			continue

		for next in astar.get_point_connections(i):
			if next >= count or root[next] < 0:
				continue

			# Both roots, halving each walk as it goes (in place: a packed array handed to a helper is a copy).
			var a := i

			while root[a] != a:
				root[a] = root[root[a]]
				a = root[a]

			var b := int(next)

			while root[b] != b:
				root[b] = root[root[b]]
				b = root[b]

			if a != b:
				root[maxi(a, b)] = mini(a, b)

	# Every root is its piece's least index, so one pass in index order labels each point.
	for i in count:
		if root[i] >= 0:
			root[i] = root[root[i]]

	astar.set_meta(&"gs_pieces", root)
	return root
