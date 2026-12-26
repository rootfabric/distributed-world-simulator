extends RefCounted
## Climate envelopes are continuous. The dominant name is for inspection only.
static func sample(_p: Dictionary, up: Vector3, d: Dictionary, _cell: Dictionary) -> Dictionary:
	var g: Dictionary = d.geology
	var t: Dictionary = d.terrain
	var c: Dictionary = d.climate
	var cover: Dictionary = d.land_cover
	var airless: bool = c.source == "airless"
	var water: bool = not d.geography.land or (not airless and t.elevation_m <= d.geography.sea_level_m) or d.site.biome in ["ocean", "river_or_lake"]
	var light := clampf(0.65 + 0.35 * t.normal.dot(Vector3.UP * -up.y) - 0.3 * (1 - t.normal.dot(up)), 0, 1)
	var steep := smoothstep(12, 42, t.slope_deg)
	var scree: float = g.fracturing * smoothstep(9, 34, t.slope_deg) * (1 - smoothstep(40, 59, t.slope_deg))
	var h := {"biome": "water" if water else "barren", "weights": {}, "soil": g.surface,
		"light": light, "trees": 0.0, "understory": 0.0, "stones": 0.0, "scree": 0.0}
	if water or d.site.get("protected", false):
		return h
	if g.surface != "ice":
		h.scree = scree
		h.stones = (0.02 + 0.19 * g.fracturing + 0.2 * maxf(0, cover.bare) + scree * 0.6) * (1 - smoothstep(48, 65, t.slope_deg))
	if airless:
		return h
	var wet := clampf(c.moisture + 0.1 * (0.65 - light) - steep * 0.13, 0, 1)
	var ice := 1.0 if g.surface == "ice" else maxf(0, cover.snow_ice)
	var high := smoothstep(1600, 3600, t.elevation_m - d.geography.sea_level_m)
	var alpine := maxf(steep, high * (1 - smoothstep(6, 17, c.warm_month_c)))
	var cold := 1.0 - smoothstep(4, 12, c.warm_month_c)
	var dry := maxf(1 - smoothstep(0.08, 0.32, wet), maxf(0, cover.bare))
	var canopy := clampf(cover.trees if cover.trees >= 0 else smoothstep(0.3, 0.75, wet), 0, 1)
	var forest := canopy * smoothstep(0.1, 0.32, wet)
	var boreal := 1.0 - smoothstep(0, 9, c.temp_c)
	var tropical := smoothstep(16, 23, c.temp_c)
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
	if d.cover.eligible and g.surface == "soil":
		var roots := smoothstep(0.04, 0.38, g.cover_m) * (1 - scree) * (0.6 + 0.6 * light)
		h.trees = green * forest * roots * (1 - smoothstep(0.08, 0.25, ice)) * (1 - smoothstep(18, 36, t.slope_deg))
		h.understory = (green + 0.23 * rest * cold) * roots * smoothstep(0, 7, c.warm_month_c)
	return h
