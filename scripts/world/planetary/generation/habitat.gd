extends RefCounted
## Continuous potential habitat. The dominant name never gates placement.
const RANGES := {
	"treeline_m": [1, 1000000], "transition_m": [1, 1000000],
	"root_depth_m": [0.01, 100], "diffuse": [0, 1], "irradiance": [0, 10],
	"thermal_offset_c": [-200, 200], "max_slope_deg": [5, 85]
}


static func valid(p: Dictionary) -> bool:
	var settings = p.get("habitat", {})
	if not settings is Dictionary:
		return false
	for key in settings:
		var v = settings[key]
		if key == "fixed_star":
			if not v is Array or v.size() != 3:
				return false
			for component in v:
				if typeof(component) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(component) or absf(component) > 1:
					return false
			if Vector3(v[0], v[1], v[2]).length() < 0.00001:
				return false
		elif not RANGES.has(key) or typeof(v) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(v):
			return false
		elif v < RANGES[key][0] or v > RANGES[key][1]:
			return false
	return true


static func exposure(settings: Dictionary, up: Vector3, normal: Vector3) -> float:
	# Daily mean positive incidence relative to a horizontal equatorial site.
	var beam := Vector2(normal.x, normal.z).length()
	if settings.has("fixed_star"):
		var star: Array = settings.fixed_star
		beam = maxf(0, normal.dot(Vector3(star[0], star[1], star[2]).normalized()))
	var sky := 0.5 * (1 + up.dot(normal))
	return clampf(settings.get("irradiance", 1.0) * lerpf(beam, sky, settings.get("diffuse", 0.32)), 0, 1)


static func sample(p: Dictionary, up: Vector3, d: Dictionary, _cell: Dictionary) -> Dictionary:
	var settings: Dictionary = p.get("habitat", {})
	var g: Dictionary = d.geology
	var t: Dictionary = d.terrain
	var c: Dictionary = d.climate
	var cover: Dictionary = d.regional_cover
	var airless: bool = c.source == "airless"
	var altitude: float = t.elevation_m - d.geography.sea_level_m
	var water: bool = not d.geography.land or (not airless and altitude <= 0) or d.site.biome in ["ocean", "river_or_lake"]
	var light := exposure(settings, up, t.normal)
	var steep := smoothstep(12, 42, t.slope_deg)
	var scree: float = g.fracturing * smoothstep(9, 34, t.slope_deg) * (1 - smoothstep(40, 59, t.slope_deg))
	var h := {"biome": "water" if water else "barren", "weights": {}, "soil": g.surface,
		"light": light, "trees": 0.0, "understory": 0.0, "stones": 0.0, "scree": 0.0,
		"roots": 0.0, "open_ground": 0.0}
	if water or d.site.get("protected", false):
		return h
	if g.surface != "ice":
		h.scree = scree
		h.stones = (0.02 + 0.19 * g.fracturing + 0.2 * cover.bare + scree * 0.6) * (1 - smoothstep(48, 65, t.slope_deg))
	if airless:
		return h
	var offset: float = settings.get("thermal_offset_c", 0)
	var warm: float = c.warm_month_c + offset
	var mean: float = c.temp_c + offset
	var wet := clampf(c.moisture + 0.12 * (0.65 - light) - steep * 0.13, 0, 1)
	var ice: float = cover.snow_ice
	var line: float = settings.get("treeline_m", 2700.0)
	var band: float = settings.get("transition_m", 900.0)
	var high := smoothstep(line - band, line + band, altitude)
	var alpine := 1 - (1 - steep) * (1 - high)
	var cold := 1.0 - smoothstep(4, 12, warm)
	var dry: float = 1 - smoothstep(0.08, 0.32, wet) * (1 - cover.bare)
	var canopy := clampf(cover.trees, 0, 1)
	var forest := canopy * smoothstep(0.1, 0.32, wet)
	var boreal := 1.0 - smoothstep(0, 9, mean)
	var tropical := smoothstep(16, 23, mean)
	var rest := (1 - ice) * (1 - alpine)
	var green := rest * (1 - cold) * (1 - dry)
	h.weights = {"ice": ice, "alpine": (1 - ice) * alpine, "tundra": rest * cold,
		"desert": rest * (1 - cold) * dry, "steppe": green * (1 - forest),
		"taiga": green * forest * boreal, "tropical": green * forest * tropical,
		"temperate": green * forest * (1 - tropical - boreal)}
	var best := -1.0
	for name in h.weights:
		if h.weights[name] > best:
			best = h.weights[name]
			h.biome = name
	if d.cover.catalog.is_empty() or g.surface in ["ice", "regolith"]:
		return h
	var limit: float = settings.get("max_slope_deg", 36.0)
	var depth: float = settings.get("root_depth_m", 0.38)
	var sand := smoothstep(0.05, 0.4, t.dune_weight)
	var soil := (1 - sand) * (1 - scree) * (1 - smoothstep(0.15, 0.55, ice))
	var thickness: float = g.cover_m
	if cover.has("ice_edge"):
		soil *= 1 - smoothstep(0, 0.25, cover.ice_edge)
		thickness = preload("geology.gd").mantle(p.geology, smoothstep(8, 43, t.slope_deg),
			c.moisture, ice, t.dune_weight, false)
	var roots := smoothstep(0.1, 1.0, thickness / depth) * soil
	var slope := 1 - smoothstep(0.5 * limit, limit, t.slope_deg)
	h.roots = roots
	h.trees = green * forest * roots * slope * smoothstep(0.08, 0.83, light)
	# Temperate Earth woodland. Keep zero suitability and real clearings intact.
	if p.get("body_id") == "earth":
		var lat := absf(up.y)
		var belt := smoothstep(0.54,0.68,lat) * (1.0-smoothstep(0.81,0.9,lat))
		h.trees = 1.0 - pow(1.0-h.trees,1.0+2.8*belt)
	var shallow := smoothstep(0, 0.45, thickness / depth) * soil
	var meadow: float = green + 0.23 * rest * cold + 0.19 * h.weights.alpine * (1 - dry)
	h.understory = meadow * shallow * smoothstep(0, 7, warm) * smoothstep(0.02, 0.62, light) * (1 - steep)
	h.open_ground = light * (1 - h.trees)
	return h
