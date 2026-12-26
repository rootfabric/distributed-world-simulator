extends SceneTree
const Stream = preload("res://scripts/world/planetary/streaming/forest_stream.gd")
const View = preload("res://scripts/world/planetary/streaming/forest_view.gd")
const Replica = preload("res://scripts/world/planetary/streaming/surface_replica.gd")
const Worker = Stream.Worker


func _initialize() -> void:
	quit(1)
	var profile := Worker.Layers.earth_overlay("drain 20260726")
	var host := Stream.Authority.new()
	var folder := "user://forest-test-" + str(Time.get_ticks_usec())
	assert(host.setup(profile,folder))
	var up := Worker.Layers.Generator.direction(62.4,94.7)
	var cell := Worker.Layers.Generator.address(up,Worker.Plants.level(host.body))
	var worker := Worker.new()
	var full := {}
	for kind in [Worker.GROVE, Worker.CROWNS]:
		var key := Vector4i(cell.x,cell.y,cell.z,kind)
		worker.start(key,host.scope,profile,host._edits,folder)
		worker.stop()
		var data: Dictionary = bytes_to_var(worker.result.bytes).data
		if kind == Worker.GROVE:
			full = data
			assert(not full.trunks.is_empty())
		else:
			assert(worker.result.cached)
			assert(data.trunks == full.trunks)
			DirAccess.remove_absolute(worker.path())
	var key := Vector4i(cell.x,cell.y,cell.z,Worker.CROWNS)
	worker.start(key,host.scope,profile,host._edits,folder)
	worker.stop()
	var fresh: Dictionary = bytes_to_var(worker.result.bytes).data
	assert(not worker.result.cached and fresh.trunks.size() == full.trunks.size())
	for id in full.trunks:
		assert(fresh.trunks[id][0] == full.trunks[id][0] and fresh.trunks[id][2] == full.trunks[id][2])
	var service := Stream.new()
	service.scope = host.scope
	var frame := service._pack(key,fresh.origin,fresh.trunks)
	assert(var_to_bytes(frame).size() < 24576)
	var replica := Replica.new()
	var view := View.new()
	view.receive(frame,replica)
	var near_key := Vector4i(cell.x,cell.y,cell.z,Worker.GROVE)
	var near := Node3D.new()
	replica.active[near_key] = near
	view.project(fresh.origin,replica)
	assert(near.visible and not view.pages[near_key].visible)
	view.project(fresh.origin+up*415,replica)
	assert(not near.visible and view.pages[near_key].visible)
	var batch: MultiMesh = view.pages[near_key].multimesh
	var first: Vector2i = full.trunks.keys()[0]
	var pose: Transform3D = full.trunks[first][2]
	assert((fresh.origin+view._vec(frame.poses,9)).distance_to(pose.origin)<.001)
	# The headless dummy rasterizer does not retain MultiMesh transforms.
	if DisplayServer.get_name() != "headless":
		assert((fresh.origin+batch.get_instance_transform(0).origin).distance_to(pose.origin)<.001)
		replica._hide(view.pages[near_key],first)
		assert(batch.get_instance_transform(0).basis.x.is_zero_approx())
	print("FOREST_LOD_PASS trees=",fresh.trunks.size())
	view.free()
	near.free()
	replica.free()
	host.free()
	quit(0)
