extends SceneTree

const Snapshot = preload("res://scripts/construction/contracts/construct_snapshot.gd")
const Part = preload("res://scripts/construction/contracts/construction_part_record.gd")
const Bond = preload("res://scripts/construction/contracts/construction_bond_record.gd")
const Batch = preload("res://scripts/simulation/matter/contracts/matter_material_batch.gd")
const Composition = preload("res://scripts/simulation/matter/contracts/matter_composition.gd")
const LoadCase = preload("res://scripts/construction/structural/construction_structural_load_case.gd")
const Structural = preload("res://scripts/construction/structural/construction_structural_compiler.gd")
const Physics = preload("res://scripts/research/fabric_bake0/fabric_physics_r2_compiler_v1.gd")
const Mechanics = preload("res://scripts/research/fabric_bake0/fabric_composition_r3_general_mechanics_v1.gd")
const CROSSHEAD := "part/ties/crosshead"
const G := 9.81


func _initialize() -> void:
	# A script error must never produce a successful run.
	quit(1)
	var batch := Batch.create({
		"batch_id": "batch/ties", "container_id": "container/ties",
		"source_body_id": "body/ties", "source_operation_id": "operation/ties",
		"total_mass_kg": 3.0, "bulk_volume_m3": 3.0 / 7850.0,
		"composition": Composition.create([{"material_id": "material/steel", "mass_fraction": 1.0}]),
		"temperature_k": 293.15,
	})
	var runs := []
	for areas in [[100, 100], [100, 300], [300, 100]]:
		for swapped in [false, true]:
			var data := _fixture(areas, swapped)
			var before := data.duplicate(true)
			var samples := []
			for external in [0.0, 1000.0, 1000.0 - G]:
				var result := _measure(data, batch, external)
				if not result.get("success", false):
					printerr("MEASUREMENT_FAILED ", result)
					return
				samples.append(result.details)
			if data != before:
				printerr("SNAPSHOT_CHANGED")
				return
			runs.append({"swapped": swapped, "areas_mm2": areas, "input": data, "samples": samples})
	var rejected := _falsifiers(batch)
	if rejected.is_empty() or not Batch.validate(batch).success:
		return
	var report := {"batch": batch, "runs": runs, "rejected": rejected}
	var file := FileAccess.open("res://artifacts/ties/observed.json", FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(report, "  ", true, true) + "\n")
	file.close()
	print("TWO_TIES_MEASURED")
	quit(0)


func _fixture(areas: Array, swapped: bool, anchored := true) -> Dictionary:
	var parts := [Part.create(CROSSHEAD, "item/ties-crosshead", "BEAM", "member", 1.0,
		[0.0, 0.0, 0.0], {"physics_r2_anchor": false})]
	var bonds := []
	var supports := []
	var ids := []
	# Two distinct supports projected onto the same axis. The guided crosshead
	# has one displacement. The strength belongs to the physical end, not its ID.
	for i in range(2):
		var suffix := str(1 - i if swapped else i)
		var support := "part/ties/" + suffix
		var id := "bond/ties/" + suffix
		supports.append(support)
		ids.append(id)
		parts.append(Part.create(support, "item/ties-" + suffix, "BEAM", "anchor", 1.0,
			[0.0, 1.0, 0.0], {"physics_r2_anchor": anchored}))
		bonds.append(Bond.create(id, support, CROSSHEAD, "AXIAL_SPRING",
			2000.0 if i == 0 else 650.0, "INTACT",
			{"area_m2": areas[i] / 1.0e6, "damping_ns_per_m": 0.0}))
	return {"snapshot": Snapshot.create("construct/ties", "item/ties-root", 0,
		"OPERATIONAL", parts, bonds, {}), "supports": supports, "ids": ids}


func _measure(data: Dictionary, batch: Dictionary, external: float) -> Dictionary:
	var snapshot: Dictionary = data.snapshot
	var load_case := LoadCase.create("load-case/ties", snapshot.construct_id,
		snapshot.checksum, G, data.supports, {CROSSHEAD: external})
	var baseline := Structural.compile(snapshot, load_case)
	if not baseline.success:
		return baseline
	var profile: Dictionary = baseline.details.profile
	var path_loads := {}
	for state in profile.bond_states:
		path_loads[state.bond_id] = state.load_n
	var compiled := Physics.compile_mechanical(snapshot, batch)
	if not compiled.success:
		return compiled
	var model: Dictionary = compiled.details.model
	var response := Mechanics.solve_mechanical_static(model, CROSSHEAD)
	if not response.success:
		return response
	var applied: float = load_case.external_part_loads_n[CROSSHEAD]
	for node in model.nodes:
		if node.node_id == CROSSHEAD:
			applied += node.mass_kg * load_case.gravity_m_s2
	var u: float = response.details.displacement_per_newton[CROSSHEAD] * applied
	var energy := 0.0
	var loads := []
	var decisions := []
	var construction := []
	for id in data.ids:
		var element := Physics.element_by_id(model, id)
		var force: float = element.stiffness_n_per_m * u
		var guard := Physics.evaluate_guard(element, force, 0.9)
		if not guard.success or guard.details.damage_committed:
			return guard if not guard.success else {}
		var local := Physics.mechanical_static_response(model, id, force)
		if not local.success:
			return local
		energy += local.details.stored_energy_j
		loads.append(force)
		decisions.append(guard.details.decision)
		construction.append(path_loads[id])
	return {"success": true, "details": {
		"external_n": external, "applied_n": applied, "gravity_m_s2": G,
		"construction_n": construction, "construction_state": profile.structural_state,
		"reaction_n": profile.total_support_reaction_n, "fabric_n": loads,
		"displacement_m": u, "energy_j": energy, "decisions": decisions,
	}}


func _falsifiers(batch: Dictionary) -> Dictionary:
	var bad_area := Physics.compile_mechanical(_fixture([100, 0], false).snapshot, batch)
	var free := Physics.compile_mechanical(_fixture([100, 100], false, false).snapshot, batch)
	if not free.success:
		printerr(free)
		return {}
	var singular := Mechanics.solve_mechanical_static(free.details.model, CROSSHEAD)
	var tampered: Dictionary = _fixture([100, 100], false).snapshot
	tampered.checksum = "0".repeat(64)
	var invalid := Physics.compile_mechanical(tampered, batch)
	if bad_area.success or singular.success or invalid.success:
		printerr("EXPECTED_REJECTION ", bad_area, singular, invalid)
		return {}
	return {"area": bad_area.error_code, "unanchored": singular.error_code,
		"checksum": invalid.error_code}
