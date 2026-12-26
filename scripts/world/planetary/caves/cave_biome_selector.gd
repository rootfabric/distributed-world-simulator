extends RefCounted
## Deterministic biome- and planet-region-driven cave planner (porting prototype R2).
##
## Uses production EarthRulePipeline.sample_dem (climate + biomes rules on real DEM
## elevation) so cave placement reads the same biome_code as EarthFlightWorld HUD,
## never transient day/night weather. Adds a deterministic lithology province field
## (limestone / basalt / sandstone / granite / clay) because main's EarthField.material
## currently returns generic soil over basalt for all biomes (earth_field.gd:105).
##
## Pure functions: plan_cell() returns compact integer cave descriptors of ~9 ints
## per cave; server is expected to send active descriptors in join_frames begin.caves
## so every peer reproduces identical R=1 m stamps locally via generate_from_descriptor()
## without touching .v1 pages, store.revision or pad_edited.

const Catalog = preload("res://scripts/world/planetary/caves/cave_catalog.gd")
const CaveGen = preload("res://scripts/world/planetary/caves/cave_generator.gd")
const EarthPipeline = preload("res://scripts/world/planetary/earth_rule_pipeline.gd")
const Elev = preload("res://scripts/research/earth_flight/elevation.gd")

const BIOME_OCEAN := 0
const BIOME_INLAND_WATER := 1
const BIOME_DESERT := 2
const BIOME_TUNDRA := 3
const BIOME_FOREST := 4
const BIOME_GRASSLAND := 5
const BIOME_ALPINE := 6
const BIOME_ROCK := 7

const LITHOLOGIES := ["limestone", "basalt", "sandstone", "granite", "clay"]
const LITHOLOGY_RU := {
	"limestone": "Карбонаты (известняк/доломит)",
	"basalt": "Базальты (вулканит)",
	"sandstone": "Песчаник",
	"granite": "Кристаллический массив (гранит)",
	"clay": "Глинисто-лёссовые отложения",
}
const BIOME_RU := {
	"ocean": "Океан",
	"river_or_lake": "Река/озеро",
	"desert": "Пустыня",
	"tundra": "Тундра / холодные склоны",
	"forest": "Лес",
	"grassland": "Луг / степь",
	"alpine_snow": "Снежное высокогорье",
	"rock": "Скалы высокогорья",
}

const CAVE_GEN_VERSION := 1
const DEFAULT_CELL_SIZE_M := 320.0 # 20 pages of 16 m — exact chunk multiple.

var world_seed := 20260726
var planet_id := "earth"
var pipeline: RefCounted = null
var _noise_a: FastNoiseLite = null
var _noise_b: FastNoiseLite = null
var protect_pad_radius_m := 285.0

# Cached DEM height for tiny deterministic lattice (exact key -> pure memoization).
var _height_cache := {}


func setup(seed_value := 20260726, p_planet_id := "earth", protect_radius_m := 285.0) -> bool:
	world_seed = int(seed_value)
	planet_id = p_planet_id
	protect_pad_radius_m = float(protect_radius_m)
	_height_cache.clear()
	pipeline = EarthPipeline.new()
	if not pipeline.setup():
		return false
	# Re-seed rule instances deterministically with world_seed in memory (no file edit).
	var cfg_text := FileAccess.get_file_as_string("res://config/generation/earth_rules.json")
	var cfg: Dictionary = JSON.parse_string(cfg_text)
	var descriptors: Array = cfg.get("rules", [])
	for desc: Dictionary in descriptors:
		if not bool(desc.get("enabled", true)):
			continue
		for rule in pipeline.rules:
			if rule.get_rule_id() == String(desc.get("id", "")):
				rule.setup(desc, world_seed)
	_noise_a = FastNoiseLite.new()
	_noise_a.seed = world_seed + 9113
	_noise_a.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_a.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_a.fractal_octaves = 3
	_noise_a.frequency = 1.0
	_noise_b = FastNoiseLite.new()
	_noise_b.seed = world_seed + 4229
	_noise_b.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_b.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_b.fractal_octaves = 3
	_noise_b.frequency = 1.0
	return true


static func canonical_digest(parts: Array) -> PackedByteArray:
	var canon := ""
	for i in range(parts.size()):
		if i > 0:
			canon += "|"
		canon += str(parts[i])
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(canon.to_utf8_buffer())
	return ctx.finish()


static func seed_from_parts(parts: Array) -> int:
	var digest := canonical_digest(parts)
	var v := digest.decode_u64(0) & 0x7fffffffffffffff
	return int(v)


func surface_y_local(x: float, z: float, map) -> float:
	# Canonical local y in EarthField where natural == 0 (EarthVoxelMap.point).
	var key := Vector2(x, z)
	if _height_cache.has(key):
		return _height_cache[key]
	var y: float = map.point(x, 0.0, z).y
	_height_cache[key] = y
	return y


func unit_body_direction(x: float, z: float, map) -> Vector3:
	# Same frame as EarthVoxelMap.surface (map.anchor * up_local) and sample_dem.
	var radial := Vector3(x, map.SEA_R, z)
	var local_up := radial.normalized()
	return (map.anchor * local_up).normalized()


func warm_dem(map) -> void:
	# Ensure DEM images are loaded even when first local query falls on the graded pad
	# (EarthVoxelMap.surface returns pad_height before lazy setup_fields()).
	if map != null and map._dem != null and map._dem.fields.is_empty():
		map._dem.setup_fields()


func lithology_at(u_body: Vector3) -> String:
	# Geological bedrock belts span tens of km on real Earth (~46 km noise scale).
	var q := u_body * (6371.0 / 46.0)
	var a := _noise_a.get_noise_3d(q.x, q.y, q.z)
	var b := _noise_b.get_noise_3d(q.x * 1.13 + 3.1, q.y * 1.13 - 1.7, q.z * 1.13 + 2.4)
	if a > 0.16:
		return "limestone"
	if a < -0.18:
		return "basalt" if b > -0.06 else "granite"
	return "sandstone" if b > 0.08 else "clay"


func _is_protected_zone(x: float, z: float) -> bool:
	# Graded spawn pad + pad_edited cylinder (radius 150 around (0,-60)) + grading blend.
	if Vector2(x, z + 60.0).length() < protect_pad_radius_m:
		return true
	# Hill.PATCH x[-54,-8], z[-36,-6] with margin.
	if x > -72.0 and x < 10.0 and z > -54.0 and z < 12.0:
		return true
	return false


func inspect_point(x: float, z: float, map) -> Dictionary:
	# Planner runs on a single planning thread (main thread or dedicated worker with own map DEM).
	var local_y := surface_y_local(x, z, map)
	var u := unit_body_direction(x, z, map)
	var dem = map._dem
	var h_msl: float = float(dem.get_surface_height(u)) if dem != null else maxf(0.0, local_y + 969.0)
	var hx1 := surface_y_local(x + 30.0, z, map)
	var hz1 := surface_y_local(x, z + 30.0, map)
	var grad := Vector2((hx1 - local_y) / 30.0, (hz1 - local_y) / 30.0).length()
	var slope_deg := rad_to_deg(atan(grad))
	var near_sea := false
	if h_msl > 0.0 and h_msl < 65.0 and dem != null:
		# Global DEM pixel is ~4.9 km wide -> use 0.9–2.4 km ring offsets for coastline proximity.
		for off2: Vector2 in [Vector2(900, 0), Vector2(-900, 0), Vector2(0, 900), Vector2(0, -900), Vector2(0, -2200), Vector2(2200, 0), Vector2(-2200, 0), Vector2(0, 2200)]:
			var uu := unit_body_direction(x + off2.x, z + off2.y, map)
			if float(dem.get_surface_height(uu)) <= 0.01:
				near_sea = true
				break
	return evaluate_site(u, h_msl, local_y, slope_deg, near_sea, x, z, map == null)


func inspect_direction(u_body: Vector3, map, climate := {}, terrain := {}) -> Dictionary:
	# Exact global planet direction path (no tangent-plane distortion on world maps).
	var u := u_body.normalized()
	var dem = map._dem
	var h_msl: float
	var slope_deg: float
	var east := Vector3.UP.cross(u)
	if east.length_squared() < 1e-6:
		east = Vector3.RIGHT
	east = east.normalized()
	var north := u.cross(east).normalized()
	if terrain.is_empty():
		h_msl = dem.get_surface_height(u)
		var d_m := 300.0
		var da := h_msl - float(dem.get_surface_height((u * 6371000.0 - east * d_m).normalized()))
		var db := h_msl - float(dem.get_surface_height((u * 6371000.0 - north * d_m).normalized()))
		slope_deg = rad_to_deg(atan(Vector2(da / d_m, db / d_m).length()))
	else:
		h_msl = terrain.elevation_m
		slope_deg = terrain.slope_deg
	var near_sea := false
	if h_msl > 0.0 and h_msl < 450.0:
		for dir_v: Vector3 in [east, -east, north, -north]:
			var neighbour := (u * 6371000.0 + dir_v * 4200.0).normalized()
			var coast_height: float = dem.get_surface_height(neighbour) if terrain.is_empty() else dem.get_surface_height(neighbour, false)
			if coast_height <= 0.01:
				near_sea = true
				break
	return evaluate_site(u, h_msl, h_msl - 969.0, slope_deg, near_sea, 999999.0 + u.x * 100000.0, u.z * 100000.0, true, climate)


func evaluate_site(u: Vector3, h_msl: float, local_y: float, slope_deg: float, near_sea: bool, x: float, z: float, skip_local_protection := false, climate := {}) -> Dictionary:
	var st: Dictionary = pipeline.sample_dem(u, h_msl, climate)
	var code := int(st.get("biome_code", BIOME_GRASSLAND))
	var bname := String(pipeline.biome_name(code))
	var h_e := h_msl
	var lat_deg := rad_to_deg(asin(clampf(u.y, -1.0, 1.0)))
	var abs_lat := absf(lat_deg)
	var temp := float(st.get("mean_temperature_c", 10.0))
	var moist := float(st.get("moisture", 0.5))
	var snow := float(st.get("snow_mask", 0.0))
	# Effective aridity includes subtropical high-pressure dryness belt (15–35° lat) so
	# dry belts emerge even where coarse biome_code classifies warm dusty areas as grassland/forest.
	var belt_dry := clampf(1.0 - absf(abs_lat - 25.0) / 18.0, 0.0, 1.0)
	var eq_humid := clampf(1.0 - abs_lat / 12.0, 0.0, 1.0) if temp > 20.0 else 0.0
	var arid_raw := float(st.get("aridity", 0.5))
	var arid := arid_raw if not climate.is_empty() else clampf(arid_raw + 0.18 * belt_dry - 0.12 * eq_humid, 0.0, 1.0)
	var climate_zone := _climate_zone(abs_lat, temp, moist, arid, snow, h_msl)

	var glacier_ok := (snow > 0.56 and h_msl > 1900.0 and slope_deg < 15.0) or (abs_lat > 73.0 and h_msl > 250.0 and slope_deg < 14.0 and snow > 0.55)
	var landform := "hillslope"
	if h_msl <= 0.01:
		landform = "sea"
	elif near_sea and h_msl < 450.0:
		landform = "coast"
	elif glacier_ok:
		landform = "glacier"
	elif slope_deg > 24.0:
		landform = "steep_rock"
	elif slope_deg < 6.0:
		landform = "plain"
	elif h_msl > 1800.0:
		landform = "mountain"
	var lith := lithology_at(u)

	var weights := {
		"karst_dendritic": 0.0, "karst_labyrinth": 0.0, "karst_shaft": 0.0,
		"lava_tube": 0.0, "sea_cave": 0.0, "tectonic_fissure": 0.0,
		"talus_boulder": 0.0, "aeolian_alcove": 0.0, "glacier_moulin": 0.0, "suffosion_pipe": 0.0,
	}
	var p_cave := 0.04
	if landform == "sea":
		p_cave = 0.0
	elif landform == "coast":
		p_cave = 0.30 if slope_deg >= 3.5 else 0.06
		weights["sea_cave"] = 10.0 if slope_deg >= 3.5 else 1.0
		weights["talus_boulder"] = 1.5 if slope_deg >= 3.5 else 0.5
		if lith == "basalt":
			weights["lava_tube"] = 1.2
		_add_lithology_bias(weights, lith, biome_small_scale(code))
	else:
		p_cave = _base_probability(code, lith, climate_zone, arid)
		_fill_biome_weights(weights, code, lith, climate_zone, arid)
		if landform == "steep_rock":
			p_cave = clampf(p_cave * 1.2 + 0.04, 0.0, 0.45)
			weights["tectonic_fissure"] += 3.0
			weights["talus_boulder"] += 3.5
		elif landform == "mountain" or code == BIOME_ROCK or code == BIOME_ALPINE:
			weights["tectonic_fissure"] += 1.8
			weights["talus_boulder"] += 1.8
			if lith == "limestone":
				weights["karst_shaft"] += 2.0
		if landform == "glacier":
			weights["glacier_moulin"] = 10.0
			weights["tectonic_fissure"] = 0.2
			weights["talus_boulder"] = 0.2
			weights["aeolian_alcove"] = 0.0
			p_cave = 0.24

	if not skip_local_protection and _is_protected_zone(x, z):
		p_cave = 0.0

	var wsum := 0.0
	for k: String in weights:
		wsum += float(weights[k])
	if wsum <= 0.0001:
		p_cave = 0.0
	return {
		"x": x, "z": z, "u": u,
		"lat_deg": lat_deg,
		"lon_deg": rad_to_deg(atan2(-u.z, u.x)),
		"biome_code": code, "biome": bname,
		"biome_ru": String(BIOME_RU.get(bname, bname)),
		"climate_zone": climate_zone,
		"lithology": lith, "lithology_ru": String(LITHOLOGY_RU.get(lith, lith)),
		"landform": landform, "elevation_m": h_e, "local_y": local_y, "slope_deg": slope_deg,
		"temp_c": temp, "moisture": moist, "aridity": arid, "aridity_raw": arid_raw, "snow_mask": snow,
		"p_cave": clampf(p_cave, 0.0, 0.55), "weights": weights, "weight_sum": wsum,
	}


func _climate_zone(abs_lat: float, temp: float, moist: float, arid: float, snow: float, h_msl: float) -> String:
	if temp < -8.0 and snow > 0.5 and (abs_lat > 70.0 or h_msl > 2400.0):
		return "polar_ice"
	if temp < -1.0:
		return "boreal_cold"
	if abs_lat < 11.0 and temp > 20.0 and moist > 0.48:
		return "equatorial_humid"
	if abs_lat >= 12.0 and abs_lat <= 40.0 and arid > 0.55 and temp > 12.0:
		return "subtropical_dry"
	if arid > 0.62 and temp > 12.0:
		return "arid_dry"
	if temp >= 4.0 and moist >= 0.50:
		return "temperate_humid"
	return "temperate_seasonal"


func biome_small_scale(code: int) -> float:
	return 0.35 if code in [BIOME_DESERT, BIOME_GRASSLAND, BIOME_TUNDRA] else 0.5


func _add_lithology_bias(weights: Dictionary, lith: String, scale: float) -> void:
	match lith:
		"limestone":
			weights["karst_dendritic"] += 2.0 * scale
			weights["karst_shaft"] += 1.0 * scale
		"basalt":
			weights["lava_tube"] += 2.0 * scale
		"sandstone":
			weights["aeolian_alcove"] += 1.5 * scale
		"granite":
			weights["talus_boulder"] += 1.5 * scale


func _base_probability(code: int, lith: String, czone: String, arid: float) -> float:
	# Strong lithology + climate contrast so probabilities stay low on stable crystalline
	# bedrock and high in soluble / volcanic / loose-sediment provinces.
	if lith == "granite":
		return 0.045 if czone != "subtropical_dry" else 0.06
	if lith == "limestone":
		if czone in ["temperate_humid", "equatorial_humid"]:
			return 0.40
		if czone in ["subtropical_dry", "arid_dry"]:
			return 0.17
		return 0.15
	if lith == "basalt":
		return 0.28 if arid > 0.5 else 0.23
	if lith == "sandstone":
		if czone in ["subtropical_dry", "arid_dry"] or code == BIOME_DESERT:
			return 0.30
		return 0.13
	if lith == "clay":
		if czone in ["subtropical_dry", "arid_dry", "temperate_seasonal", "boreal_cold"]:
			return 0.22
		return 0.09
	# Fallback by biome_code if custom lithology missed:
	match code:
		BIOME_DESERT:
			return 0.20
		BIOME_ALPINE, BIOME_ROCK:
			return 0.16
	return 0.0


func _fill_biome_weights(w: Dictionary, code: int, lith: String, czone: String, arid: float) -> void:
	w["tectonic_fissure"] += 0.35
	w["talus_boulder"] += 0.45
	match lith:
		"limestone":
			if czone in ["temperate_humid", "equatorial_humid"]:
				w["karst_dendritic"] += 6.0
				w["karst_labyrinth"] += 2.2
				w["karst_shaft"] += 1.8
			else:
				w["karst_labyrinth"] += 4.5
				w["karst_shaft"] += 3.0
				w["karst_dendritic"] += 1.2
				if arid > 0.55:
					w["aeolian_alcove"] += 1.5
		"basalt":
			w["lava_tube"] += 9.0
		"sandstone":
			if czone in ["subtropical_dry", "arid_dry"] or code == BIOME_DESERT:
				w["aeolian_alcove"] += 10.0
				w["tectonic_fissure"] += 0.8
			else:
				w["aeolian_alcove"] += 3.5
				w["talus_boulder"] += 2.5
		"clay":
			var loess_w := 8.0 if czone in ["subtropical_dry", "arid_dry", "temperate_seasonal", "boreal_cold"] else 3.0
			w["suffosion_pipe"] += loess_w
		"granite":
			w["tectonic_fissure"] += 3.0
			w["talus_boulder"] += 3.0


static func descriptor_to_wire(d: Dictionary) -> Array:
	# Compact integer-only array: exact round-trip through JSON var_to_str/JSON.stringify.
	var type_idx := Catalog.IDS.find(String(d["type"]))
	return [
		type_idx, int(d["seed"]), roundi(float(d["length"]) * 1000.0), roundi(float(d["size"]) * 1000.0),
		roundi(float(d["branching"]) * 1000.0), roundi(float(d["heading"]) * 1000000.0),
		roundi(float(d["origin_x"]) * 1000.0), roundi(float(d["origin_z"]) * 1000.0),
		int(d.get("gen_v", CAVE_GEN_VERSION)),
	]


static func descriptor_from_wire(arr: Array) -> Dictionary:
	if arr.size() < 9:
		return {}
	return {
		"type": Catalog.id_at(int(arr[0])), "seed": int(arr[1]),
		"length": float(int(arr[2])) / 1000.0, "size": float(int(arr[3])) / 1000.0,
		"branching": float(int(arr[4])) / 1000.0, "heading": float(int(arr[5])) / 1000000.0,
		"origin_x": float(int(arr[6])) / 1000.0, "origin_z": float(int(arr[7])) / 1000.0,
		"gen_v": int(arr[8]),
	}


static func descriptor_id(d: Dictionary) -> String:
	var w := descriptor_to_wire(d)
	return ("c%02d_%d_%d_%d_%d" % [int(w[0]), int(w[1]), int(w[6]), int(w[7]), int(w[8])])


func cell_bounds_xz(cell: Vector2i, cell_size := DEFAULT_CELL_SIZE_M) -> Rect2:
	return Rect2(float(cell.x) * cell_size, float(cell.y) * cell_size, cell_size, cell_size)


func plan_cell(cell: Vector2i, map, cell_size := DEFAULT_CELL_SIZE_M, max_caves := 2) -> Array:
	# Pure function of (cell, world_seed, planet_id, CAVE_GEN_VERSION); order-independent.
	var base_rect := cell_bounds_xz(cell, cell_size)
	# Deterministic RNG from SHA256 of canonical key.
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_from_parts(["cave-biome-r1", planet_id, world_seed, cell.x, cell.y, CAVE_GEN_VERSION])

	# Probe deterministic sub-sites in inner 80% of cell (avoid border collisions).
	var candidates := []
	var inner := cell_size * 0.30
	for off_s: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		var px := (float(cell.x) + 0.5) * cell_size + off_s.x * inner
		var pz := (float(cell.y) + 0.5) * cell_size + off_s.y * inner
		var info := inspect_point(px, pz, map)
		if float(info.p_cave) > 0.0 and float(info.weight_sum) > 0.0:
			candidates.append(info)
	if candidates.is_empty():
		return []

	# Aggregate candidate sub-sites: choose 1 (or rarely 2 on very high suitability) via cell rolls.
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if float(a.p_cave) != float(b.p_cave):
			return float(a.p_cave) > float(b.p_cave)
		return Vector2(float(a.x), float(a.z)).distance_squared_to(base_rect.get_center()) < Vector2(float(b.x), float(b.z)).distance_squared_to(base_rect.get_center())
	)
	var best: Dictionary = candidates[0]
	var p_cell := clampf(float(best.p_cave) * (1.0 + 0.06 * float(candidates.size() - 1)), 0.0, 0.60)
	if rng.randf() >= p_cell:
		return []

	var out: Array = []
	var n_caves := 1
	if max_caves >= 2 and rng.randf() < p_cell * 0.22:
		n_caves = 2
	var used_spots := []
	for slot in range(n_caves):
		# Pick candidate weighted by p_cave (biased toward top candidate for slot 0).
		var pick_idx := 0
		if slot > 0:
			pick_idx = rng.randi() % candidates.size()
		var info: Dictionary = candidates[pick_idx]
		var weights: Dictionary = (info.weights as Dictionary).duplicate()
		# Reduce secondary cave overlap on second slot by zeroing dominant type sometimes.
		if slot == 1:
			var first_type := String(out[0]["type"])
			weights[first_type] = float(weights.get(first_type, 0.0)) * 0.35
		var total_w := 0.0
		for k: String in weights:
			total_w += maxf(0.0, float(weights[k]))
		if total_w <= 0.001:
			continue
		var roll_w := rng.randf() * total_w
		var type_id := "karst_dendritic"
		for k: String in Catalog.IDS:
			var wk := maxf(0.0, float(weights.get(k, 0.0)))
			if wk <= 0.0:
				continue
			if roll_w < wk:
				type_id = k
				break
			roll_w -= wk
		var spec: Dictionary = Catalog.get_type(type_id)
		# Horizontal span budget so cave stays inside its macro-cell without cross-cell overlap.
		var horizontal_cap := cell_size * 0.68
		var l_min := float(spec.len_min)
		var l_max := float(spec.len_max)
		if type_id != "karst_shaft":
			l_max = minf(l_max, maxf(l_min, horizontal_cap))
		var quality := clampf(float(info.p_cave) / 0.36, 0.3, 1.0)
		var l_hi := lerpf(l_min, l_max, 0.35 + 0.65 * quality)
		var length_m := snappedf(rng.randf_range(l_min, maxf(l_min, l_hi)), 1.0)
		var s_min := float(spec.size_min)
		var s_max := float(spec.size_max)
		var s_hi := lerpf(s_min, s_max, 0.25 + 0.55 * quality)
		var size_m := snappedf(rng.randf_range(s_min, maxf(s_min, s_hi)), 0.5)
		var branch := snappedf(clampf(float(spec.branch_def) + rng.randf_range(-0.18, 0.18), 0.05, 1.0), 0.05)
		var heading := rng.randf_range(-PI, PI)
		if type_id == "sea_cave" and info.landform == "coast":
			# Generator _dir_h(h) = Vector3(cos(h), 0, sin(h)); aim from coast inward uphill along (gx, gz).
			var gx := surface_y_local(float(info.x) + 40.0, float(info.z), map) - surface_y_local(float(info.x) - 40.0, float(info.z), map)
			var gz := surface_y_local(float(info.x), float(info.z) + 40.0, map) - surface_y_local(float(info.x), float(info.z) - 40.0, map)
			heading = atan2(gz, gx)
		# Origin at evaluated sub-site so cave's own biome/lithology/landform match weights;
		# clamp to inner [0.20..0.80] band of macro-cell so path span stays inside cell.
		var ox := snappedf(clampf(float(info.x), base_rect.position.x + cell_size * 0.20, base_rect.end.x - cell_size * 0.20), 1.0)
		var oz := snappedf(clampf(float(info.z), base_rect.position.y + cell_size * 0.20, base_rect.end.y - cell_size * 0.20), 1.0)
		var d := {
			"type": type_id, "seed": rng.randi() % 1000000, "length": length_m, "size": size_m,
			"branching": branch, "heading": snappedf(heading, 0.000001),
			"origin_x": ox, "origin_z": oz, "gen_v": CAVE_GEN_VERSION,
		}
		out.append(d)
	return out


func materialize_from_descriptor(desc: Dictionary, map) -> Dictionary:
	# Reproduces exact pages on any peer given exact integer-quantized parameters and same map.relief.
	var cache := {}
	var hfn = func(x: float, z: float) -> float:
		var k := Vector2(x, z)
		if cache.has(k):
			return cache[k]
		var v: float = surface_y_local(x, z, map)
		cache[k] = v
		return v
	var gen = CaveGen.new()
	return gen.generate({
		"type": String(desc["type"]), "length": float(desc["length"]), "size": float(desc["size"]),
		"branching": float(desc["branching"]), "seed": int(desc["seed"]), "heading": float(desc["heading"]),
		"origin_x": float(desc["origin_x"]), "origin_z": float(desc["origin_z"]), "height_fn": hfn,
	})


const ReliefScript = preload("res://scripts/world/earth/earth_relief.gd")


func local_xz_for_direction(u_body: Vector3, map) -> Vector2:
	# Exact inverse of unit_body_direction: gnomonic tangent coordinates around map.anchor
	# so map.anchor * Vector3(x, SEA_R, z).normalized() == u_body (valid where local_up.y > 0.2).
	var u := u_body.normalized()
	var ul: Vector3 = map.anchor.transposed() * u
	var inv_y := 1.0 / maxf(0.15, ul.y)
	return Vector2(ul.x * float(map.SEA_R) * inv_y, ul.z * float(map.SEA_R) * inv_y)


func local_xz_for_lat_lon(lat_deg: float, lon_deg: float, map) -> Vector2:
	return local_xz_for_direction(Elev.direction(lat_deg, lon_deg), map)


func evaluate_global_fast(u: Vector3, dem) -> Dictionary:
	# Fast global regime evaluation for planet overview map: raw DEM sample (no procedural
	# triplanar octave jitter), coarse km-scale coast/slope. Point planner uses exact DEM.
	var raw_h := float(dem._sample(dem.fields.earth, dem._uv(u)))
	var h_msl := maxf(0.0, raw_h)
	var east := Vector3.UP.cross(u)
	if east.length_squared() < 1e-6:
		east = Vector3.RIGHT
	east = east.normalized()
	var north := u.cross(east).normalized()
	var r_m := 6371000.0
	var d_km := 1200.0
	var hx := float(dem._sample(dem.fields.earth, dem._uv((u * r_m + east * d_km).normalized())))
	var hz := float(dem._sample(dem.fields.earth, dem._uv((u * r_m + north * d_km).normalized())))
	var grad := Vector2(maxf(0.0, hx) - h_msl, maxf(0.0, hz) - h_msl).length() / d_km
	var slope_deg := rad_to_deg(atan(grad))
	var near_sea := false
	if h_msl > 0.0 and h_msl < 450.0:
		for dv: Vector3 in [east, -east, north, -north]:
			if float(dem._sample(dem.fields.earth, dem._uv((u * r_m + dv * 3500.0).normalized()))) <= 0.0:
				near_sea = true
				break
	return evaluate_site(u, h_msl, h_msl - 969.0, slope_deg, near_sea, 500000.0 + u.x * 10000.0, u.z * 10000.0, true)


func plan_biome_cave_at_target(target_lat: float, target_lon: float, map, allowed_types: Array = [], required_lith: String = "", required_landform = "", local_place_near_spawn := true, max_attempts := 80, tag := "", search_radius_deg := 0.05, required_czone: Array = []) -> Dictionary:
	# Evaluates the exact planet target (lat, lon) on real Earth DEM + lithology + climate
	# rules. Each macro-cell on planet has its own deterministic roll from SHA256(world_seed,
	# lat/lon cell key) so repeating the same target with same world_seed is identical.
	# If local_place_near_spawn == true, geometry parameters (type, length, size, branching,
	# cave RNG seed) are chosen by that target planet cell's biome rules while origin_x/z
	# are placed on a suitable local chart slope near spawn (stand uses local chart centred
	# at spawn; a regional server chart anchored at target_lat/lon would place at local
	# origin of that chart instead).
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_from_parts(["target-cell", planet_id, world_seed, snappedf(target_lat, 0.5), snappedf(target_lon, 0.5), tag, CAVE_GEN_VERSION])
	var info_t: Dictionary = {}
	var weights := {}
	var tw_sum := 0.0
	var p_eff := 0.0
	var lat_c := target_lat
	var lon_c := target_lon
	var found_roll := false
	var tries_done := 0
	for attempt in range(maxi(1, max_attempts)):
		tries_done += 1
		var d_lat := 0.0
		var d_lon := 0.0
		if attempt > 0 or search_radius_deg < 0.04:
			d_lat = rng.randf_range(-search_radius_deg, search_radius_deg)
			d_lon = rng.randf_range(-search_radius_deg, search_radius_deg) / maxf(0.3, cos(deg_to_rad(target_lat)))
		lat_c = clampf(target_lat + d_lat, -87.0, 87.0)
		lon_c = wrapf(target_lon + d_lon, -180.0, 180.0)
		var u_t := Elev.direction(lat_c, lon_c)
		info_t = inspect_direction(u_t, map)
		if required_lith != "" and String(info_t.lithology) != required_lith:
			continue
		if required_landform is String and required_landform != "" and String(info_t.landform) != String(required_landform):
			continue
		if required_landform is Array and not required_landform.is_empty() and not (String(info_t.landform) in required_landform):
			continue
		if not required_czone.is_empty() and not (String(info_t.climate_zone) in required_czone):
			continue
		weights = (info_t.weights as Dictionary).duplicate()
		if not allowed_types.is_empty():
			var filtered := {}
			for k: String in weights:
				if String(k) in allowed_types:
					filtered[k] = float(weights[k])
			weights = filtered
		tw_sum = 0.0
		for k: String in weights:
			tw_sum += maxf(0.0, float(weights[k]))
		p_eff = float(info_t.p_cave)
		if not allowed_types.is_empty() and tw_sum > 0.0:
			var orig_sum := float(info_t.weight_sum)
			p_eff = clampf(float(info_t.p_cave) * maxf(0.35, tw_sum / maxf(0.001, orig_sum)) * 2.0, 0.0, 0.85)
		if tw_sum <= 0.0001 or p_eff <= 0.0:
			continue
		if rng.randf() <= p_eff:
			found_roll = true
			break
	if not found_roll:
		return {
			"found": false, "p_cave_local": p_eff,
			"biome": String(info_t.get("biome", "")), "biome_ru": String(info_t.get("biome_ru", "")),
			"lithology": String(info_t.get("lithology", "")), "lithology_ru": String(info_t.get("lithology_ru", "")),
			"landform": String(info_t.get("landform", "")), "attempts": tries_done,
		}
	var type_id := String(allowed_types[0]) if not allowed_types.is_empty() else "karst_dendritic"
	if allowed_types.is_empty():
		var rw := rng.randf() * tw_sum
		for k2: String in Catalog.IDS:
			var wk := maxf(0.0, float(weights.get(k2, 0.0)))
			if wk <= 0.0:
				continue
			if rw < wk:
				type_id = k2
				break
			rw -= wk
	elif allowed_types.size() > 1:
		var rw2 := rng.randf() * tw_sum
		for k3: String in allowed_types:
			var w3 := maxf(0.0, float(weights.get(String(k3), 0.0)))
			if rw2 < w3:
				type_id = String(k3)
				break
			rw2 -= w3
	var spec: Dictionary = Catalog.get_type(type_id)
	var l_min := float(spec.len_min)
	var l_max := float(spec.len_max)
	if type_id != "karst_shaft":
		l_max = minf(l_max, 210.0) # keep studio showcase compact & readable in cross-section
	var l_hi := lerpf(l_min, l_max, 0.45)
	var length_m := snappedf(rng.randf_range(l_min, maxf(l_min, l_hi)), 1.0)
	var s_min := float(spec.size_min)
	var s_max := float(spec.size_max)
	var size_m := snappedf(rng.randf_range(s_min, lerpf(s_min, s_max, 0.7)), 0.5)
	var branch := snappedf(clampf(float(spec.branch_def) + rng.randf_range(-0.15, 0.15), 0.05, 1.0), 0.05)
	var heading := rng.randf_range(-PI, PI)
	var ox := float(info_t.x)
	var oz := float(info_t.z)
	if local_place_near_spawn:
		# Pick a local studio site in ring 360..1350 m around spawn with matching slope:
		var best_local := Vector2(600.0, 300.0)
		var best_score := -1e9
		var start_ang := rng.randf() * TAU
		for ri in range(6):
			var rad := 380.0 + float(ri) * 160.0
			for ai in range(16):
				var ang := start_ang + float(ai) * TAU / 16.0
				var lx := cos(ang) * rad
				var lz := -60.0 + sin(ang) * rad
				if _is_protected_zone(lx, lz):
					continue
				var gy := surface_y_local(lx, lz, map)
				if gy < -900.0:
					continue # below sea (ocean water level)
				var gx := (surface_y_local(lx + 20.0, lz, map) - surface_y_local(lx - 20.0, lz, map)) / 40.0
				var gz := (surface_y_local(lx, lz + 20.0, map) - surface_y_local(lx, lz - 20.0, map)) / 40.0
				var sl_deg := rad_to_deg(atan(Vector2(gx, gz).length()))
				var sc := -absf(Vector2(lx, lz + 60.0).length() - 700.0) * 0.02
				if type_id in ["sea_cave", "aeolian_alcove"]:
					# Steep local face for portal grottos.
					sc += clampf(sl_deg, 0.0, 40.0) * 1.6
					# Aim cave inward (uphill) so mouth opens on downhill cliff.
					if Vector2(gx, gz).length_squared() > 0.001:
						heading = atan2(gz, gx)
				elif type_id in ["talus_boulder", "tectonic_fissure"]:
					sc += clampf(sl_deg, 0.0, 35.0) * 0.8
				elif type_id == "karst_shaft" or type_id == "lava_tube":
					# Gentle or moderate slope for skylights / collapse funnel visibility.
					sc -= absf(sl_deg - 12.0)
				else:
					sc -= absf(sl_deg - 15.0) * 0.5
				if sc > best_score:
					best_score = sc
					best_local = Vector2(lx, lz)
		ox = snappedf(best_local.x, 1.0)
		oz = snappedf(best_local.y, 1.0)
	var d := {
		"type": type_id, "seed": rng.randi() % 1000000, "length": length_m, "size": size_m,
		"branching": branch, "heading": snappedf(heading, 0.000001),
		"origin_x": ox, "origin_z": oz, "gen_v": CAVE_GEN_VERSION,
	}
	return {
		"found": true, "descriptor": d, "wire": descriptor_to_wire(d),
		"attempts": tries_done, "p_cave_local": p_eff,
		"target_lat_deg": lat_c, "target_lon_deg": lon_c,
		"biome": String(info_t.biome), "biome_ru": String(info_t.biome_ru),
		"climate_zone": String(info_t.climate_zone),
		"lithology": String(info_t.lithology), "lithology_ru": String(info_t.lithology_ru),
		"landform": String(info_t.landform), "elevation_m": float(info_t.elevation_m),
		"origin_x": ox, "origin_z": oz,
	}


func generate_cell_pages(cell: Vector2i, map, cell_size := DEFAULT_CELL_SIZE_M) -> Dictionary:
	# Returns {"descriptors": [...], "features": [cave_data...], "pages": merged} for local testing/stand.
	var descs := plan_cell(cell, map, cell_size)
	var features := []
	var merged := {}
	for d: Dictionary in descs:
		var r: Dictionary = materialize_from_descriptor(d, map)
		features.append(r)
		for chunk: Vector3i in r.pages:
			if not merged.has(chunk):
				merged[chunk] = []
			var arr: Array = merged[chunk]
			for mm: Vector3 in r.pages[chunk]:
				arr.append(mm)
	# Sort and dedupe merged pages deterministically.
	for chunk: Vector3i in merged:
		var raw: Array = merged[chunk]
		var uniq := {}
		for mm: Vector3 in raw:
			uniq[Vector3i(mm)] = true
		var keys := uniq.keys()
		keys.sort()
		var clean := []
		for k: Vector3i in keys:
			clean.append(Vector3(k))
		merged[chunk] = clean
	return {"descriptors": descs, "features": features, "pages": merged}
