extends SceneTree

const Grove = preload("res://scripts/world/earth/earth_grove.gd")
const Soil = Grove.Soil
var failures := 0


func _check(ok: bool, message: String) -> void:
	if not ok:
		if failures < 5:
			push_error(message)
		failures += 1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var soil := Soil.new()
	var a := Grove.new()
	var b := Grove.new()
	root.add_child(a)
	root.add_child(b)
	a.bind(soil)
	a.bind(soil)
	b.bind(Soil.new())
	_check(a.get_child_count() == 8 and b.get_child_count() == 8, "unique batches")
	var sides := [0, 0, 0, 0]
	var plants := 0
	var rendered := DisplayServer.get_name() != "headless"
	var first := {}
	for layer in a.get_children():
		var batch: MultiMesh = layer.multimesh
		_check(batch.instance_count > 0 and batch.mesh.get_aabb().size.y > 0.5, "empty layer")
		plants += batch.instance_count
	_check(a._roots.keys() == b._roots.keys(), "client tiles")
	for tile in a._roots:
		for i in a._roots[tile].size():
			var entry: Dictionary = a._roots[tile][i]
			var pose: Transform3D = entry.pose
			_check(pose == b._roots[tile][i].pose and not entry.hidden, "client layout")
			if rendered:
				_check(pose.is_equal_approx(entry.batch.get_instance_transform(entry.index)), "upload")
			var p: Vector3 = soil.map.inverse(pose.origin)
			_check(absf(p.y) < 0.001, "root above or below terrain")
			var delta := Vector2(p.x, p.z + 60.0)
			var axis := delta.abs().max_axis_index()
			var depth := absf(delta[axis]) - 80.0
			_check(depth > 3.4 and depth < 50.0, "outside planted belt")
			_check(absf(delta.x) > 11.0 and absf(delta.y) > 7.0, "blocked lane")
			if pose.basis.y.length() > 5:
				sides[2 * axis + int(delta[axis] > 0)] += 1
			if entry.batch == a.get_child(0).multimesh and entry.index == 0:
				first = entry
	_check(sides.min() > 0, "trees missing along one edge")

	var trees: MultiMesh = first.batch
	var mm: Vector3 = (first.pose.origin * 1000).round()
	var key := Soil.Pages.key_for(mm)
	var data := Soil.Pages.encode(key, [mm])
	_check(soil.receive({"mode":"cut", "revision":1, "chunk":[key.x,key.y,key.z],
		"data":Marshalls.raw_to_base64(data), "actor":"a", "removed":{}, "depth_mm":0}), "cut")
	_check(first.hidden, "floating tree")
	b.bind(soil)
	_check(b._roots[Soil.Field.tile_of(first.pose.origin)][0].hidden, "late join")
	if rendered:
		_check(trees.get_instance_transform(0).basis.y.is_zero_approx(), "visible in hole")
		_check(trees.get_instance_transform(1).basis.y.length() > 5, "unrelated tree removed")
		_check(b.get_child(0).multimesh.get_instance_transform(0).basis.y.is_zero_approx(), "join upload")
	for mode in ["begin", "end"]:
		_check(soil.receive({"mode":mode, "revision":2}), "reset")
	_check(not first.hidden, "missing tree after reset")
	if rendered:
		_check(first.pose.is_equal_approx(trees.get_instance_transform(0)), "reset upload")
	print("Earth grove plants=", plants, " trees by edge=", sides, " failures=", failures)
	a.free()
	b.free()
	quit(int(failures > 0))
