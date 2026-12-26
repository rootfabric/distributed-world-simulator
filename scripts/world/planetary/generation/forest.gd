extends RefCounted
## Stateless, body-fixed woodland fields. Sampling never needs adjacent pages.
const PATH := "res://config/generation/vegetation.v1.json"
const POOLS := ["taiga", "temperate", "tropical", "edge", "shrubs", "fringe", "shade", "meadow", "steppe"]
var models: Dictionary
var recipe: Dictionary
var _noise := FastNoiseLite.new()


static func positive(value) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] and is_finite(value) and value > 0


static func catalog() -> Dictionary:
	var data = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not data is Dictionary or not data.get("models") is Dictionary or not data.get("catalogs") is Dictionary:
		return {}
	for model in data.models.values():
		if not model is Dictionary or not model.get("mesh") is String:
			return {}
		if not positive(model.get("min_m")) or not positive(model.get("max_m")) or not positive(model.get("width_ratio")):
			return {}
		if model.min_m > model.max_m:
			return {}
	for item in data.catalogs.values():
		if not item is Dictionary or not positive(item.get("stand_m")) or not positive(item.get("gap_m")):
			return {}
		if not positive(item.get("density")) or item.density > 1 or item.gap_m >= item.stand_m:
			return {}
		for pool in POOLS:
			if not item.get(pool) is Dictionary or item[pool].is_empty():
				return {}
			for kind in item[pool]:
				if not data.models.has(kind) or not positive(item[pool][kind]):
					return {}
	return data


func setup(p: Dictionary) -> bool:
	var name: String = p.get("vegetation_catalog", "")
	if name.is_empty() or p.climate.source == "airless":
		return true
	var data := catalog()
	if data.is_empty():
		return false
	models = data.models
	recipe = data.catalogs.get(name, {})
	_noise.seed = int(p.seed) ^ 0x512e74
	_noise.frequency = 1.0
	_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	return true


func sample(p: Dictionary, up: Vector3, d: Dictionary, _cell: Dictionary) -> Dictionary:
	var h: Dictionary = d.habitat
	var f := {"canopy": 0.0, "edge": 0.0, "glade": 0.0, "lower": 0.0, "shrubs": 0.0,
		"cohort": 0.0, "vigor": 0.0}
	if recipe.is_empty() or (h.trees <= 0 and h.understory <= 0):
		return f
	var pos: Vector3 = up * p.radius_m
	var broad := _noise.get_noise_3dv(pos / recipe.stand_m)
	var gap := _noise.get_noise_3dv(pos / recipe.gap_m + Vector3(12, 5, 4))
	var patch := _noise.get_noise_3dv(pos * (3.4 / recipe.gap_m))
	var t: Dictionary = d.terrain
	var shelter := clampf((t.ravine_m - t.outcrop_m) / (p.terrain.scale_m * 0.02), -1, 1)
	var moisture := clampf(d.climate.moisture + 0.13 * shelter - 0.12 * h.scree, 0, 1)
	var forest: float = h.weights.taiga + h.weights.temperate + h.weights.tropical
	var stand := smoothstep(-0.55, 0.12, broad + 0.24 * forest + 0.1 * shelter)
	var clearing := smoothstep(0.12, 0.54, gap + 0.15 * patch - 0.12 * broad)
	var cover := stand * (1 - clearing)
	var edge := 4 * cover * (1 - cover)
	var canopy: float = h.trees * recipe.density * cover
	var shade := smoothstep(0.06, 0.78, canopy)
	f.canopy = canopy
	f.edge = edge * forest
	f.glade = (1 - cover) * forest
	f.cohort = smoothstep(-0.5, 0.5, 0.76 * gap + 0.24 * patch + 0.6 * (0.5 - moisture))
	f.vigor = clampf(0.3 * h.roots + 0.25 * moisture + 0.25 * cover + 0.2 * h.light, 0, 1)
	f.lower = h.understory * (0.58 + 0.42 * smoothstep(-0.55, 0.28, patch)) * (1 - 0.44 * shade)
	f.shrubs = h.roots * (0.05 + 0.48 * f.edge + 0.13 * shade) * smoothstep(0.08, 0.55, moisture)
	return f


func choose(pool: String, rng: RandomNumberGenerator, quantile := -1.0) -> String:
	var weights: Dictionary = recipe[pool]
	var total := 0.0
	for value in weights.values():
		total += value
	var ticket := (rng.randf() if quantile < 0 else quantile) * total
	for key in weights:
		ticket -= weights[key]
		if ticket <= 0:
			return key
	return weights.keys().back()


func tree(h: Dictionary, f: Dictionary, rng: RandomNumberGenerator) -> String:
	var zone := "tropical"
	var pick: float = rng.randf() * (h.weights.taiga + h.weights.temperate + h.weights.tropical)
	if pick < h.weights.taiga:
		zone = "taiga"
	elif pick < h.weights.taiga + h.weights.temperate:
		zone = "temperate"
	if zone != "tropical" and rng.randf() < 0.55 * f.edge:
		return choose("edge", rng)
	# Neighbouring stems tend to share a dominant species, with scattered admixture.
	return choose(zone, rng, f.cohort if rng.randf() < 0.58 else -1.0)


func lower(h: Dictionary, f: Dictionary, rng: RandomNumberGenerator) -> String:
	if rng.randf() < f.shrubs:
		return choose("fringe" if rng.randf() < f.edge else "shrubs", rng)
	return grass(h, f, rng)


func grass(h: Dictionary, f: Dictionary, rng: RandomNumberGenerator) -> String:
	if rng.randf() < smoothstep(0.08, 0.65, f.canopy):
		return choose("shade", rng)
	return choose("steppe" if rng.randf() < h.weights.steppe * h.light else "meadow", rng)


func size(kind: String, f: Dictionary, rng: RandomNumberGenerator, tree_model := false) -> Vector3:
	var model: Dictionary = models[kind]
	return dimensions(model, rng.randf(), f.vigor, tree_model)


static func dimensions(model: Dictionary, age: float, vigor: float, tree_model := true) -> Vector3:
	var maturity := 0.55 * age + 0.45 * vigor
	if tree_model:
		# Retain young stems among mature and dominant crowns.
		maturity = lerpf(0.16 * vigor, maturity, smoothstep(0.0,0.22,age))
	var height := lerpf(model.min_m, model.max_m, maturity)
	var width: float = height * model.width_ratio
	return Vector3(width, height, width)
