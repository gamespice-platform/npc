extends "res://examples/selftest/native_batch_tests.gd"

## Manual navigation edits and the `nav_*` verbs (the suite is npc_selftest.gd).


func _test_nav_edits() -> void:
	_section("navigation manual edits")

	if GSNpcNavEdits.native() == null:
		var waived := OS.has_environment("CI")

		# 12 checks either way (CHECKS): the edits need GameSpice Sim, which CI does not install.
		for _i in 12:
			_check(waived, "GameSpice Sim has GSSimNavEdit (189 or newer)")

		_done()
		return

	var builder := GSNpcNavBuilder.new()
	builder.spacing = 2.0
	builder.generate_cover = false
	builder.add_floor(AABB(Vector3(-6, 0, -6), Vector3(12, 0, 12)), 0.0)
	var base := builder.build(&"edits", "digest")
	var map := "selftest_edits"
	DirAccess.remove_absolute(GSNpcNavEdits.file_for(map))

	var tools := GSNpcNavTools.new()
	tools.base_fn = func() -> GSNpcNavData: return base
	tools.map_fn = func() -> StringName: return StringName(map)
	var far := Vector3(20, 0, 0)

	var added := tools.run("add", PackedStringArray(["20,0,0"]))
	_check(added["ok"], "nav_add takes a position", str(added["lines"]))
	_check(FileAccess.file_exists(GSNpcNavEdits.file_for(map)), "an edit is on disk as it is made")
	var edge := base.points[base.nearest_point(Vector3(6, 0, 0), 3.0)]
	var joined := tools.run("connect", PackedStringArray(["%f,%f,%f" % [edge.x, edge.y, edge.z], "20,0,0"]))
	_check(joined["ok"], "nav_connect joins two positions", str(joined["lines"]))
	var marked := tools.run("mark", PackedStringArray(["crouch", "20,0,0"]))
	_check(marked["ok"], "nav_mark sets an attribute", str(marked["lines"]))

	var again := GSNpcNavTools.new()
	again.map_fn = tools.map_fn
	var out := again.applied(base)
	var i := out.nearest_point(far, 0.5)
	_check(i >= 0 and out.point_count() == base.point_count() + 1, "a fresh load replays the added point")
	_check(i >= 0 and out.flags_of(i) & GSNpcNavData.Flag.CROUCH != 0, "and its attribute")
	_check(base.point_count() == out.point_count() - 1, "the generated graph is left as built")

	var graph := GSNpcNavGraph.new(out)
	_check(not graph.find_path(Vector3(-4, 0, 0), far, 3.0).is_empty(), "a path reaches the added point")
	var check := tools.run("check", PackedStringArray())
	_check(check["ok"] and str(check["lines"]).contains("1 separate piece"), "nav_check sees one piece", str(check["lines"]))

	tools.run("remove", PackedStringArray(["%f,%f,%f" % [edge.x, edge.y, edge.z]]))
	var rebuilt := GSNpcNavTools.new()
	rebuilt.map_fn = tools.map_fn
	var removed := rebuilt.applied(builder.build(&"edits", "digest"))
	_check(removed.nearest_point(edge, 0.5) == -1 and base.nearest_point(edge, 0.5) >= 0,
		"removal holds over a rebuilt graph")

	var shrunk := GSNpcNavBuilder.new()
	shrunk.spacing = 2.0
	shrunk.generate_cover = false
	shrunk.add_floor(AABB(Vector3(-6, 0, -6), Vector3(4, 0, 4)), 0.0)
	var other := GSNpcNavTools.new()
	other.map_fn = tools.map_fn
	var _replayed := other.applied(shrunk.build(&"edits", "digest2"))
	_check(not other.edits.stale.is_empty(), "edits whose ground is gone are stale, not guessed at")

	tools.run("delete_edits", PackedStringArray())
	_check(not FileAccess.file_exists(GSNpcNavEdits.file_for(map)), "nav_delete_edits removes the file")
	_done()
