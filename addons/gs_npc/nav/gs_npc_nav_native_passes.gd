class_name GSNpcNavNativePasses
extends RefCounted

## [GSNpcNavBuilder]'s point, neighbour, edge and cover passes in GameSpice Sim ([code]GSSimNavBuild[/code]). There is no script form.
## The builder keeps one, drives the phases and time slices through it, and owns the state each pass leaves behind.

## The gs-sim class, looked up by name so this script parses without the library.
const CLASS := &"GSSimNavBuild"

## Loose points handed over per call, so a time slice can still end inside a big set.
const SET_BATCH := 4096

## Points the edge and cover passes take per call when time-sliced.
const EDGE_BATCH := 2048

var _sim: Object = null

## The neighbour edges made so far; handed to the data when the pass ends.
var _edges := PackedInt32Array()


## Hands the builder's settings and boxes over for a new build.
func begin(b: GSNpcNavBuilder) -> void:
	if _sim == null:
		_sim = ClassDB.instantiate(CLASS)

	_edges = PackedInt32Array()
	var boxes := PackedVector3Array()
	boxes.resize(b._obstacles.size() * 2)

	for index in b._obstacles.size():
		boxes[index * 2] = b._obstacles[index].position
		boxes[index * 2 + 1] = b._obstacles[index].size

	_sim.begin(b.spacing, b.clearance, b.neighbour_reach, b._under_feet(), b._overhead(), b.centre_narrow_floors, b.cover_range, boxes)


## A whole floor per call: the native pass is fast enough that a slice ends between floors.
func step_floors(b: GSNpcNavBuilder) -> void:
	while b._floor_index < b._floors.size():
		var floor_data: Dictionary = b._floors[b._floor_index]
		var area: AABB = floor_data["area"]
		var floor_area_id := int(floor_data.get("area_id", GSNpcNavData.AREA_GROUND))
		_sim.place_floor(area, float(floor_data["height"]), floor_area_id, int(floor_data.get("flags", 0)))
		b._floor_index += 1

		if b._timed_out():
			b._publish(GSNpcNavBuilder.W_POINTS * 0.5 * float(b._floor_index) / float(maxi(b._floors.size(), 1)), "points")
			return

	b._phase = GSNpcNavBuilder.Phase.SETS
	b._publish(GSNpcNavBuilder.W_POINTS * 0.5, "points")


func step_sets(b: GSNpcNavBuilder) -> void:
	while b._set_index < b._point_sets.size():
		var set_data: Dictionary = b._point_sets[b._set_index]
		var pts: PackedVector3Array = set_data["points"]

		while b._set_cursor < pts.size():
			var last := mini(b._set_cursor + SET_BATCH, pts.size())
			_sim.place_points(pts, b._set_cursor, last, float(set_data["slope"]), int(set_data["area_id"]), int(set_data["flags"]))
			b._set_cursor = last

			if b._timed_out():
				return

		b._set_index += 1
		b._set_cursor = 0

	b._phase = GSNpcNavBuilder.Phase.POINTS
	b._cursor = 0
	b._publish(GSNpcNavBuilder.W_POINTS * 0.75, "points")


## The placed points as one array each: what add_point per point would have appended.
func step_points(b: GSNpcNavBuilder) -> void:
	b._nav.points = _sim.positions()
	b._nav.areas = _sim.areas()
	b._nav.flags = _sim.flags()
	b._nav.invalidate_index()
	b._slopes = _sim.slopes()
	b._phase = GSNpcNavBuilder.Phase.BUCKETS
	b._cursor = 0


func step_buckets(b: GSNpcNavBuilder) -> void:
	_sim.index_neighbours()
	b._phase = GSNpcNavBuilder.Phase.EDGES
	b._cursor = 0
	b._edge_total = b._nav.points.size()
	b._publish(GSNpcNavBuilder.W_POINTS, "edges")


## Every edge the native pass makes is a valid pair of distinct points, so it goes in as one array, not one
## connect_points (and its result object) per edge.
func step_edges(b: GSNpcNavBuilder) -> void:
	var weight := GSNpcNavBuilder.W_EDGES

	if b._worker_count() > 1 and b._deadline < 0:
		_edges.append_array(_sim.edges(b._cursor, b._edge_total, b._worker_count()))
		b._cursor = b._edge_total

	while b._cursor < b._edge_total:
		var last := mini(b._cursor + EDGE_BATCH, b._edge_total)
		_edges.append_array(_sim.edges(b._cursor, last, 1))
		b._cursor = last
		b._publish(GSNpcNavBuilder.W_POINTS + weight * float(b._cursor) / float(b._edge_total), "edges")

		if b._timed_out():
			return

	# Nothing joins points before this pass, so the edges are exactly these.
	b._nav.edges = _edges
	_edges = PackedInt32Array()
	b._phase = GSNpcNavBuilder.Phase.LINKS
	b._cursor = 0
	b._publish(GSNpcNavBuilder.W_POINTS + weight, "links")


func step_cover(b: GSNpcNavBuilder, total: int) -> void:
	var count := b._worker_count() if b._deadline < 0 else 1
	var batch := total if b._deadline < 0 else EDGE_BATCH
	var base := GSNpcNavBuilder.W_POINTS + GSNpcNavBuilder.W_EDGES + GSNpcNavBuilder.W_LINKS

	while b._cursor < total:
		var last := mini(b._cursor + batch, total)
		var found: Dictionary = _sim.cover(b._nav.flags, GSNpcNavData.Flag.NO_HIDE, b._cursor, last, count)
		b._cover_normal.append_array(found["normals"])
		b._cover_has.append_array(found["has"])
		b._cursor = last
		b._publish(base + GSNpcNavBuilder.W_COVER * float(b._cursor) / float(total), "cover")

		if b._timed_out():
			return

	b._apply_cover()
	b._finish()


## Whether the straight line between two points passes through an obstacle, sampled every half grid step.
## The bridge candidates of [GSNpcNavLinks] between the pieces of [param parent], as (distance, i, j), shortest first.
# native-twin: GSSimNavBuild.bridge_pairs
func bridge_pairs(b: GSNpcNavBuilder, parent: PackedInt32Array) -> PackedVector3Array:
	return _sim.bridge_pairs(b._nav.points, parent, b._slopes, b.spacing, b.bridge_gap)


func crosses(from: Vector3, to: Vector3) -> bool:
	return _sim.crosses(from, to)


## Drops the build's points and index; the object stays for the next build.
func clear() -> void:
	_sim.clear()
	_edges = PackedInt32Array()
