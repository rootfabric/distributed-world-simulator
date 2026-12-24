extends "res://tests/research/surface_cave/boundary.gd"
## Save only into a unique fixture. Never reset or read the player's slot.
var slot := "user://moving_test_%s_%s.bin" % [OS.get_process_id(), Time.get_ticks_usec()]


func start_lab() -> void:
	lab.storage_path = slot
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	check(lab.active and not lab.terrain.save_error, "lab ready")


func visit(p: Vector3) -> void:
	var begin := Time.get_ticks_usec()
	lab.terrain.follow(p)
	print("center=", lab.terrain.field.center, " active=", lab.terrain.field.cells.size(),
		" shift_ms=", (Time.get_ticks_usec() - begin) / 1000.0)
	await physics_frame
	await physics_frame
	check(lab.terrain.resident.size() == 64, "bounded window")
	check(not ground(p).is_empty(), "ground at " + str(p))


func tool(p: Vector3, fill := false) -> void:
	var feet := ground(p + Vector3.LEFT * 1.85)
	var target := ground(p)
	if feet.is_empty() or target.is_empty():
		check(false, "missing target")
		return
	lab.player.position = feet.position
	aim_at(target.position)
	var result := lab.use_tool(fill)
	check(result.has("changed") and not lab.terrain.save_error, "operation " + str(result))
	await physics_frame
	await physics_frame


func finish_job(where: Vector3) -> void:
	var deadline := Time.get_ticks_msec() + 15000
	while lab.terrain.pending and Time.get_ticks_msec() < deadline:
		await physics_frame
		lab.terrain.follow(where, true)
	check(lab.terrain.pending == null, "worker finished")
	await physics_frame


func _run() -> void:
	await start_lab()
	var near := Vector3(8, 0, 10)
	var far := Vector3(-72, 0, -40)
	var initial := ground(near)
	# Start preparing the east row, edit before publishing it, then check
	# that the stale snapshot cannot overwrite the player's excavation.
	var east := Vector3(18, 0, 10)
	lab.terrain.follow(east, true)
	check(lab.terrain.pending != null, "worker started")
	await tool(near)
	await finish_job(east)
	check(lab.terrain.window == Vector2i.ZERO and lab.terrain.field.revision == 1, "stale job discarded")
	lab.terrain.follow(east, true)
	await finish_job(east)
	check(lab.terrain.window.x == 1 and lab.terrain.field.revision == 1, "fresh job installed")
	var dug := ground(near)
	var field := lab.terrain.field
	var first := field.stock
	check(dug.position.y < initial.position.y - 0.4 and first > 0, "cut at start")
	check(field.cells.size() > 0 and field.cells.size() < 500, "only local cells refined")
	var subgrid := 0
	for q in field.changes:
		if (q.x | q.y | q.z) & 1:
			subgrid += 1
	check(subgrid > 0 and balance() == 0, "quarter metre samples and conservation")
	print("opening y=", initial.position.y, " -> ", dug.position.y, " subgrid=", subgrid, " stock=", first)
	await visit(Vector3(34, 0, 10))
	audit("shifted")
	await visit(far)
	check(field.cells.is_empty() and ground(near).is_empty() and first == field.stock, "old region evicted")
	await tool(far)
	var deep := ground(far)
	check(field.stock > first, "second excavation")
	audit("negative coordinates")
	await tool(far, true)
	var filled := ground(far)
	check(filled.position.y > deep.position.y + 0.1, "deposit after travel")
	var expected := field.changes.duplicate()
	var stock := field.stock
	await visit(near)
	check(ground(far).is_empty() and absf(ground(near).position.y - dug.position.y) < 0.001, "return after eviction")
	check(field.changes == expected and stock == field.stock and balance() == 0, "no payment for streaming")
	audit("returned")
	root.remove_child(lab)
	lab.free()
	lab = Lab.new()
	await start_lab()
	field = lab.terrain.field
	check(field.revision == 3 and field.changes == expected and field.stock == stock, "reloaded exact state")
	check(absf(ground(near).position.y - dug.position.y) < 0.001, "reloaded near collision")
	await visit(far)
	check(absf(ground(far).position.y - filled.position.y) < 0.001, "reloaded far collision")
	check(balance() == 0, "reloaded balance")
	print("reload revision=", field.revision, " stock=", stock, " overrides=", expected.size())
	check(Lab.Field.Store.write(slot, field.noise.seed, 0, 0, {}), "write fresh slot")
	check(field.restore(slot) and field.stock == 0 and field.changes.is_empty(), "fresh slot")
	var corrupt := FileAccess.open(slot, FileAccess.WRITE)
	corrupt.store_32(0)
	corrupt.close()
	check(not field.restore(slot), "reject truncated save")
	DirAccess.remove_absolute(slot)
	if not failed:
		print("CAVE_MOVING_PASS")
	quit(1 if failed else 0)
