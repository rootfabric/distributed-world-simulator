extends RefCounted
## Reference providers for body-fixed queries. No world writes or physics.
const Generator = preload("body_generator.gd")
const EarthMap = preload("res://scripts/world/earth/earth_voxel_map.gd")
const Chart = preload("res://scripts/world/moon_range/chart.gd")
const Planner = preload("res://scripts/world/planetary/caves/cave_biome_selector.gd")
const PROFILES := "res://config/generation/body_profiles.v1.json"

var _earth: EarthMap
var _planner: Planner
var _moon: Chart
var _noise: FastNoiseLite


static func create(profile: Dictionary) -> Generator:
	var generator := Generator.new()
	var source := new()
	if not generator.configure(profile) or not source._setup(profile):
		return null
	generator.add_layer("site", [], source.site)
	generator.add_layer("cover", ["site"], source.cover)
	generator.add_layer("caves", ["site"], preload("cave_layer.gd").plan)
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
			for field in ["relief_m", "wavelength_m", "equator_c", "polar_drop_c", "moisture", "lava_probability"]:
				if not _number(p.get(field)):
					return false
			if p.relief_m < 0 or p.relief_m >= p.radius_m or p.wavelength_m <= 0 or p.polar_drop_c < 0:
				return false
			if p.moisture < 0 or p.moisture > 1 or p.lava_probability < 0 or p.lava_probability > 1:
				return false
			if not p.get("rock") is String or p.rock.is_empty():
				return false
			_noise = FastNoiseLite.new()
			_noise.seed = int(p.seed)
			_noise.frequency = 1.0 / p.wavelength_m
		_:
			return false
	return true


static func _number(value) -> bool:
	return typeof(value) in [TYPE_FLOAT, TYPE_INT] and is_finite(value)


func _height(up: Vector3, p: Dictionary) -> float:
	if _moon != null:
		return _moon.get_surface_height(up)
	return p.relief_m * _noise.get_noise_3dv(up * p.radius_m)


func site(p: Dictionary, up: Vector3, _inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	if _earth != null:
		var info := _planner.inspect_direction(up, _earth)
		var protected: bool = up.distance_to(_earth._dem.pad_center) * p.radius_m < _planner.protect_pad_radius_m
		if protected:
			info.p_cave = 0.0
		# Drop chart-local placeholders used by the lab's global map preview.
		for field in ["x", "z", "local_y"]:
			info.erase(field)
		info.protected = protected
		return info
	var h := _height(up, p)
	var east := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var step := minf(30.0, p.radius_m * 0.001)
	var gradient := Vector2.ZERO
	for i in 2:
		var tangent := east if i == 0 else up.cross(east)
		gradient[i] = (_height((up + tangent * step / p.radius_m).normalized(), p) - h) / step
	var slope := rad_to_deg(atan(gradient.length()))
	if _moon != null:
		return {"elevation_m": h, "slope_deg": slope, "biome": "regolith", "moisture": 0.0,
			"temp_c": _moon.get_surface_state(up, 0.0).temperature_c, "lithology": "regolith",
			"p_cave": 0.0, "weights": {}}
	var temperature: float = p.equator_c - p.polar_drop_c * absf(up.y)
	var biome := "barren" if p.moisture < 0.1 else ("cold" if temperature < 0 else "temperate")
	return {"elevation_m": h, "slope_deg": slope, "biome": biome, "moisture": p.moisture,
		"temp_c": temperature, "lithology": p.rock,
		"p_cave": p.lava_probability if p.rock == "basalt" else 0.0, "weights": {"lava_tube": 1.0}}


func cover(p: Dictionary, _up: Vector3, inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var s: Dictionary = inputs.site
	var catalog: String = p.get("vegetation_catalog", "")
	var viable: bool = _moon == null and not catalog.is_empty() and s.moisture > 0.1 and s.temp_c > -20.0
	viable = viable and s.slope_deg < 45.0 and not s.get("protected", false)
	if _earth != null:
		viable = viable and s.biome_code not in [Planner.BIOME_OCEAN, Planner.BIOME_INLAND_WATER, Planner.BIOME_DESERT]
	return {"catalog": catalog, "eligible": viable}
