extends RefCounted
## Test structures are inputs, independent of the solver.
const Part = preload("res://scripts/construction/contracts/construction_part_record.gd")
const Bond = preload("res://scripts/construction/contracts/construction_bond_record.gd")
const Snapshot = preload("res://scripts/construction/contracts/construct_snapshot.gd")
const Batch = preload("res://scripts/simulation/matter/contracts/matter_material_batch.gd")
const Composition = preload("res://scripts/simulation/matter/contracts/matter_composition.gd")

var parts := []
var bonds := []
var deck := []


func joint(name: String, x: float, y: float, support := "FREE", kg := 1.0) -> String:
	var id := "part/" + name
	parts.append(Part.create(id, "item/" + name, "BEAM", "joint", kg,
		[x, y, 0.0], {"support": support, "physics_r2_anchor": support == "PIN"}))
	return id


func link(name: String, a: String, b: String, area := 100.0, capacity := 20000.0) -> void:
	bonds.append(Bond.create("bond/" + name, a, b, "AXIAL_SPRING", capacity, "INTACT",
		{"area_m2": area * 1.0e-6, "damping_ns_per_m": 0.0}))


func build() -> Dictionary:
	var kg := 0.0
	for part in parts:
		kg += part.mass_kg
	var batch := Batch.create({"batch_id": "batch/steel", "container_id": "container/steel",
		"source_body_id": "body/earth", "source_operation_id": "operation/assemble",
		"total_mass_kg": kg, "bulk_volume_m3": kg / 7850.0,
		"composition": Composition.create([{"material_id": "material/steel", "mass_fraction": 1.0}]),
		"temperature_k": 293.15})
	var snapshot := Snapshot.create("construct/truss", "item/truss", 0, "OPERATIONAL", parts, bonds, {})
	return {"snapshot": snapshot, "batch": batch, "deck": deck.duplicate()}


static func triangle(height := 1.5, width := 4.0) -> Dictionary:
	var f = new()
	var left: String = f.joint("left", 0, 0, "PIN")
	var right: String = f.joint("right", width, 0, "ROLLER")
	var top: String = f.joint("top", width / 2, height)
	f.link("left", left, top)
	f.link("right", right, top)
	f.link("bottom", left, right)
	f.deck = [top]
	return f.build()


# One of two identical side trusses. Deck shares centered load equally.
static func bridge(count := 8, height := 2.0, redundant := true, capacity := 950.0, pier_spacing := 0) -> Dictionary:
	var f = new()
	var low := ""
	for i in count + 1:
		var end := "PIN" if i == 0 else ("ROLLER" if i == count else "FREE")
		if i > 0 and pier_spacing > 0 and i % pier_spacing == 0:
			end = "ROLLER"
		var upper: String = f.joint("deck%03d" % i, 2.0 * i, 0, end, 8.0)
		var lower: String = f.joint("base%03d" % i, 2.0 * i, -height)
		f.link("post%03d" % i, upper, lower)
		if i > 0:
			var previous: String = f.deck.back()
			f.link("road%03d" % i, previous, upper, 250.0)
			f.link("bottom%03d" % i, low, lower, 200.0)
			f.link("up%03d" % i, low, upper, 100.0, capacity)
			if redundant:
				f.link("down%03d" % i, previous, lower, 100.0, capacity)
		f.deck.append(upper)
		low = lower
	return f.build()


static func vertical_load(deck_ids: Array, x: float, kg: float, g: float) -> Dictionary:
	var panel := clampi(floori(x / 2.0), 0, deck_ids.size() - 2)
	var fraction := x / 2.0 - panel
	var half := -0.5 * kg * g
	return {deck_ids[panel]: Vector2(0, half * (1.0 - fraction)),
		deck_ids[panel + 1]: Vector2(0, half * fraction)}
