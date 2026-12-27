class_name GSNpcNavPieces
extends RefCounted

## Which piece of a native search's graph each point is in, so [method GSNpcNavGraph.find_path] can tell a
## filtered search's goal is unreachable without searching everything the start reaches to find out.
## An instance is a labelling grouped by piece ([method grouped], [method groups_of]).


## Each point's piece in [param astar] (points 0 to [param count] - 1; -1 a disabled point), by union-find over its
## connections read both ways, the least index of a piece naming it. Kept on the search itself, so a rebuilt or
## copied search has its own; built on its first filtered plan, after any links a subclass added to it.
static func of(astar: AStar3D, count: int) -> PackedInt32Array:
	if astar.has_meta(&"gs_pieces"):
		return astar.get_meta(&"gs_pieces")

	# gs-sim walks its own copy of the search (the one paths are asked of), 668k points in one call.
	GSNpcNavNativeSearch.prepare(astar)

	if GSNpcNavNativeSearch.is_native(astar):
		var sim: Object = astar.get_meta(&"gs_search")

		if sim.has_method(&"pieces") and sim.point_count() == count:
			var found: PackedInt32Array = sim.pieces()
			var tr := PackedInt32Array() #TEMPPARITY
			tr.resize(count) #TEMPPARITY
			for i in count: tr[i] = i if astar.has_point(i) and not astar.is_point_disabled(i) else -1 #TEMPPARITY
			for i in count: #TEMPPARITY
				if tr[i] < 0: continue #TEMPPARITY
				for next in astar.get_point_connections(i): #TEMPPARITY
					if next >= count or tr[next] < 0: continue #TEMPPARITY
					var a := i #TEMPPARITY
					while tr[a] != a: #TEMPPARITY
						tr[a] = tr[tr[a]] #TEMPPARITY
						a = tr[a] #TEMPPARITY
					var b := int(next) #TEMPPARITY
					while tr[b] != b: #TEMPPARITY
						tr[b] = tr[tr[b]] #TEMPPARITY
						b = tr[b] #TEMPPARITY
					if a != b: tr[maxi(a, b)] = mini(a, b) #TEMPPARITY
			for i in count: #TEMPPARITY
				if tr[i] >= 0: tr[i] = tr[tr[i]] #TEMPPARITY
			print("NAVPARITY pieces n=%d same=%s" % [count, tr == found]) #TEMPPARITY
			astar.set_meta(&"gs_pieces", found)
			return found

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


## The points of each piece: piece [code]p[/code]'s are [member order] from [code]first[p][/code] to [code]first[p + 1][/code], in index order.
## The nearest point of a small piece is then read from its own points, not every point between it and the goal
## (ringing out from a small island to the goal costs 69 ms a plan on gm_balkans).
var labels: PackedInt32Array = PackedInt32Array()
var first: PackedInt32Array = PackedInt32Array()
var order: PackedInt32Array = PackedInt32Array()


## How many points piece [param label] has (0 for one out of range).
func size_of(label: int) -> int:
	if label < 0 or label + 1 >= first.size():
		return 0

	return first[label + 1] - first[label]


## [param p_labels] grouped (a counting sort): a point labelled -1 is in no piece. Labels must be below the point count.
static func grouped(p_labels: PackedInt32Array) -> GSNpcNavPieces:
	var out := GSNpcNavPieces.new()
	var count := p_labels.size()
	out.labels = p_labels
	out.first.resize(count + 1)
	out.first.fill(0)

	for i in count:
		var label := p_labels[i]

		if label >= 0:
			out.first[label + 1] += 1

	for label in count:
		out.first[label + 1] += out.first[label]

	out.order.resize(out.first[count])
	var at := out.first.duplicate()

	for i in count:
		var label := p_labels[i]

		if label >= 0:
			out.order[at[label]] = i
			at[label] += 1

	return out


## [method of], grouped; kept on the search beside it.
static func groups_of(astar: AStar3D, count: int) -> GSNpcNavPieces:
	if astar.has_meta(&"gs_piece_groups"):
		return astar.get_meta(&"gs_piece_groups")

	var out := grouped(of(astar, count))
	astar.set_meta(&"gs_piece_groups", out)
	return out


## Hands [param original]'s pieces to its [param copies] (one per search worker) once it has them, rather than each
## copy labelling its own: 255 ms on a big map.
static func share(original: AStar3D, copies: Array) -> void:
	if not original.has_meta(&"gs_piece_groups"):
		return

	for copy: AStar3D in copies:
		if not copy.has_meta(&"gs_piece_groups"):
			copy.set_meta(&"gs_pieces", original.get_meta(&"gs_pieces"))
			copy.set_meta(&"gs_piece_groups", original.get_meta(&"gs_piece_groups"))
