extends "res://tests/research/surface_cave/boundary.gd"
const F = Lab.Field
const M = F.Materials
const G = Lab.Terrain.Gallery
var slot := "user://cave-roof-%s.bin" % OS.get_process_id()
var original: F


func check_balance(field: F) -> void:
	var counts := field.inventory.duplicate()
	for b in field.blocks.values():
		counts[b.id] = counts.get(b.id, 0) + b.units
	var keys := field.changes.duplicate()
	keys.merge(original.changes)
	for q in keys:
		if original.fine_value(q) < 0:
			var id := original.material_at(q)
			counts[id] = counts.get(id, 0) - original.packing.get(q, 1)
		if field.fine_value(q) < 0:
			var id := field.material_at(q)
			counts[id] = counts.get(id, 0) + field.packing.get(q, 1)
	for id in counts:
		check(counts[id] == 0, "mass by material " + id + " " + str(counts[id]))
	for q in field.placed:
		check(field.changes.get(q, 0.0) < 0, "solid override")
	for q in field.packing:
		check(field.placed.has(q), "packed site")


func mechanics() -> void:
	var strong := F.Support.solve(1000, 9.8, 0.25, {160000: 1})
	var weak := F.Support.solve(1000, 9.8, 0.25, {80000: 1})
	var wide := F.Support.solve(1000, 9.8, 0.25, {80000: 2})
	var cascade := F.Support.solve(1100, 10, 0.25, {10000: 1, 160000: 1})
	check(strong.success and not strong.broken and is_equal_approx(strong.risk, 0.98), "strong tie")
	check(weak.broken and not wide.broken, "strength and contact area")
	check(cascade.compiled == 2 and cascade.broken, "redistribution after weak link breaks")
	check(not F.Support.solve(1000, 0, 0.25, {}).broken, "weightless unsupported")
	print("R3 ratio=", strong.risk, " weak=", weak.broken, " wide=", wide.broken,
		" recompilations=", cascade.compiled - 1)


func _run() -> void:
	mechanics()
	lab.gallery = true
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	var terrain := lab.terrain
	var field := terrain.field
	original = field.snapshot(true)
	var origin := G.CENTER
	var intact := F.Support.new().compile_edit(field, {origin + Vector3i(3, 9, 0): null})
	print("intact sections=", intact.sections, " ratio=", intact.risk, " compiled=", intact.compiled)
	check(intact.compiled > 0 and intact.failed.is_empty() and not intact.deferred, "pillar supports roof")
	var pillar := {"position": Vector3(0, 1.2, 0.375), "normal": Vector3.BACK}
	var low: F = field.snapshot(true)
	low.gravity = 0.1
	var partial := low.edit(pillar.position, pillar.normal, G.START, false)
	check(partial.support.compiled > 0 and partial.support.failed.is_empty(), "same cut low gravity")
	terrain.start_tool(pillar, G.START, false, true)
	while terrain.tool_worker.is_alive():
		await physics_frame
	terrain.finish_tool(G.START, true, 0.5)
	check(terrain.tool != null and terrain.tool.field.blocks.size() > 1 and terrain.bodies.is_empty()
		and field.stock == 0, "staged blocks before commit")
	terrain.cancel_tool()
	check(terrain.preview == null and terrain.grains == null and field.changes == original.changes
		and field.revision == 0, "cancel preview")
	for part in terrain.tiles.values():
		check(part.visible, "restored visibility")
	var action := terrain.start_tool(pillar, G.START, false, false)
	if not action.has("support"):
		printerr("FAILED collapse ", action)
		quit(1)
		return
	var response: Dictionary = action.support
	print("cut=", action.changed, " collapsed=", response.failed.size(), " kg=", response.mass_kg,
		" ratio=", response.risk, " contacts=", response.links, " moved=", action.motion.paths.size())
	check(response.compiled > 0 and response.risk > 1 and response.failed.size() > 150, "failure from load")
	check(response.mass_kg == M.mass_kg(M.ROCK, response.failed.size(), F.CELL_VOLUME), "mass of failed slab")
	check(field.stock == action.changed and field.blocks.size() > 1 and terrain.bodies.size() == field.blocks.size(), "no reward from fall")
	check(field.fine_value(origin + Vector3i(0, 11, 0)) > 0, "opening")
	check_balance(field)
	await physics_frame
	await physics_frame
	audit("collapsed")
	var target := Vector3(-1.875, 0.825, 1.875)
	var rev := field.revision
	var stock := field.stock
	check(F.Ram.apply(field, target, G.START, 1000.0).has("error") and field.revision == rev, "yield pressure")
	var hit := {"position": target, "normal": Vector3.UP}
	var ram := terrain.start_tool(hit, G.START, false, false, "", true)
	if not ram.has("compaction"):
		printerr("FAILED compact ", ram)
		quit(1)
		return
	var c: Dictionary = ram.compaction
	check(c.work_j == c.volume_loss_m3 * c.pressure_pa and c.work_j <= F.Ram.BUDGET_J, "mechanical work")
	check(field.stock == stock and field.packing.size() > 0, "no reward from settlement")
	check_balance(field)
	print("stroke=", c.volume_loss_m3, " mass=", c.mass_kg, " J=", c.work_j, " packed=", field.packing.size())
	await physics_frame
	await physics_frame
	audit("compacted")
	check(field.save(slot), "save")
	var restored: F = original.snapshot(true)
	restored.set_center(Vector3(-80, 0, 0))
	check(restored.restore(slot), "reload")
	restored.set_center(Vector3.ZERO)
	check(restored.blocks == field.blocks and restored.packing == field.packing and restored.placed == field.placed and
		restored.changes == field.changes and restored.inventory == field.inventory, "persist compact and fall")
	var dig := restored.edit(target, Vector3.UP, G.START, false)
	check(dig.has("changed") and dig.batch.bulk_volume_m3 > dig.changed * F.CELL_VOLUME,
		"re-excavation loosens packed mass")
	check_balance(restored)
	var natural := F.new()
	check(natural.generate(), "ordinary cave")
	var real := natural.edit(Vector3(0, 3, -7.5), Vector3.DOWN, Vector3(2, -1.8, -7.5), false)
	check(real.has("support") and real.support.get("reduced", false) and real.support.compiled > 0
		and not real.support.deferred, "large cave local response")
	if real.has("support"):
		print("ordinary roof ratio=", real.support.risk, " compiled=", real.support.compiled)
	var data := F.Store.read(slot, field.noise.seed)
	data.format = F.Store.SUPPORT
	var old := FileAccess.open(slot, FileAccess.WRITE)
	old.store_var(data)
	old.close()
	check(restored.restore(slot) and restored.packing == field.packing and restored.blocks.is_empty()
		and restored.cracks.is_empty(), "read v3 packing")
	data.format = F.Store.FORMAT
	data.packing[field.packing.keys()[0]] = 9
	var file := FileAccess.open(slot, FileAccess.WRITE)
	file.store_var(data)
	file.close()
	check(not restored.restore(slot), "reject malformed multiplicity")
	data.erase("packing")
	data.format = F.Store.PREVIOUS
	file = FileAccess.open(slot, FileAccess.WRITE)
	file.store_var(data)
	file.close()
	check(restored.restore(slot) and restored.packing.is_empty(), "read v2")
	DirAccess.remove_absolute(slot)
	if not failed:
		print("CAVE_SUPPORT_PASS")
	quit(1 if failed else 0)
