extends SceneTree
## A single P7 patch below the centre pier. Banks are external rigid fixtures.
const Bubble = preload("res://scripts/world/matter/lunar_matter_bubble.gd")
const F = preload("res://scripts/research/fabric_bridge/structures.gd")
const Truss = preload("res://scripts/research/fabric_bridge/truss.gd")
const G := 9.81
const FOOT := Vector3(1.0, -0.5, 1.0)
const SIDE := Vector3(-2.0, -0.5, 1.0)
const EPS := 1.0e-6
var patch := Bubble.new()
var failures := 0


func check(ok: bool, label: String) -> bool:
	if not ok:
		printerr("FAILED ", label)
		failures += 1
	return ok


# This binary fixture only covers all-solid or all-empty contact.
# Mixed support needs a bearing law. Missing data must never imply a cavity.
func probe(center: Vector3) -> Dictionary:
	var solid := 0
	for x in [-0.5, 0.0, 0.5]:
		for z in [-0.5, 0.0, 0.5]:
			var p := patch.anchor_body_fixed_m() + center + Vector3(x, 0, z)
			var sample := patch.sample_body_fixed(p)
			var distance := float(sample.get("signed_distance_m", INF))
			if not is_finite(distance) or absf(distance) <= EPS:
				return {}
			if distance < 0.0:
				solid += 1
	if solid != 0 and solid != 9:
		return {}
	return {"solid": solid, "hash": patch.snapshot_store().content_hash()}


func cut(id: String, center: Vector3, tick: int) -> bool:
	var p := patch.anchor_body_fixed_m() + center
	var request := patch.create_excavation_request("operation/bridge/" + id,
		"player/operator", "item/tool/auger", p + Vector3.UP * 0.75,
		p + Vector3.DOWN * 0.5, 0.95, 1.0e9, tick)
	if not check(not request.is_empty(), id + " request"):
		return false
	var result := patch.execute(request)
	if not check(result.get("status") == "COMMITTED" and result.removed_mass_kg > 0.0,
			id + " commit " + str(result.get("error_code", ""))):
		return false
	var digest: String = patch.snapshot_store().content_hash()
	var replay := patch.execute(request)
	print(id, " removed_kg=", result.removed_mass_kg, " hash=", digest)
	return check(replay == result and digest == patch.snapshot_store().content_hash()
		and patch.excavation_service().mutation_journal().size() == tick, id + " replay")


func solve(contact: Dictionary, kg: float) -> Dictionary:
	if contact.is_empty() or contact.hash != patch.snapshot_store().content_hash():
		return {}
	# Generate a derived boundary condition, never edit the original joint records.
	var bridge := F.bridge(8, 2.0, true, 950.0, 4 if contact.solid == 9 else 0)
	var original: Dictionary = bridge.snapshot.duplicate(true)
	var model := Truss.compile(bridge.snapshot, bridge.batch, G)
	if not check(model.success, "compile"):
		return {}
	var load_map := F.vertical_load(bridge.deck, 8.0, kg, G)
	var answer: Dictionary = model.details.truss.evaluate(bridge.snapshot.checksum, load_map, false)
	if not check(answer.success, "FULL equilibrium"):
		return {}
	var d: Dictionary = answer.details
	check(original == bridge.snapshot and contact.hash == patch.snapshot_store().content_hash(),
		"read-only solve")
	var reactions := Vector3(d.reactions[bridge.deck[0]].y, d.reactions[bridge.deck[4]].y,
		d.reactions[bridge.deck[8]].y)
	# Each side has nine 8 kg deck nodes, nine 1 kg lower nodes and half the cargo.
	var expected := (81.0 + kg * 0.5) * G
	check(reactions.is_finite() and absf(reactions.x + reactions.y + reactions.z - expected) < EPS
		and absf(reactions.z - reactions.x) < EPS, "vertical force and symmetry")
	check(reactions.x >= -EPS and reactions.z >= -EPS and
		(reactions.y > EPS if contact.solid == 9 else absf(reactions.y) < EPS), "bearing")
	check(d.mode == "FULL" and is_finite(d.utilization) and d.utilization > 0.0, "finite FULL")
	if contact.solid == 0:
		var left: float = d.axial["bond/down001"]
		var right: float = d.axial["bond/up008"]
		check(absf(left - right) < EPS and absf(absf(left) - 950.0 * d.utilization) < EPS,
			"symmetric critical pair")
		print("kg=", kg, " diagonal_N=", left, ", ", right)
	return {"bearing_N": reactions, "peak": d.utilization, "proposal": d.proposal,
		"deflection_mm": -1000.0 * d.u[bridge.deck[4]].y, "source": d.source}


func _initialize() -> void:
	quit(1)
	if not check(patch.configure({"half_extent_m": 4.0, "mutation_level": 2,
			"presentation_level": 2, "max_level": 2, "brick_interior_resolution": 4
		}).success, "P7 setup"):
		return
	check(probe(Vector3.RIGHT * 6.0).is_empty(), "outside patch")
	var initial := probe(FOOT)
	if not check(initial.get("solid") == 9, "initial footing"):
		return
	var supported := {}
	for kg in [80, 400]:
		supported[kg] = solve(initial, kg)
	if failures > 0:
		return
	var extra: Vector3 = supported[400].bearing_N - supported[80].bearing_N
	check(extra.distance_to(Vector3(0.0, 160.0 * G, 0.0)) < EPS, "central load to pier")
	if not cut("side", SIDE, 1):
		return
	var control := probe(FOOT)
	if not check(control.get("solid") == 9 and solve(initial, 80).is_empty(), "side cut, stale input"):
		return
	for kg in [80, 400]:
		check(solve(control, kg) == supported[kg], "remote excavation invariance")
	if not cut("under", FOOT, 2):
		return
	var lost := probe(FOOT)
	if not check(lost.get("solid") == 0 and solve(control, 80).is_empty(), "pier loss, stale input"):
		return
	check(probe(FOOT + Vector3.RIGHT).is_empty(), "partial footing excluded")
	for kg in [80, 400]:
		var before: Dictionary = supported[kg]
		var after := solve(lost, kg)
		if before.is_empty() or after.is_empty():
			return
		print("kg=", kg, " before=", before, " after=", after)
		check(before.source != after.source and before.peak < 1.0 and before.proposal == ""
			and after.peak > before.peak and after.deflection_mm > before.deflection_mm, "redistribution")
		check((after.peak < 1.0 and after.proposal == "") if kg == 80 else
			(after.peak > 1.0 and after.proposal != ""), "load-specific threshold")
	if failures == 0:
		print("TRUSS_UNDERCUT_PASS")
		quit(0)
