class_name GSNpcNavBuilder
extends RefCounted

## Turns a code-built map's own constants into [GSNpcNavData]; what a game's `tools/export_nav.gd` calls.
## A game hands it the walkable rectangles and obstacle boxes it drew the map from, and gets a point graph back.
## The recorded digest of those constants is what fails a suite when a wall moves and the tool was not re-run.

## Metres between graph points. Smaller is a better path and a slower search.
## Two metres is about a body width: finer buys paths nobody can tell apart, coarser cuts corners.
var spacing: float = 2.0

## How far from a point an NPC still counts as on the graph. Written into the data.
var point_radius: float = 2.0

## How far a point must be from an obstacle box to be kept, in metres.
## Half a body: zero puts points against the geometry and every path scrapes it.
var clearance: float = 0.6

## Whether to record cover spots beside the obstacles.
## A runtime handed a graph cannot raycast the map it came from, so the spots must be written here.
var generate_cover: bool = true

## How far, in spacings, two points may be and still join. 1.5 takes the grid's diagonal; 1.6 also
## joins the columns of two abutting floor rectangles whose grids sit half a step apart (1.58).
var neighbour_reach: float = 1.5

## How far below a point's height an obstacle's top may be and still block it, in metres; below
## that it is under the feet (a stair tread beside the flight's top step). Negative: the clearance.
var obstacle_under_feet: float = -1.0

## How far above a point an obstacle's underside may be and still block it, in metres: a body that tall does not
## fit in the gap (a desk top on legs). Negative: the clearance, which lets a body walk under anything 0.35 m up.
var obstacle_overhead: float = -1.0

## Whether a link whose snapped edge runs through an obstacle is dropped, unless it is the only join between its ends.
## Off: every link is trusted. A link drawn clear of a thin wall can still snap to points on both sides of it.
var links_check_obstacles: bool = false

## Metres within which two separate pieces of the graph are joined by their nearest pair of points, when
## that pair is within a step in height and nothing solid is between. Zero is off. For a floor plan whose
## rooms stop a metre short of each other (a threshold, a wall's thickness) and would be islands.
var bridge_gap: float = 0.0

## A floor no wider than half a spacing holds no grid point (the first sits half a spacing in); on
## puts one row or column at its middle, so a walkway cut into slivers is not a gap in the graph.
var centre_narrow_floors: bool = false

## How close a point must be to an obstacle to count as cover, in metres.
## Closer and only points scraping the wall qualify; further and a corridor's middle is "cover".
var cover_range: float = 1.6

## Walkable areas as {aabb, height, area_id, flags} — the floors the map built.
var _floors: Array = []

## Loose points on uneven ground: {points, slope, area_id, flags}.
var _point_sets: Array = []

## Solid boxes that a point may not be inside of.
var _obstacles: Array[AABB] = []

## Extra links a generator wants that the grid cannot find: a ladder, a drop, a
## teleport. Pairs of world positions.
var _links: Array = []

enum Phase { IDLE, FLOORS, SETS, POINTS, BUCKETS, EDGES, LINKS, COVER, DONE }

## Tasks the edge and cover passes are split across when [method step] is given no time budget.
## One is a plain serial pass; below zero is one per core but one ([method GSParallel.resolve_workers]). No upper
## limit but [member GSParallel.auto_max] on the automatic count. The result is the same for any count.
var workers: int = 1

## Whether the build writes its own warning about links it could not place. A caller that builds on a
## worker thread turns it off (the log is main-thread) and reads [method link_report] instead.
var log_summary := true

## The build's point, edge and cover passes in GameSpice Sim; made by the first [method begin].
var _native: GSNpcNavNativePasses = null

var _lock := Mutex.new()
var _cancelled := false
var _progress := 0.0
var _stage := "idle"
var _phase := Phase.IDLE
var _deadline := -1
var _nav: GSNpcNavData = null
var _map_id: StringName = &""
var _slopes := PackedFloat32Array()
var _cover_normal := PackedVector3Array()
var _cover_has := PackedByteArray()
var _unlinked := 0
var _deferred_links: Array = []
var _unlinked_examples: Array[String] = []
var _floor_index := 0
var _column := NAN
var _set_index := 0
var _set_cursor := 0
var _cursor := 0
var _edge_total := 0
## How many unplaceable links a build's one warning names.
const LINK_EXAMPLES := 3



## Adds a walkable rectangle. [param area] is used for its X and Z; Y comes from
## [param stand_height], which is where an NPC's feet go.
func add_floor(
	area: AABB,
	stand_height: float,
	area_id: int = GSNpcNavData.AREA_GROUND,
	point_flags: int = 0
) -> void:
	_floors.append({
		"area": area,
		"height": stand_height,
		"area_id": area_id,
		"flags": point_flags,
	})


## Adds points on uneven ground (a converted map's terrain). Two of them join where the rise
## is at most [param max_slope] per metre between them; a floor point keeps the floor's step.
func add_points(
	points: PackedVector3Array,
	max_slope: float,
	area_id: int = GSNpcNavData.AREA_GROUND,
	point_flags: int = 0
) -> void:
	_point_sets.append({"points": points, "slope": max_slope, "area_id": area_id, "flags": point_flags})


## Adds a box nothing may stand inside.
func add_obstacle(box: AABB) -> void:
	_obstacles.append(box)


## Forces a connection between two places the grid would not join, such as a ladder or a drop.
## The grid joins neighbours on one floor only, so a stair built as steps needs one.
## [param reach] above 0 widens the point search at each end to that many metres, within [param height_tolerance] of the end's height.
func add_link(from: Vector3, to: Vector3, link_flags: int = 0, reach: float = 0.0, height_tolerance: float = 1.5) -> void:
	_links.append([from, to, link_flags, reach, height_tolerance])


## Generates the data in one call, on this thread. [param digest] comes from [method GSNpcNavData.digest_of].
## For a build that must not stall a frame use [method begin] and [method step] (time-sliced on the
## main thread) or call [method step] with no budget from a worker thread.
func build(map_id: StringName, digest: String) -> GSNpcNavData:
	begin(map_id, digest)

	while not step(0.0) and not _cancelled:
		pass

	return result()


## Whether [method step] has finished the build begun by [method begin].
func is_done() -> bool:
	return _phase == Phase.DONE and not _cancelled


## The finished data; null until [method is_done].
func result() -> GSNpcNavData:
	return _nav if _phase == Phase.DONE and not _cancelled else null


## Whether [method cancel] was called since [method begin]; a cancelled build has no result.
func is_cancelled() -> bool:
	return _cancelled


## How far the build has got, 0 to 1, never going back. Safe to poll from any thread.
func progress() -> float:
	_lock.lock()
	var value := _progress
	_lock.unlock()
	return value


## The name of the pass the build is in ("points", "edges", "links", "cover", "done"). Safe from any thread.
func stage() -> String:
	_lock.lock()
	var value := _stage
	_lock.unlock()
	return value


## What the unplaceable links were: `map`, `links` (how many), `of` (how many were given) and `first` (a few examples).
## Empty when every link found its points. One line per build, because a converted map has hundreds.
func link_report() -> Dictionary:
	if _unlinked == 0:
		return {}
	return {"map": String(_map_id), "links": _unlinked, "of": _links.size(), "first": _unlinked_examples}


## Starts a build that [method step] then runs in pieces. Nothing is generated yet.
func begin(map_id: StringName, digest: String) -> void:
	_nav = GSNpcNavData.new()
	_nav.map_id = map_id
	_nav.source_digest = digest
	_nav.point_radius = point_radius
	_nav.grid_spacing = spacing
	_map_id = map_id
	_slopes = PackedFloat32Array()
	_cover_normal = PackedVector3Array()
	_cover_has = PackedByteArray()
	_cancelled = false
	_unlinked = 0
	_deferred_links.clear()
	_unlinked_examples = []
	_floor_index = 0
	_column = NAN
	_set_index = 0
	_set_cursor = 0
	_cursor = 0
	_edge_total = 0
	_progress = 0.0
	_phase = Phase.FLOORS
	_publish(0.0, "points")

	# No library, no navigation: the build ends at once, empty, and says why.
	if not _begin_native():
		_finish()


## Hands the settings and boxes to GameSpice Sim. False, with an error, without its library.
func _begin_native() -> bool:
	if not GSNpcNavNativePasses.available():
		_native = null
		push_error("GSNpcNavBuilder: navigation is built by GameSpice Sim (gs_sim), which is not loaded.")
		return false

	if _native == null:
		_native = GSNpcNavNativePasses.new()

	_native.begin(self)
	return true


## Runs the build for about [param budget_ms] milliseconds (0 = to the end); returns whether it finished.
## Pure arithmetic with no scene tree, so safe on a worker thread while nothing else touches the builder.
## With [member workers] above one and no budget the edge and cover passes split across tasks, merged in order (same result).
func step(budget_ms: float = 0.0) -> bool:
	_deadline = Time.get_ticks_usec() + int(budget_ms * 1000.0) if budget_ms > 0.0 else -1

	while _phase != Phase.DONE:
		if _cancelled:
			return false

		if _timed_out():
			return false

		match _phase:
			Phase.FLOORS:
				_step_floors()
			Phase.SETS:
				_step_sets()
			Phase.POINTS:
				_step_points()
			Phase.BUCKETS:
				_step_buckets()
			Phase.EDGES:
				_step_edges()
			Phase.LINKS:
				_step_links()
			Phase.COVER:
				_step_cover()

	return true


func _timed_out() -> bool:
	return _cancelled or (_deadline >= 0 and Time.get_ticks_usec() >= _deadline)


## Asks a running [method step] to return at its next check; [method is_done] stays false. Safe from any thread.
func cancel() -> void:
	_cancelled = true


func _publish(fraction: float, stage_name: String) -> void:
	_lock.lock()
	_progress = maxf(_progress, minf(fraction, 1.0))
	_stage = stage_name
	_lock.unlock()


## Fractions of the whole each pass is worth, measured on a 22 000-point map: the edge pass is most of it.
const W_POINTS := 0.10
const W_EDGES := 0.65
const W_LINKS := 0.02
const W_COVER := 0.23


func _step_floors() -> void:
	_native.step_floors(self)


func _step_sets() -> void:
	_native.step_sets(self)


func _step_points() -> void:
	_native.step_points(self)


func _step_buckets() -> void:
	_native.step_buckets(self)


func _step_edges() -> void:
	if _edge_total == 0:
		_phase = Phase.LINKS
		return

	_native.step_edges(self)


## [member workers] resolved: at least one, and 1 where the platform has no threads.
func _worker_count() -> int:
	return maxi(GSParallel.resolve_workers(workers), 1)


## Links and bridges ([GSNpcNavLinks]), then on to cover.
func _step_links() -> void:
	if not GSNpcNavLinks.step(self):
		return

	_cursor = 0
	_phase = Phase.COVER if generate_cover else Phase.DONE
	_publish(W_POINTS + W_EDGES + W_LINKS, "cover" if generate_cover else "done")

	if _phase == Phase.DONE:
		_finish()


func _step_cover() -> void:
	var total := _nav.points.size()

	if total == 0:
		_finish()
		return

	_native.step_cover(self, total)


func _apply_cover() -> void:
	for i in _cover_has.size():
		if _cover_has[i] != 0:
			_nav.add_cover(_nav.points[i], _cover_normal[i], GSNpcNavData.Cover.IN_COVER)


func _finish() -> void:
	if _native != null:
		_native.clear()
	_phase = Phase.DONE
	_publish(1.0, "done")


## The most two neighbours may differ in height: a step on a floor, the slope on uneven ground.
func _rise(a: Vector3, b: Vector3, slope_a: float, slope_b: float) -> float:
	if slope_a <= 0.0 or slope_b <= 0.0:
		return spacing * 0.5
	return minf(slope_a, slope_b) * Vector2(a.x - b.x, a.z - b.z).length()


func _overhead() -> float:
	return clearance if obstacle_overhead < 0.0 else obstacle_overhead


func _under_feet() -> float:
	return clearance if obstacle_under_feet < 0.0 else obstacle_under_feet


## Whether the straight line between two points passes through an obstacle, as GameSpice Sim samples it:
## never true without the library. Asked by [GSNpcNavLinks] during a build.
func _crosses_obstacle(a: Vector3, b: Vector3) -> bool:
	if _native == null and not _begin_native():
		return false

	return _native.crosses(a, b)


func describe() -> Dictionary:
	return {
		"floors": _floors.size(),
		"point_sets": _point_sets.size(),
		"obstacles": _obstacles.size(),
		"links": _links.size(),
		"cover": generate_cover,
		"spacing": spacing,
	}
