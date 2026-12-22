extends RefCounted
## Gameplay presets, SI units. A guided 2 x 2 m platform rests on two or four
## identical assemblies. No rotation, bending or impact in this experiment.
const R3 = preload("res://scripts/research/fabric_bake0/fabric_composition_r3_general_mechanics_v1.gd")
const G := 9.81
const PERSON_KG := 75.0
const WATER_KG_L := 1.0
const FAILURE_TICKS := 30
const MATERIALS := {
	"wood":{"rho":500.0, "young":10e9, "compression":12e6, "tension":8e6},
	"stone":{"rho":2500.0, "young":30e9, "compression":40e6, "tension":2e6},
	"rope":{"rho":900.0, "young":0.8e9, "compression":0.0, "tension":8.5e6},
	"iron":{"rho":7800.0, "young":200e9, "compression":160e6, "tension":160e6},
}
# Material, stress sense, effective section (m²), gauge length (m).
const PATH := [
	["stone","compression",0.002,0.02],
	["wood","compression",0.001,0.08],
	["rope","tension",0.0001,0.12],
	["iron","tension",0.00005,0.02],
]
var curves := {}


static func unit_kg() -> float:
	return MATERIALS.stone.rho * 0.0008


static func shell_kg() -> float:
	# One kit, including the reversible storage liner.
	return MATERIALS.wood.rho * 0.008


static func item_kg(item: Dictionary) -> float:
	return unit_kg() * item.parts.size()


static func carried_kg(bag: Dictionary, relay_items: int) -> float:
	# Relay declares ballast and energy cells at 1 kg each.
	return relay_items + unit_kg() * (bag.scrap.size() + 2 * bag.kit.size())


static func compile_curve(count: int) -> Dictionary:
	var compliance := 0.0
	var weakest := INF
	var limiting := ""
	for member in PATH:
		var m: Dictionary = MATERIALS[member[0]]
		compliance += member[3] / (member[2] * m.young)
		var capacity: float = member[2] * m[member[1]]
		if capacity < weakest:
			weakest = capacity
			limiting = member[0]
	var nodes := [{"node_id":"platform","anchored":false}]
	var elements := []
	for i in count:
		var key := "foot-%d" % i
		nodes.append({"node_id":key,"anchored":true})
		elements.append({"element_id":"link-%d" % i,"active":true,"node_a":key,
			"node_b":"platform","stiffness_n_per_m":1.0/compliance})
	var result := R3.solve_mechanical_static({"nodes":nodes,"elements":elements},"platform")
	if not result.success:
		return {}
	var per_n: float = result.details.displacement_per_newton.platform
	var fraction := per_n / compliance
	if not is_finite(fraction) or absf(count * fraction - 1.0) > 1e-8:
		return {}
	return {"m_per_n":per_n, "fraction":fraction, "limit_n":weakest / fraction,
		"material":limiting}


func setup() -> bool:
	for count in [2,4]:
		curves[count] = compile_curve(count)
		if curves[count].is_empty():
			return false
	return true


func step(s: Dictionary, people_kg: float, loose_kg: float) -> Dictionary:
	var count := 2 if s.brace.is_empty() else 4
	var curve: Dictionary = curves[count]
	var stored: float = s.items.size() * unit_kg() + s.litres * WATER_KG_L + s.get("extra_kg",0.0)
	var dead := shell_kg() + (0.0 if count == 2 else item_kg(s.brace))
	var demand := (dead + stored + people_kg + loose_kg) * G
	var ratio: float = demand / curve.limit_n
	if ratio > 1.0 and s.damage < FAILURE_TICKS:
		s.damage += 1
		if s.damage == FAILURE_TICKS:
			s.breaks += 1
	var broken: bool = s.damage == FAILURE_TICKS
	var status := "ok"
	if broken:
		status = "broken"
	elif ratio > 1.0:
		status = "overload"
	elif s.damage > 0:
		status = "damaged"
	elif ratio >= 0.85:
		status = "warning"
	# After failure the wreck and its contents rest on terrain or ship.
	var load := 0.0 if broken else demand
	return {"state":status, "container":s.container, "units":s.items.size() + s.litres,
		"dead_kg":dead,"stored_kg":stored,"people_kg":people_kg,"loose_kg":loose_kg,
		"supports":count, "load_n":load, "ground_n":demand, "limit_n":curve.limit_n,
		"link_n":load * curve.fraction, "settlement_m":load * curve.m_per_n,
		"damage":s.damage,"breaks":s.breaks,"repairs":s.repairs,"revision":s.revision}
