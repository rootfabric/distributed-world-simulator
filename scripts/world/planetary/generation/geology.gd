extends RefCounted
## Body-independent rock column and cave suitability. Coefficients are gameplay parameters.
const DRY_TYPES := ["lava_tube", "tectonic_fissure", "talus_boulder"]


static func valid(p: Dictionary) -> bool:
	if not p.get("geology") is Dictionary:
		return false
	for k in ["volcanism", "fracturing", "cave_density", "mantle_m"]:
		var v = p.geology.get(k)
		if typeof(v) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(v) or v < 0:
			return false
		if v > (20 if k == "mantle_m" else 1):
			return false
	if p.geology.has("provinces"):
		var types = p.geology.provinces
		var span = p.geology.get("province_m")
		if p.source != "procedural" or not types is Array or types.is_empty():
			return false
		if typeof(span) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(span) or span < 1:
			return false
		for kind in types:
			if not kind is String or kind.is_empty():
				return false
	return true


static func mantle(settings: Dictionary, steep: float, wet: float, ice: float, dune: float, airless: bool) -> float:
	var thickness: float = settings.mantle_m * (1.0 - steep * 0.94)
	if not airless:
		thickness *= 0.35 + wet + 1.4 * ice + dune
	return thickness


static func sample(p: Dictionary, _up: Vector3, inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var site: Dictionary = inputs.site
	var climate: Dictionary = inputs.climate
	var terrain: Dictionary = inputs.terrain
	var cover: Dictionary = inputs.land_cover
	var settings: Dictionary = p.geology
	var airless: bool = climate.source == "airless"
	var steep := smoothstep(8.0, 43.0, terrain.slope_deg)
	var broken := clampf(settings.fracturing * (0.35 + steep + terrain.ridge_weight)
		+ 0.4 * smoothstep(0, 5, absf(terrain.crater_m)), 0, 1)
	var wet: float = climate.moisture
	var ice: float = maxf(cover.snow_ice, 0.0)
	if cover.snow_ice < 0 and not airless:
		ice = (1.0 - smoothstep(-10.0, 0.0, climate.warm_month_c)) * smoothstep(0.0, 40.0, climate.precip_mm_year)
	var rock: String = site.lithology
	if rock == "regolith":
		rock = "basalt"
	var top := "regolith" if airless else "soil"
	if not airless and ice > 0.55:
		top = "ice"
	elif not airless and terrain.dune_weight > 0.4:
		top = "sand"
	var thickness := mantle(settings, steep, wet, ice, terrain.dune_weight, airless)
	var column := {"surface": top, "cover_m": thickness, "fractured_m": 0.4 + 4.0 * broken,
		"bedrock": rock, "fracturing": broken, "weights": {}, "p_cave": 0.0}
	if not inputs.geography.land or site.get("protected", false):
		return column
	var w: Dictionary = column.weights
	# Preserve Earth regional biases only for mechanisms permitted at this location.
	var prior: Dictionary = site.get("regional_weights", {})
	w.tectonic_fissure = (1.0 + float(prior.get("tectonic_fissure", 0))) * broken
	w.talus_boulder = (1.5 + float(prior.get("talus_boulder", 0))) * steep * broken
	if rock == "basalt":
		w.lava_tube = settings.volcanism * (3.0 + float(prior.get("lava_tube", 0))) * (1.0 - 0.7 * steep)
	if not airless and climate.warm_month_c > -5.0:
		if rock == "limestone" and wet > 0.15:
			w.karst_dendritic = (3.0 + float(prior.get("karst_dendritic", 0))) * wet
			w.karst_labyrinth = (1.5 + float(prior.get("karst_labyrinth", 0))) * wet * (1.0 - steep)
			w.karst_shaft = (1.0 + float(prior.get("karst_shaft", 0))) * steep * wet
		if rock == "clay" and wet > 0.12:
			w.suffosion_pipe = (3.0 + float(prior.get("suffosion_pipe", 0))) * wet
		if rock == "sandstone" and ice < 0.2 and climate.aridity > 0.45:
			w.aeolian_alcove = (2.0 + float(prior.get("aeolian_alcove", 0))) * climate.aridity
		if ice > 0.55:
			w.glacier_moulin = 6.0 * ice
		if site.get("landform") == "coast":
			w.sea_cave = 4.0 + float(prior.get("sea_cave", 0))
	var total := 0.0
	for weight in w.values():
		total += weight
	if total > 0:
		var chance: float = site.get("regional_probability", 0.04 + 0.1 * broken)
		if rock == "basalt" and p.has("lava_probability"):
			chance = maxf(chance, p.lava_probability * settings.volcanism)
		column.p_cave = clampf(chance * settings.cave_density * minf(total, 1.0), 0, 0.6)
	return column


static func stratum(column: Dictionary, depth: float) -> String:
	if depth < column.cover_m:
		return column.surface
	if depth < column.cover_m + column.fractured_m:
		return "fractured_" + String(column.bedrock)
	return column.bedrock
