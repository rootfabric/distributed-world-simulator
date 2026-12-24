extends "res://tests/research/surface_cave/seams.gd"
const Landscape = preload("res://scripts/research/surface_cave/landscape.gd")
const Land = Landscape.Land
var checks := 0


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failed = true
		printerr("FAILED ", label)


func metrics(field: Land) -> void:
	var lips := 0
	var depth := 0.0
	var relief := 0.0
	for j in range(28, 98):
		var i := roundi((field.channel[j] - Land.ORIGIN.x) / Land.STEP)
		var idx := j * Land.ROW + i
		depth = maxf(depth, field.incision[idx])
		relief = maxf(relief, minf(field.tops[idx-11], field.tops[idx+11]) - field.tops[idx])
	for j in range(42, 84):
		for i in range(20, 108):
			var above := false
			for y in range(8, Land.CELLS.y):
				var solid := field.values[Land.index(Vector3i(i,y,j))] < 0
				if above and solid:
					lips += 1
					break
				above = not solid
	print("seed=", field.noise.seed, " overhang_columns=", lips, " incision=", depth,
		" channel_relief=", relief, " blocks=", field.blocks.size(), " units=", field.initial_units)
	check(lips > 0 and depth > 1.0 and relief > 1.0, "volumetric lip and incised valley")
	check(field.blocks.size() > 10 and field.initial_units > field.blocks.size(), "physical fans")
	var heights := Array(field.tops)
	check(heights.min() > -8 and heights.max() < 12, "vertical bounds")


func _run() -> void:
	lab.terrain.free()
	lab.player.free()
	lab.lamp.free()
	lab.free()
	var scene := Landscape.new()
	lab = scene
	scene.save_folder = "res://artifacts/cave/land-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(scene.save_folder))
	root.add_child(scene)
	await physics_frame
	check(scene.active and scene.overview.current, "playable landscape")
	var field: Land = scene.terrain.field
	metrics(field)
	var first := Land.new()
	check(first.generate(scene.local_seed), "regenerate")
	check(first.values == field.values and first.blocks == field.blocks and first.cover == field.cover, "exact layout")
	var snapshot: Land = field.snapshot(true)
	check(snapshot.initial_units == first.initial_units and snapshot.cover == first.cover, "worker baseline")
	var wall := scene.get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(Vector3(10, 3, 12), Vector3(10, 3, -14), 1))
	check(not wall.is_empty(), "cliff collision")
	if not wall.is_empty():
		var cut := snapshot.edit(wall.position, wall.normal, wall.position + Vector3.BACK * 3, false)
		check(cut.get("materials", {}).has(Land.Materials.ROCK) and cut.has("support"), "undercut basalt")
		print("cliff=", wall.position, " basalt=", cut.get("materials", {}).get(Land.Materials.ROCK, 0))
	for number in [0, 42, 999999999]:
		var other := Land.new()
		check(other.generate(number) and other.values != first.values and other.blocks != first.blocks, "different seed")
		metrics(other)
	audit("landscape")
	for frame in 100:
		await physics_frame
	var moved := 0
	var contacts := 0
	for key in scene.terrain.bodies:
		var rock = scene.terrain.bodies[key]
		moved += int(rock.position.distance_to(first.blocks[key].pose.origin) > 0.01)
		contacts += int(rock.contacts > 0)
		check(rock.mass == first.blocks[key].mass and rock.position.y > -8, "rigid mass and support")
		check(rock.get_child(0).shape.points.size() >= 8, "fracture hull")
	print("moved=", moved, " contacts=", contacts)
	check(moved > 0 and contacts > 0, "gravity and contacts")
	var id: String = scene.terrain.bodies.keys()[0]
	var body = scene.terrain.bodies[id]
	var target := {"position": body.position, "normal": Vector3.UP, "collider": body}
	var result := scene.terrain.start_tool(target, body.position + Vector3.BACK * 2, false, false)
	check(result.has("changed") and field.stock == first.blocks[id].units and not field.blocks.has(id), "mine scree")
	var saved := Land.new()
	check(saved.generate(scene.local_seed) and saved.restore(scene.terrain.save_path) and not saved.blocks.has(id)
		and saved.stock == field.stock, "restore mined rock without terrain edits")
	var pos := Vector3(0, 0, 10)
	var hit := scene.get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 13, pos + Vector3.DOWN * 8, 1))
	check(not hit.is_empty(), "valley collision")
	if not hit.is_empty():
		var dig := scene.terrain.start_tool(hit, hit.position + Vector3.RIGHT * 2, false, false)
		check(dig.has("changed") and not field.changes.is_empty(), "dig ground")
		audit("dug")
	var units := field.stock
	scene.terrain.follow(Vector3(25, 0, 0))
	audit("moved")
	scene.terrain.follow(Vector3(-8, 0, 0))
	audit("returned")
	var original := scene.local_seed
	for number in [original + 1, original]:
		scene.request_seed(number)
		while scene.loader.is_started():
			await process_frame
		check(scene.local_seed == number and not scene.terrain.save_error, "switch")
		if number != original:
			check(scene.terrain.field.stock == 0, "independent slots")
	check(scene.terrain.field.values == first.values and scene.terrain.field.stock == units
		and not scene.terrain.field.blocks.has(id), "return to modified world")
	scene._view(false)
	for frame in 65:
		await physics_frame
	check(scene.eye.current and scene.player.is_on_floor(), "safe spawn on terrain")
	print("LANDSCAPE checks=", checks, " failed=", failed)
	scene.queue_free()
	await process_frame
	quit(1 if failed else 0)
