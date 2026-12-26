extends RefCounted
## Reference providers for body-fixed queries. No world writes or physics.
const Habitat = preload("habitat.gd")
const Geology = preload("geology.gd")
const Generator = preload("body_generator.gd")
const EarthMap = preload("res://scripts/world/earth/earth_voxel_map.gd")
const Chart = preload("res://scripts/world/moon_range/chart.gd")
const Planner = preload("res://scripts/world/planetary/caves/cave_biome_selector.gd")
const PROFILES := "res://config/generation/body_profiles.v1.json"

var _earth: EarthMap
var _planner: Planner
var _moon: Chart
var _noise: FastNoiseLite
var _province: FastNoiseLite


static func earth_overlay(key: String) -> Dictionary:
	var profile: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PROFILES)).earth
	profile.terrain.local_relief = 1.0
	profile.terrain.overlay_m = 3.0
	profile.terrain.overlay_start_m = 4000.0
	profile.relief_mode = key.get_slice(" ", 0)
	profile.seed = key.get_slice(" ", 1).to_int()
	return profile


static func create(profile: Dictionary) -> Generator:
	var generator := Generator.new()
	var source := new()
	if not Habitat.valid(profile) or not Geology.valid(profile) or not generator.configure(profile) or not source._setup(profile):
		return null
	var fields := preload("climate_fields.gd").new()
	var coverage := preload("land_cover.gd").new()
	if not fields.setup(profile) or not coverage.setup(profile) or not generator.forest.setup(profile):
		return null
	generator.terrain = preload("terrain.gd").new()
	if not generator.terrain.setup(profile, source, fields, coverage):
		return null
	generator.add_layer("terrain", ["geography"], generator.terrain.sample)
	generator.add_layer("geography", [], source.geography)
	generator.add_layer("climate", ["geography"], fields.sample)
	generator.add_layer("site", ["geography", "climate", "land_cover", "terrain"], source.site)
	generator.add_layer("land_cover", ["geography", "climate"], coverage.sample)
	generator.add_layer("cover", ["site", "land_cover", "climate"], source.cover)
	generator.add_layer("geology", ["site", "climate", "geography", "land_cover", "terrain"], Geology.sample)
	generator.add_layer("regional_cover", ["geography", "climate", "land_cover"], coverage.blended)
	generator.add_layer("habitat", ["site", "terrain", "geology", "geography", "climate", "regional_cover", "cover"], Habitat.sample)
	generator.add_layer("forest", ["habitat", "terrain", "climate"], generator.forest.sample)
	generator.add_layer("caves", ["geology"], preload("cave_layer.gd").plan)
	return generator if generator.compile_layers() else null


func _setup(p: Dictionary) -> bool:
	var level = p.get("cave_level")
	if not _number(level) or level != int(level) or level < 0 or level > 28:
		return false
	if not p.get("vegetation_catalog", "") is String:
		return false
	match p.get("source"):
		"earth":
			var key := "%s %d" % [p.get("relief_mode", ""), p.seed]
			if p.radius_m != EarthMap.RADIUS or not EarthMap.Elevation.Relief.valid(key):
				return false
			_earth = EarthMap.new()
			_planner = Planner.new()
			if not _planner.setup(int(p.seed), p.body_id):
				return false
			_planner.warm_dem(_earth)
			_earth.relief = EarthMap.Elevation.Relief.new(key)
		"lunar":
			if p.radius_m != Chart.MOON_RADIUS:
				return false
			_moon = Chart.new()
		"procedural":
			var required := ["relief_m", "wavelength_m", "lava_probability"]
			if p.get("climate") is Dictionary and p.climate.get("source") == "airless":
				required.append_array(["equator_c", "polar_drop_c"])
			for field in required:
				if not _number(p.get(field)):
					return false
			if "polar_drop_c" in required and p.polar_drop_c < 0:
				return false
			if p.relief_m < 0 or p.relief_m >= p.radius_m or p.wavelength_m < 1:
				return false
			if p.lava_probability < 0 or p.lava_probability > 1:
				return false
			if not p.get("rock") is String or p.rock.is_empty():
				return false
			_noise = FastNoiseLite.new()
			if p.geology.has("provinces"):
				_province = FastNoiseLite.new()
				_province.seed = int(p.seed) ^ 0x561713
				_province.frequency = 1.0 / p.geology.province_m
			_noise.seed = int(p.seed)
			_noise.frequency = 1.0 / p.wavelength_m
		_:
			return false
	return true


static func _number(value) -> bool:
	return typeof(value) in [TYPE_FLOAT, TYPE_INT] and is_finite(value)


func rock_at(up: Vector3, p: Dictionary) -> String:
	if _earth != null:
		return _planner.lithology_at(up)
	if _province != null:
		var types: Array = p.geology.provinces
		var value := smoothstep(-0.5, 0.5, _province.get_noise_3dv(up * p.radius_m))
		return types[mini(types.size() - 1, floori(value * types.size()))]
	return "regolith" if _moon != null else p.rock


func protected_zone(up: Vector3, p: Dictionary, margin: float) -> bool:
	if _earth != null:
		return up.distance_to(_earth._dem.pad_center) * p.radius_m <= _planner.protect_pad_radius_m + margin
	if _moon != null:
		return up.distance_to(Chart.SITE.y) * p.radius_m <= 300.0 + margin
	return false


func detail_mask(up: Vector3, p: Dictionary) -> float:
	if _earth != null:
		var r: float = _planner.protect_pad_radius_m
		if p.terrain.has("overlay_m"):
			r = maxf(r, p.terrain.get("overlay_start_m", 0.0))
		return smoothstep(r, r + 350.0, up.distance_to(_earth._dem.pad_center) * p.radius_m)
	if _moon != null:
		return smoothstep(300.0, 650.0, up.distance_to(Chart.SITE.y) * p.radius_m)
	return 1.0


func sea_level(p: Dictionary) -> float:
	return p.climate.sea_level_m if p.climate.source == "procedural" else 0.0


func base_height(up: Vector3, p: Dictionary) -> float:
	if _earth != null:
		if p.terrain.has("overlay_m"):
			return _earth._dem.get_surface_height(up)
		var blend := detail_mask(up, p)
		if blend <= 0.0:
			return _earth._dem.get_surface_height(up)
		var dem_height: float = _earth._dem.get_surface_height(up, false)
		if blend >= 1.0:
			return dem_height
		return lerpf(_earth._dem.get_surface_height(up), dem_height, blend)
	if _moon != null:
		return _moon.get_surface_height(up)
	return p.relief_m * _noise.get_noise_3dv(up * p.radius_m)


func geography(p: Dictionary, up: Vector3, _inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var h: float = base_height(up, p)
	var airless: bool = p.climate.source == "airless"
	var sea := sea_level(p)
	var geo := {"elevation_m": h, "sea_level_m": sea, "land": airless or h > sea,
		"latitude_deg": rad_to_deg(asin(clampf(up.y, -1, 1))), "longitude_deg": rad_to_deg(atan2(-up.z, up.x))}
	if airless:
		geo.reference_temp_c = _moon.get_surface_state(up, 0.0).temperature_c if _moon != null else p.equator_c - p.polar_drop_c * absf(up.y)
	return geo


func site(p: Dictionary, up: Vector3, inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var climate: Dictionary = inputs.climate
	if _earth != null:
		climate["tree_fraction"] = inputs.land_cover.trees
		var info := _planner.inspect_direction(up, _earth, climate, inputs.terrain)
		var protected: bool = up.distance_to(_earth._dem.pad_center) * p.radius_m < _planner.protect_pad_radius_m
		if protected:
			info.p_cave = 0.0
		# Drop chart-local placeholders used by the lab's global map preview.
		for field in ["x", "z", "local_y"]:
			info.erase(field)
		info.protected = protected
		info.regional_weights = info.weights
		info.regional_probability = info.p_cave
		for field in ["weights", "p_cave", "weight_sum"]:
			info.erase(field)
		return info
	var h: float = inputs.terrain.elevation_m
	var slope: float = inputs.terrain.slope_deg
	var rock := rock_at(up, p)
	var biome := "barren"
	if _moon != null:
		biome = "regolith"
	elif not inputs.geography.land:
		biome = "ocean"
	elif climate.moisture >= 0.1:
		biome = "cold" if climate.temp_c < 0 else "temperate"
	var landform := "interior"
	if climate.source != "airless" and inputs.geography.land and h - inputs.geography.sea_level_m < 150:
		for axis in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
			var v: Vector3 = axis * minf(0.03, 4200.0 / p.radius_m)
			if minf(base_height((up + v).normalized(), p), base_height((up - v).normalized(), p)) <= inputs.geography.sea_level_m:
				landform = "coast"
				break
	return {"elevation_m": h, "slope_deg": slope, "biome": biome, "moisture": climate.moisture,
		"landform": landform,
		"temp_c": climate.temp_c, "lithology": rock,
		"protected": detail_mask(up, p) == 0.0}


func cover(p: Dictionary, _up: Vector3, inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var s: Dictionary = inputs.site
	var catalog: String = p.get("vegetation_catalog", "")
	var counts: Dictionary = inputs.land_cover
	var viable: bool = s.biome != "ocean" and _moon == null and not catalog.is_empty()
	viable = viable and s.moisture > 0.1 and inputs.climate.warm_month_c > 0
	viable = viable and counts.snow_ice < 0.9 and counts.bare < 0.95
	viable = viable and s.slope_deg < 45.0 and not s.get("protected", false)
	if _earth != null:
		viable = viable and s.biome_code not in [Planner.BIOME_OCEAN, Planner.BIOME_INLAND_WATER, Planner.BIOME_DESERT]
	return {"catalog": catalog, "eligible": viable, "tree_fraction": maxf(0, counts.trees) if viable else 0.0}
