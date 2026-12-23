extends RefCounted
## Local tuning, not assays or refined metals. Save stable ids, never palette indices.
const Matter = preload("res://scripts/simulation/matter/catalog/matter_material_catalog.gd")
const Composition = preload("res://scripts/simulation/matter/contracts/matter_composition.gd")
const Batch = preload("res://scripts/simulation/matter/contracts/matter_material_batch.gd")
const SNOW := "matter/snow"
const SOIL := "matter/soil"
const ROCK := "matter/basalt"
const COAL := "matter/coal"
const IRON := "matter/iron-ore"
const GOLD := "matter/gold-ore"
const SILVER := "matter/silver-ore"
# Linear albedo. Alpha controls surface treatment (soil 0, matte 0.5, mineral 1).
# Declaration order is also the automatic backfill order.
const LOOSE := "matter/regolith-loose"
const HARD := "matter/regolith-compacted"
const BRECCIA := "matter/fractured-basalt"
const TYPES := {
	SOIL: {"cohesion_pa": 10000, "yield_pa": 320000, "loose": true, "profile": "matter/regolith-loose",
		"label": "Земля", "density_kg_m3": 1500, "tint": Color(0.31, 0.145, 0.061, 0)},
	ROCK: {"cohesion_pa": 160000, "profile": ROCK,
		"label": "Камень", "density_kg_m3": 2900, "tint": Color(0.26, 0.20, 0.16, 0.5)},
	SNOW: {"cohesion_pa": 1800, "yield_pa": 40000, "loose": true, "hardness_pa": 50000.0, "mining_energy_j_kg": 3000.0,
		"label": "Снег", "density_kg_m3": 300, "tint": Color(0.77, 0.91, 1.0, 0.5)},
	COAL: {"cohesion_pa": 24000, "yield_pa": 580000, "loose": true, "hardness_pa": 300000000.0, "mining_energy_j_kg": 90000.0,
		"label": "Уголь", "density_kg_m3": 1350, "tint": Color(0.022, 0.029, 0.043, 1)},
	IRON: {"cohesion_pa": 120000, "hardness_pa": 4300000000.0, "mining_energy_j_kg": 360000.0,
		"label": "Железная руда", "density_kg_m3": 4100, "tint": Color(0.49, 0.153, 0.065, 1)},
	SILVER: {"cohesion_pa": 85000, "hardness_pa": 2600000000.0, "mining_energy_j_kg": 310000.0,
		"label": "Серебряная руда", "density_kg_m3": 3300, "tint": Color(0.43, 0.69, 0.91, 1)},
	GOLD: {"cohesion_pa": 95000, "hardness_pa": 3500000000.0, "mining_energy_j_kg": 340000.0,
		"label": "Золотая руда", "density_kg_m3": 3100, "tint": Color(0.88, 0.56, 0.09, 1)},
	LOOSE: {"cohesion_pa": 1000, "yield_pa": 180000, "loose": true, "profile": LOOSE,
		"label":"Рыхлый реголит","density_kg_m3":1500,"tint":Color(.42,.41,.39,.5)},
	HARD: {"cohesion_pa": 35000, "profile": HARD,
		"label":"Плотный реголит","density_kg_m3":1900,"tint":Color(.26,.25,.24,.5)},
	BRECCIA: {"cohesion_pa": 95000, "profile": BRECCIA,
		"label":"Трещиноватый базальт","density_kg_m3":2400,"tint":Color(.16,.17,.18,.5)},
}
# Exposed seams on both sides of the gallery, continued into the hillside.
# Each vein has a centre, dimensions in metres and a dip along X and Z.
const VEINS := [
	[COAL, Vector3(-4, 1.35, 3.5), Vector3(3.5, 0.65, 3.9), Vector2(-0.32, 0.18)],
	[IRON, Vector3(4, 1.3, 3.5), Vector3(3.5, 0.64, 3.9), Vector2(0.36, 0.16)],
	[GOLD, Vector3(3, 0.45, -1.5), Vector3(2.8, 0.48, 2.7), Vector2(-0.28, 0.32)],
	[SILVER, Vector3(-3, 0.4, -1.5), Vector3(2.8, 0.51, 2.7), Vector2(0.21, -0.28)],
]


# MW4 accounts for mass times specific mining energy. Harder rock also
# reduces the power delivered by this experimental powered tool.
const TOOL_POWER_W := 2500000000.0
const TOOL_HARDNESS_PA := 7000000000.0
const FEED_M3_S := 8.0


static func mechanics() -> Dictionary:
	var core := Matter.default_catalog()
	if not Matter.validate(core).success:
		return {}
	var profiles := {"packed": Matter.material_by_id(core, "matter/regolith-compacted")}
	for id in TYPES:
		var spec: Dictionary = TYPES[id]
		if spec.has("profile"):
			spec = Matter.material_by_id(core, spec.profile)
		if spec.get("hardness_pa", 0.0) <= 0 or spec.get("mining_energy_j_kg", 0.0) <= 0:
			return {}
		profiles[id] = spec
	return profiles


static func excavation(counts: Dictionary, cell_volume: float, profiles: Dictionary, dense := {}) -> Dictionary:
	var work := 0.0
	var seconds := 0.0
	var peak := 0.0
	for id in counts:
		for packed in [false, true]:
			var count: int = dense.get(id, 0) if packed else counts[id] - dense.get(id, 0)
			if count == 0:
				continue
			var profile: Dictionary = profiles[id]
			var hardness: float = profile.hardness_pa
			var specific: float = profile.mining_energy_j_kg
			if packed:
				hardness = packed_hardness(id, profiles)
				specific = profiles.packed.mining_energy_j_kg if id in [SOIL,LOOSE] else specific * 1.5
			var energy := mass_kg(id, count, cell_volume) * specific
			var resistance := sqrt(hardness / TOOL_HARDNESS_PA)
			work += energy
			seconds += count * cell_volume / FEED_M3_S + energy * (1.0 + resistance) / TOOL_POWER_W
			peak = maxf(peak, hardness)
	return {"consumed_energy_j": work, "duration_s": seconds, "hardness_pa": peak}


static func packed_hardness(id: String, profiles: Dictionary) -> float:
	return profiles.packed.hardness_pa if id in [SOIL,LOOSE] else profiles[id].hardness_pa * 2.0


static func bedrock(p: Vector3, noise: FastNoiseLite) -> String:
	if absf(p.x) < 8 and p.z > -5 and p.z < 8:
		for vein in VEINS:
			var offset: Vector3 = p - vein[1]
			var dip: Vector2 = vein[3]
			offset.y -= dip.dot(Vector2(offset.x, offset.z))
			offset.y += 0.55 * noise.get_noise_3dv(p * 1.7)
			if (offset / vein[2]).length_squared() < 1.0:
				return vein[0]
	# Additional lenses throughout the moving region, sampled in world space.
	if p.y < -1.0 and noise.get_noise_3dv(p * Vector3(0.65, 2.2, 0.6)) > 0.43:
		var grade := noise.get_noise_2d(p.x * 0.22, p.z * 0.22)
		if grade > 0.31:
			return GOLD
		if grade < -0.27:
			return SILVER
		return COAL if grade > 0 else IRON
	return ROCK


static func mass_kg(id: String, units: int, cell_volume: float) -> float:
	return units * cell_volume * TYPES[id].density_kg_m3


static func total_kg(counts: Dictionary, cell_volume: float) -> float:
	var mass := 0.0
	for id in counts:
		mass += mass_kg(id, counts[id], cell_volume)
	return mass


static func batch(counts: Dictionary, cell_volume: float, revision: int, fill: bool) -> Dictionary:
	var weights := {}
	var units := 0
	for id in counts:
		weights[id] = mass_kg(id, counts[id], cell_volume)
		units += counts[id]
	return Batch.create({
		"batch_id": "batch/cave-%d" % revision,
		"source_operation_id": "operation/cave-%d" % revision,
		"source_body_id": "body/earth",
		"container_id": "container/terrain" if fill else "container/explorer",
		"total_mass_kg": total_kg(counts, cell_volume),
		"bulk_volume_m3": units * cell_volume,
		"composition": Composition.from_weights(weights),
		"temperature_k": 270.0,
	})
