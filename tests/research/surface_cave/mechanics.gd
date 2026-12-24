extends "res://tests/research/surface_cave/boundary.gd"
const Field = Lab.Field
const M = Field.Materials
var slot := "user://mechanics_%s_%s.bin" % [OS.get_process_id(), Time.get_ticks_usec()]


func ray(a: Vector3, b: Vector3) -> Dictionary:
	return lab.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, 1))


func work(field: Field) -> void:
	var profiles := field.profiles
	var soft := M.excavation({M.SNOW: 64}, Field.CELL_VOLUME, profiles)
	var earth := M.excavation({M.SOIL: 64}, Field.CELL_VOLUME, profiles)
	var hard := M.excavation({M.ROCK: 64}, Field.CELL_VOLUME, profiles)
	check(hard.hardness_pa == 7e9 and hard.consumed_energy_j == 2900 * 450000.0, "Matter basalt")
	check(soft.duration_s < earth.duration_s and earth.duration_s < hard.duration_s, "digging order")
	var changed := profiles.duplicate(true)
	changed[M.ROCK].hardness_pa /= 4.0
	var weaker := M.excavation({M.ROCK: 64}, Field.CELL_VOLUME, changed)
	check(weaker.duration_s < hard.duration_s and weaker.consumed_energy_j == hard.consumed_energy_j,
		"hardness independently reduces throughput")
	var mixed := M.excavation({M.ROCK: 32, M.SNOW: 32}, Field.CELL_VOLUME, profiles)
	check(mixed.consumed_energy_j == (hard.consumed_energy_j + soft.consumed_energy_j) * 0.5,
		"mass weighted work")
	print("one cubic metre seconds snow=", soft.duration_s, " soil=", earth.duration_s,
		" basalt=", hard.duration_s, " weaker_basalt=", weaker.duration_s)


func _run() -> void:
	lab.storage_path = slot
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	var terrain := lab.terrain
	var field := terrain.field
	work(field)
	var start := Vector3(0, 0, -7.5)
	var ceiling := ray(start, start + Vector3.UP * 6)
	var feet := Vector3(2.8, -1.9, -7.5)
	var wall := ray(start, start + Vector3.RIGHT * 6)
	if ceiling.is_empty() or wall.is_empty():
		printerr("missing fixture surface")
		quit(1)
		return
	# Simulate a completed background calculation with the work clock paused.
	var miner := start - Vector3.UP * 1.55
	terrain.start_tool(wall, miner, false, true)
	while terrain.tool_worker.is_alive():
		await physics_frame
	check(terrain.finish_tool(miner, true, 0.0).is_empty() and field.stock == 0 and
		not FileAccess.file_exists(slot), "no early reward or save")
	var result := {}
	for tick in 400:
		result = terrain.finish_tool(miner, true, 1.0 / 60)
		if not result.is_empty():
			check(result.has("mining") and (tick + 1) / 60.0 >= result.mining.duration_s - 1e-8,
				"paid before publication")
			break
	check(result.has("changed") and balance() == 0, "timed excavation")
	var snow := ground(Vector3(-4, 0, 10))
	var mined := terrain.start_tool(snow, snow.position + Vector3.RIGHT * 3, false, false)
	check(mined.get("materials", {}).has(M.SNOW), "mine snow")
	var before := field.inventory.duplicate()
	var revision := field.revision
	var low: Field = field.snapshot(true)
	var zero: Field = field.snapshot(true)
	var asteroid: Field = field.snapshot(true)
	low.gravity = field.gravity / 4.0
	zero.gravity = 0
	asteroid.gravity = 0.001
	var weak := asteroid.edit(ceiling.position, ceiling.normal, feet, true, PackedVector3Array(), M.SNOW)
	check(weak.motion.duration_s == 0.0 and asteroid.blocks.size() == weak.changed, "nonblocking asteroid grains")
	var lunar := low.edit(ceiling.position, ceiling.normal, feet, true, PackedVector3Array(), M.SNOW)
	var floating := zero.edit(ceiling.position, ceiling.normal, feet, true, PackedVector3Array(), M.SNOW)
	check(floating.motion.paths.is_empty() and floating.motion.potential_loss_j == 0, "zero gravity")
	var under := Vector3(0, -1.9, -7.5)
	var blocked := terrain.start_tool(ceiling, under, true, false, M.SNOW)
	check(blocked.has("error") and field.revision == revision and field.inventory == before,
		"player cannot hold up a floating pile")
	terrain.start_tool(ceiling, feet, true, true, M.SNOW)
	while terrain.tool_worker.is_alive():
		await physics_frame
	terrain.finish_tool(feet, true, 0.01)
	check(terrain.grains != null and field.inventory == before, "falling preview has no second ownership")
	terrain.cancel_tool()
	check(terrain.grains == null and field.revision == revision and not FileAccess.file_exists(slot + ".tmp")
		and Field.Store.read(slot, field.noise.seed).revision == revision, "cancelled avalanche")
	var put := terrain.start_tool(ceiling, feet, true, false, M.SNOW)
	var motion: Dictionary = put.motion
	check(motion.paths.size() == put.changed and motion.duration_s > 0.5, "snow leaves ceiling")
	check(low.placed == field.placed and low.changes == field.changes and
		is_equal_approx(lunar.motion.duration_s, motion.duration_s * 2) and
		is_equal_approx(lunar.motion.potential_loss_j * 4, motion.potential_loss_j), "gravity scaling")
	check(field.placed.size() == put.changed and field.inventory.get(M.SNOW, 0) + put.changed ==
		before[M.SNOW] and balance() == 0, "placed once")
	var energy := 0.0
	var slid := 0
	for path in motion.paths:
		var a: Vector3 = path.points[0]
		var b: Vector3 = path.points[-1]
		energy += (a.y - b.y) * field.gravity * 300.0 / 64
		if a.x != b.x or a.z != b.z:
			slid += 1
		check(b.y < 0 and not Field.near_player(b, feet), "floor and player exclusion")
	check(slid > 0 and is_equal_approx(energy, motion.potential_loss_j), "sliding and potential")
	for q in field.placed:
		check(field.fine_value(q) < 0 and field.fine_value(q + Vector3i.DOWN) < 0, "supported")
	print("fall count=", put.changed, " slide=", slid, " potential_j=", energy,
		" earth_s=", motion.duration_s, " quarter_g_s=", lunar.motion.duration_s)
	var readback: Field = field.snapshot()
	readback.set_center(Vector3(80, 0, 0))
	check(readback.restore(slot), "reload")
	readback.set_center(Vector3.ZERO)
	check(field.changes == readback.changes and field.placed == readback.placed and
		field.inventory == readback.inventory and field.nodes == readback.nodes, "stable landed pile")
	await physics_frame
	await physics_frame
	audit("landed")
	# Cut into the base of the landed pile. The falling remainder belongs
	# to terrain throughout and must not be credited as mined snow.
	var previous := field.placed.size()
	var take := terrain.start_tool({"position": Vector3(0, -1.95, -7.5), "normal": Vector3.UP},
		feet, false, false)
	check(take.has("changed") and not take.motion.paths.is_empty(), "undercut wakes the pile")
	if take.has("changed"):
		check(field.placed.size() + take.materials.get(M.SNOW, 0) == previous and balance() == 0,
			"only extracted snow credited")
		for site in field.placed:
			check(field.fine_value(site) < 0 and field.fine_value(site + Vector3i.DOWN) < 0,
				"undercut pile settled")
		print("undercut slide=", take.motion.paths.size(), " remaining=", field.placed.size())
		await physics_frame
		await physics_frame
		audit("undercut")
	DirAccess.remove_absolute(slot)
	if not failed:
		print("CAVE_MECHANICS_PASS")
	quit(1 if failed else 0)
