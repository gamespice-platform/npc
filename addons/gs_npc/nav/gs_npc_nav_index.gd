class_name GSNpcNavIndex
extends RefCounted

## The piece (union-find) helpers [GSNpcNavLinks] joins a build's separate pieces with. Static and stateless.

## The union-find parents of [param count] points joined along the data's edges.
static func pieces(nav: GSNpcNavData, count: int) -> PackedInt32Array:
	var parent := PackedInt32Array()
	parent.resize(count)

	for i in parent.size():
		parent[i] = i

	var edges := nav.edges

	for k in range(0, edges.size(), 2):
		join_pieces(parent, edges[k], edges[k + 1])

	return parent


static func piece_of(parent: PackedInt32Array, i: int) -> int:
	while parent[i] != i:
		parent[i] = parent[parent[i]]
		i = parent[i]

	return i


static func join_pieces(parent: PackedInt32Array, a: int, b: int) -> void:
	var ra := piece_of(parent, a)
	var rb := piece_of(parent, b)

	if ra != rb:
		parent[rb] = ra
