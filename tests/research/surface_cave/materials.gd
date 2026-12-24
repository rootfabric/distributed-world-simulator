extends SceneTree
const Lab = preload("res://scripts/research/surface_cave/expedition.gd")
const Field = Lab.Field
const M = Field.Materials
var lab := Lab.new()
var virgin := Field.new()
var failed := false
var slot := "user://cave-material-test-%d.bin" % OS.get_process_id()


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, message: String) -> void:
	if not ok:
		printerr("FAILED ", message)
		failed = true


func audit(field: Field) -> void:
	# Reconstruct the net transfer for each material independently of edit order.
	var net := field.inventory.duplicate()
	var count := 0
	for id in net:
		count += net[id]
	check(count == field.stock, "unit balance")
	for q in field.changes:
		if virgin.original(q) < 0.0:
			var id := virgin.material_at(q)
			net[id] = net.get(id, 0) - 1
		if field.changes[q] < 0.0:
			var id := field.material_at(q)
			net[id] = net.get(id, 0) + 1
	for id in net:
		check(net[id] == 0, "material balance " + id)
	check(M.total_kg(net, Field.CELL_VOLUME) == 0.0, "mass balance")


func transfer(target: Dictionary, feet: Vector3, fill := false, selected := "") -> Dictionary:
	var field := lab.terrain.field
	var before := M.total_kg(field.inventory, Field.CELL_VOLUME)
	var result := lab.terrain.start_tool(target, feet, fill, false, selected)
	if result.has("error"):
		check(false, result.error)
		return {}
	var batch: Dictionary = result.batch
	check(M.Batch.validate(batch).success, "Matter contract")
	check(batch.bulk_volume_m3 == result.changed / 64.0, "volume")
	check(M.total_kg(field.inventory, Field.CELL_VOLUME) == before +
		(-1 if fill else 1) * batch.total_mass_kg, "mass delta")
	for component in batch.composition.components:
		var id: String = component.material_id
		check(is_equal_approx(component.mass_fraction * batch.total_mass_kg,
			result.materials[id] / 64.0 * M.TYPES[id].density_kg_m3), "mass fraction")
	lab.last_fill = fill
	lab._report(result)
	lab._update_hud(0.01)
	for id in result.materials:
		check(lab.hint.text.contains(M.TYPES[id].label) and lab.hint.text.contains(
			lab._quantity(id, result.materials[id])), "HUD breakdown " + id)
	audit(field)
	return result.materials


func _run() -> void:
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	if not lab.active or not virgin.generate():
		quit(1)
		return
	var field := lab.terrain.field
	var space := lab.get_world_3d().direct_space_state
	check(M.mass_kg(M.SNOW, 64, Field.CELL_VOLUME) == 300.0, "one cubic metre snow")
	check(M.mass_kg(M.ROCK, 64, Field.CELL_VOLUME) == 2900.0, "one cubic metre stone")
	var mixed := false
	for sample in [
		[Vector3(-4, 3, 10), Vector3.DOWN, M.SNOW],
		[Vector3(0, 3, 10), Vector3.DOWN, M.SOIL],
		[Vector3(0, 0.9, 2), Vector3.LEFT, M.COAL],
		[Vector3(0, 0.9, 2), Vector3.RIGHT, M.IRON],
		[Vector3(0, 0.4, -1.5), Vector3.RIGHT, M.GOLD],
		[Vector3(0, 0.4, -1.5), Vector3.LEFT, M.SILVER],
	]:
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(sample[0],
			sample[0] + sample[1] * Field.REACH, 1))
		if hit.is_empty():
			check(false, "missing surface " + sample[2])
			continue
		var delta := transfer(hit, sample[0] - Vector3.UP * 1.55)
		check(delta.has(sample[2]), "accessible " + sample[2])
		mixed = mixed or delta.size() > 1
	var kinds := field.inventory.size()
	check(mixed and kinds == M.TYPES.size(), "all materials and mixed cuts")
	var top := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(5, 4, 10), Vector3(5, -4, 10), 1))
	var feet: Vector3 = top.position + Vector3.RIGHT * 3
	var amount: int = field.inventory.get(M.GOLD, 0)
	var deposit := transfer(top, feet, true, M.GOLD)
	check(deposit.size() == 1 and deposit.get(M.GOLD, 0) == amount and amount > 0, "limited selected supply")
	check(lab.terrain.start_tool(top, feet, true, false, M.GOLD).has("error"), "no automatic substitution")
	var copy: Field = field.snapshot()
	copy.set_center(Vector3(80, 0, 0))
	copy.set_center(Vector3.ZERO)
	check(copy.save(slot), "write")
	var restored: Field = virgin.snapshot()
	check(restored.restore(slot) and restored.inventory == field.inventory and
		restored.placed == field.placed and restored.changes == field.changes, "reload")
	lab.terrain.field = restored
	var cut := {"position": top.position + top.normal * 0.36, "normal": top.normal}
	var recovered := transfer(cut, feet)
	check(recovered.get(M.GOLD, 0) == amount, "recover placed gold after reload")
	for i in 4:
		transfer(top, feet, true)
		transfer(cut, feet)
	check(field.inventory == copy.inventory and field.placed == copy.placed, "isolated snapshots")
	var state := Field.Store.read(slot, field.noise.seed)
	state.inventory["matter/unknown"] = 1
	write_raw(state)
	check(not restored.restore(slot), "reject invalid inventory")
	state.erase("inventory")
	state.erase("placed")
	state.format = Field.Store.LEGACY
	write_raw(state)
	check(restored.restore(slot) and restored.inventory == {M.ROCK: state.stock}
		and state.changes == restored.changes, "legacy stock and geometry")
	DirAccess.remove_absolute(slot)
	if not failed:
		print("CAVE_MATERIALS_PASS kinds=", kinds, " recovered_gold=", amount)
	quit(1 if failed else 0)


func write_raw(state: Dictionary) -> void:
	var file := FileAccess.open(slot, FileAccess.WRITE)
	file.store_var(state, false)
	file.close()
