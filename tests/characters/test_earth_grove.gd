extends SceneTree

const Grove = preload("res://scripts/world/earth/earth_grove.gd")
const Soil = Grove.Soil
const Distance = Grove.Distance
var failures := 0


func _check(ok: bool, message: String) -> void:
	if not ok:
		if failures < 5:
			push_error(message)
		failures += 1


func _initialize() -> void:
	_run.call_deferred()


func _visit(grove: Grove, x: float, z: float) -> Dictionary:
	var point := grove._ground(Vector2(x, z))
	var start := Time.get_ticks_usec()
	grove._plan(point + Vector3.UP * 2)
	var peak_us := 0
	var steps := 0
	while grove.is_streaming():
		if Time.get_ticks_usec() - start > 30000000:
			_check(false, "stream stalled")
			break
		var tick := Time.get_ticks_usec()
		grove._advance(Grove.BUDGET_US)
		peak_us = maxi(peak_us, Time.get_ticks_usec() - tick)
		steps += 1
		OS.delay_usec(300)
	var plants := [0, 0, 0]
	var poses := {}
	var layers := 0
	_check(grove._patches.size() == grove._wanted.size(), "incomplete stream")
	for key in grove._patches:
		var patch: Dictionary = grove._patches[key]
		_check(grove._wanted.get(key, -1) == patch.lod, "stale LOD published")
		layers += patch.layers.size()
		for entry in patch.entries:
			var pose: Transform3D = entry.pose
			var group: int = entry.group
			var kind := 0 if group < Grove.HAZEL else (1 if group < Grove.MEADOW else 2)
			plants[kind] += 1
			_check(not poses.has(pose.origin), "overlapping LOD")
			poses[pose.origin] = [pose, group]
	var limit := 1400 if grove._meters <= Distance.DEFAULT_M else 1800
	_check(grove._patches.size() <= limit, "unbounded patch count")
	var indexed := 0
	for entries in grove._roots.values():
		indexed += entries.size()
	_check(indexed == poses.size(), "stale tile index")
	print("point=", Vector2(x, z), " patches=", grove._patches.size(), " layers=", layers,
		" trees/shrubs/herbs=", plants, " steps=", steps, " peak_us=", peak_us,
		" total_ms=", (Time.get_ticks_usec()-start)/1000)
	return poses


func _check_distance() -> void:
	var scene := Node3D.new()
	root.add_child(scene)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mesh.scale = Vector3(1, 2, 1)
	scene.add_child(mesh)
	var grove := Grove.new()
	scene.add_child(grove)
	var layer := MeshInstance3D.new()
	layer.mesh = mesh.mesh
	grove.add_child(layer)
	var setting := Distance.new()
	scene.add_child(setting)
	setting.bind(scene, [grove])
	setting.distance_changed.connect(grove.set_distance)
	_check(mesh.visibility_range_end == 1000 and layer.visibility_range_end == 0, "initial distance")
	var small := MeshInstance3D.new()
	scene.add_child(small)
	small.mesh = mesh.mesh
	await process_frame
	_check(small.visibility_range_end > 0 and small.visibility_range_end < 1000, "late mesh")
	_check(Distance.tree_range(1000, 6) > Distance.object_range(1000, 60), "tree bonus")
	_check(Distance.tree_range(1000, 13) > Distance.tree_range(1000, 6), "height bonus")
	_check(grove._local_lod(120) == Grove.NEAR and grove._local_lod(200) == Grove.TALL, "detail bands")
	_check(grove._local_lod(450) == Grove.SIMPLE, "full density")
	grove._last_eye = Vector3.ZERO
	for invalid in ["99", "3001", "-1", "NaN", "900.1"]:
		_check(not setting.command([invalid]).success and setting.meters == 1000, "invalid setting")
	_check(not setting.command(["500","600"]).success, "extra argument")
	_check(setting.command(["100"]).success and mesh.visibility_range_end == 100, "short distance")
	_check(grove._last_eye == Vector3.INF and grove._local_lod(200) == Grove.FRINGE, "stationary update")
	_check(setting.command(["3000"]).success and grove._local_lod(200) == Grove.NEAR, "long distance")
	_check(setting.command(["reset"]).success and mesh.visibility_range_end == 1000, "reset")
	scene.free()


func _check_treegen(grove: Grove) -> void:
	var models := {0:"spruce", 1:"pine", 2:"birch", 3:"oak", 4:"hazel", 5:"rose",
		6:"meadow", 7:"woodland", 8:"prairie"}
	var loaded := {}
	for patch in grove._patches.values():
		if patch.lod != Grove.NEAR:
			continue
		for layer in patch.layers:
			var mesh: Mesh = layer.multimesh.mesh
			var index := Grove.TEMPLATES.find(mesh)
			if not models.has(index) or loaded.has(index):
				continue
			loaded[index] = true
			_check(mesh.resource_name == models[index], "wrong plant species")
			_check(layer.material_override == null, "plant material overridden")
			var bounds := mesh.get_aabb()
			_check(bounds.position.y < 0.0 and bounds.end.y > 0.3, "unanchored plant")
			var woody := index < Grove.MEADOW
			_check(mesh.get_surface_count() == (2 if woody else 1), "plant surfaces")
			var triangles := 0
			for i in mesh.get_surface_count():
				triangles += mesh.surface_get_array_index_len(i) / 3
				var mat := mesh.surface_get_material(i) as StandardMaterial3D
				_check(mat != null and mat.vertex_color_use_as_albedo, "missing plant colors")
				if woody:
					_check(mat.albedo_texture != null and mat.albedo_texture.get_width() == 256, "plant texture")
					if i == 1:
						_check(mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, "leaf cutout")
			_check(triangles > 0 and triangles <= (8000 if woody else 800), "plant complexity")
			print(models[index], " triangles=", triangles, " bounds=", bounds)
	var stand: Mesh = Grove.TEMPLATES[Grove.STAND]
	var distant_material := stand.surface_get_material(0) as ShaderMaterial
	_check(stand.surface_get_array_len(0) == 24 and distant_material != null, "missing distant silhouettes")
	if distant_material:
		var atlas: Texture2D = distant_material.get_shader_parameter("atlas")
		_check(atlas != null and atlas.get_size() == Vector2(512, 768), "missing plant atlas")
	_check(loaded.size() == models.size(), "missing plant variants at the edge")


func _check_clearings() -> void:
	var builder := Grove.Builder.new()
	var open_patches := 0
	var dense_patches := 0
	var borders := 0
	var rim_grass := 0
	var rim_shrubs := 0
	var unwooded_rim := 0
	var interior_grass := 0
	var interior_shrubs := 0
	var interior := 0
	for x in range(-5, 5):
		for z in range(-7, -2):
			var trees := 0
			for i in Grove.SIDE * Grove.SIDE:
				var cell := Vector2i(x, z) * Grove.SIDE + Vector2i(i % Grove.SIDE, i / Grove.SIDE)
				var near := {}
				var mid := {}
				builder._cluster(cell, Grove.NEAR, near)
				builder._cluster(cell, Grove.MEDIUM, mid)
				var woody := {}
				var grass := 0
				var shrubs := 0
				for group in near:
					if group >= Grove.MEADOW:
						grass += near[group].size()
						continue
					for entry in near[group]:
						woody[entry.pose.origin] = [entry.pose, entry.group]
						shrubs += int(group >= Grove.HAZEL)
				var distant: Array = mid.get(Grove.STAND, [])
				_check(distant.size() == woody.size(), "missing medium silhouettes")
				for entry in distant:
					_check(woody.get(entry.pose.origin) == [entry.pose, entry.group], "species or root changed with LOD")
				trees += woody.size() - shrubs
				var center := Grove.CENTER + (Vector2(cell) + Vector2.ONE * 0.5) * Grove.STEP
				var cover := builder._cover(center)
				if cover > 0.35 and cover < 0.65:
					rim_grass += grass
					rim_shrubs += shrubs
					if woody.size() == shrubs and shrubs > 0 and grass > 0:
						unwooded_rim += 1
					borders += 1
				elif cover > 0.98:
					interior_grass += grass
					interior_shrubs += shrubs
					interior += 1
			open_patches += int(trees < 10)
			dense_patches += int(trees > 50)
	print("rim cells without trees, with grass and shrubs=", unwooded_rim)
	_check(unwooded_rim > 0 and rim_shrubs * interior > 1.5 * interior_shrubs * borders,
		"shrubs missing from forest margins")
	print("64m patches: clearings=", open_patches, " dense=", dense_patches, " edge cells=", borders)
	_check(open_patches > 0 and dense_patches > 0, "uniform forest")
	_check(borders > 0 and interior > 0 and rim_grass * interior > 1.5 * interior_grass * borders,
		"grass missing from forest margins")


func _run() -> void:
	_check_clearings()
	await _check_distance()
	var soil := Soil.new()
	var a := Grove.new()
	var b := Grove.new()
	root.add_child(a)
	root.add_child(b)
	a.bind(soil)
	a.bind(soil)
	b.bind(Soil.new())
	var rendered := DisplayServer.get_name() != "headless"
	var original := _visit(a, 65, 43)
	_check_treegen(a)
	var second := _visit(b, 65, 43)
	_check(original == second and original.size() > 2000, "client layout")
	var sides := [0, 0, 0, 0]
	var first := {}
	for entries in a._roots.values():
		for entry in entries:
			var pose: Transform3D = entry.pose
			if rendered:
				_check(pose.is_equal_approx(entry.batch.get_instance_transform(entry.index)), "upload")
				if entry.batch.use_custom_data:
					_check(entry.batch.get_instance_custom_data(entry.index).r == entry.group, "atlas row")
			var p: Vector3 = soil.map.inverse(pose.origin)
			_check(absf(p.y) < 0.001, "root above or below terrain")
			var delta := Vector2(p.x, p.z + 60.0)
			var axis := delta.abs().max_axis_index()
			var depth := absf(delta[axis]) - 80.0
			_check(depth > 3.4, "inside range")
			if depth < 50:
				_check(absf(delta.x) > 11.0 and absf(delta.y) > 7.0, "blocked lane")
				if pose.basis.y.length() > 5:
					sides[2 * axis + int(delta[axis] > 0)] += 1
					if first.is_empty() and entry.group < 4:
						first = entry
	_check(sides.min() > 0, "empty edge")
	_check(not first.is_empty(), "missing detailed trees")
	if first.is_empty():
		quit(1)
		return
	var mm: Vector3 = (first.pose.origin * 1000).round()
	var key := Soil.Pages.key_for(mm)
	var data := Soil.Pages.encode(key, [mm])
	_check(soil.receive({"mode":"cut", "revision":1, "chunk":[key.x,key.y,key.z],
		"data":Marshalls.raw_to_base64(data), "actor":"a", "removed":{}, "depth_mm":0}), "cut")
	_check(first.hidden, "floating tree")
	b.bind(soil)
	var tile := Soil.Field.tile_of(first.pose.origin)
	_check(b._roots[tile].any(func(e): return e.hidden and e.pose == first.pose), "late join")
	if rendered:
		_check(first.batch.get_instance_transform(first.index).basis.y.is_zero_approx(), "visible in hole")
	# Exit during a task, then re-enter without losing the last complete patch.
	b._plan(b._ground(Vector2(2400, -60)))
	b._advance(Grove.BUDGET_US)
	_check(not b._scheduled.is_empty(), "missing background jobs")
	root.remove_child(b)
	_check(not b.is_streaming(), "tasks survived exit")
	root.add_child(b)
	_check(_visit(b, 65, 43) == original, "changed layout after re-entry")
	b.free()
	# Reverse a fast flight and change the horizon with old tasks outstanding.
	for x in [600, 1200, 1800, 2400, 1200, 600]:
		a.set_distance(1600 if x == 1200 else 1000)
		a._plan(a._ground(Vector2(x, -60)) + Vector3.UP * 150)
		a._advance(Grove.BUDGET_US)
		_check(a._scheduled.size() <= 2 * Grove.BUILDERS * Grove.PATCHES_PER_TASK, "unbounded jobs")
	_check(_visit(a, 65, 43) == original, "obsolete jobs after fast flight")
	var remote := _visit(a, 2400, -60)
	_check(remote.size() > 2000 and not a._patches.has(Vector3i(1, 1, 1)), "remote forest")
	var near := [0, 0, 0]
	for patch in a._patches.values():
		for entry in patch.entries:
			if patch.lod == Grove.NEAR:
				near[int(entry.group >= 4) + int(entry.group >= 6)] += 1
			var p: Vector3 = soil.map.inverse(entry.pose.origin)
			_check(absf(p.y) < 0.001 and Vector2(p.x, p.z + 60).length() <= 3000, "terrain/radius")
	_check(near.min() > 0, "missing remote undergrowth")
	print("remote near=", near, " edge trees=", sides)
	_check(not _visit(a, 6500, -60).is_empty(), "extended forest horizon")
	_check(_visit(a, 7800, -60).is_empty() and a._roots.is_empty(), "unload")
	a.set_distance(Distance.MAX_M)
	var extended := _visit(a, 65, 43)
	_check(extended.size() > original.size(), "max setting")
	a.set_distance(Distance.MIN_M)
	_check(_visit(a, 65, 43).size() < original.size(), "minimum setting")
	a.set_distance(Distance.DEFAULT_M)
	_check(_visit(a, 65, 43) == original, "changed layout on return")
	_check(a._roots[tile].any(func(e): return e.hidden and e.pose == first.pose), "cut lost on return")
	for mode in ["begin", "end"]:
		_check(soil.receive({"mode":mode, "revision":2}), "reset")
	_check(a._roots[tile].all(func(e): return not e.hidden), "missing tree after reset")
	print("Earth grove failures=", failures)
	a.free()
	quit(int(failures > 0))
