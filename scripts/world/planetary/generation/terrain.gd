extends RefCounted
## Body-fixed morphology. Cached control nodes have no dependency on camera, LOD or visit order.
const OFFSETS := [Vector3i.ZERO, Vector3i.RIGHT, Vector3i.UP, Vector3i(1,1,0),
	Vector3i.BACK, Vector3i(1,0,1), Vector3i(0,1,1), Vector3i.ONE]
const HARDNESS := {"clay": 0.15, "sandstone": 0.45, "limestone": 0.65,
	"regolith": 0.35, "basalt": 0.88, "granite": 1.0}
const CACHE_LIMIT := 4096
var _source
var _climate
var _cover
var _profile: Dictionary
var _settings: Dictionary
var _noise := FastNoiseLite.new()
var _controls := {}
var _impacts := {}
var _radius: float
var _scale: float
var _local := 0.0
var _wind_axis := Vector3.ZERO


func setup(p: Dictionary, source, climate, cover) -> bool:
	if not p.get("terrain") is Dictionary:
		return false
	_profile = p.duplicate(true)
	_settings = _profile.terrain
	if _settings.has("overlay_m"):
		var limit = _settings.overlay_m
		if typeof(limit) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(limit) or limit <= 0:
			return false
	for key in ["intensity", "scale_m", "wind_deg", "impacts", "hardness"]:
		var value = _settings.get(key)
		if typeof(value) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(value):
			return false
		if key in ["intensity", "impacts", "hardness"] and (value < 0 or value > 1):
			return false
	var local = _settings.get("local_relief", 0.0)
	if typeof(local) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(local) or local < 0 or local > 1:
		return false
	_local = local
	var angle := deg_to_rad(_settings.wind_deg)
	_wind_axis = Vector3(cos(angle), 0, sin(angle))
	_radius = p.radius_m
	_scale = _settings.scale_m
	if _scale < 1 or _scale > _radius * 0.05 or absf(_settings.wind_deg) > 360:
		return false
	_source = source
	_climate = climate
	_cover = cover
	_noise.seed = int(p.seed) ^ 0x34a125
	_noise.frequency = 1.0
	_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	return true


## Evaluate discrete maps only at fixed nodes, then interpolate the response.
func _control(key: Vector3i) -> Vector4:
	if _controls.has(key):
		return _controls[key]
	var up := Vector3(key).normalized()
	var geo: Dictionary = _source.geography(_profile, up, {}, {})
	var climate: Dictionary = _climate.sample(_profile, up, {"geography": geo}, {})
	var cover: Dictionary = _cover.sample(_profile, up, {"geography": geo, "climate": climate}, {})
	var hardness := clampf(float(HARDNESS.get(_source.rock_at(up, _profile), 0.5)) + _settings.hardness - 0.5, 0, 1)
	# Measure regional grade across both sides; metre-scale texture must not create a mountain.
	var spacing := _scale * 4.0
	var h: float = geo.elevation_m
	var relief := 0.0
	for axis in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
		var v: Vector3 = axis * (spacing / _radius)
		var a: float = _source.base_height((up + v).normalized(), _profile)
		var b: float = _source.base_height((up - v).normalized(), _profile)
		relief += pow((a - b) / (2.0 * spacing), 2)
	var rugged := smoothstep(0.025, 0.25, sqrt(relief))
	var high := smoothstep(1.0, 5.0, (h - geo.sea_level_m) / _scale)
	var ice := maxf(0.0, cover.snow_ice)
	if cover.snow_ice < 0 and climate.source != "airless":
		ice = (1.0 - smoothstep(-10.0, 0.0, climate.warm_month_c)) * smoothstep(0.0, 40.0, climate.precip_mm_year)
	var canopy := maxf(0.0, cover.trees)
	var bare := maxf(0.0, cover.bare)
	var dry := 1.0 - smoothstep(0.12, 0.47, climate.moisture)
	var sand := dry * bare * (1.0 - rugged) * (1.0 - ice)
	if climate.source == "airless":
		sand = 0.0
	var ridges := maxf(rugged, high * 0.75) * (0.65 + 0.35 * hardness)
	# A glacier softens broad relief, but exposed ridges remain on steep flanks.
	ridges *= (1.0 - 0.92 * ice * (1.0 - rugged)) * (1.0 - 0.85 * sand)
	var plateau := smoothstep(0.1, 0.8, hardness) * (1.0 - rugged) * (1.0 - sand) * (1.0 - ice)
	plateau *= smoothstep(-0.3, 0.45, _noise.get_noise_3dv(up * (_radius / (_scale * 19.0))))
	var weights := Vector4(ridges, plateau, sand, (1.0 - canopy * 0.85) * (1.0 - ice * 0.8))
	if _controls.size() >= CACHE_LIMIT:
		_controls.clear()
	_controls[key] = weights
	return weights


func _weights(pos: Vector3) -> Vector4:
	var q := pos / (_scale * 2.0)
	var key := Vector3i(q.floor())
	var f := q - Vector3(key)
	f = f * f * (Vector3.ONE * 3.0 - 2.0 * f)
	var result := Vector4.ZERO
	for offset in OFFSETS:
		var w := (Vector3.ONE - (f - Vector3(offset)).abs())
		result += _control(key + offset) * (w.x * w.y * w.z)
	return result


## Jitter <= .18, projection <= .29 and outer rim <= .31 cell.
## Thus a centre outside the eight enclosing nodes cannot reach this point.
func _craters(pos: Vector3, spacing: float, band: int) -> float:
	var key := Vector3i((pos / spacing).floor())
	var delta := 0.0
	for offset in OFFSETS:
		var node: Vector3i = key + offset
		var cache_key := Vector4i(node.x, node.y, node.z, band)
		if not _impacts.has(cache_key):
			var rng := RandomNumberGenerator.new()
			rng.seed = hash([_noise.seed, cache_key])
			var centre := (Vector3(node) + Vector3(rng.randf(), rng.randf(), rng.randf()) * 0.36 - Vector3.ONE * 0.18) * spacing
			var radius := 0.0
			if absf(centre.length() - _radius) < spacing * 0.29 and rng.randf() < _settings.impacts:
				radius = spacing * rng.randf_range(0.085, 0.21)
			if _impacts.size() >= CACHE_LIMIT:
				_impacts.clear()
			_impacts[cache_key] = [centre.normalized() * _radius, radius]
		var impact: Array = _impacts[cache_key]
		if impact[1] <= 0.0:
			continue
		var d: float = pos.distance_to(impact[0]) / impact[1]
		if d < 1.45:
			var bowl := -0.28 * (1.0 - smoothstep(0.16, 1.0, d))
			var rim := 0.07 * smoothstep(0.77, 1.0, d) * (1.0 - smoothstep(1.0, 1.45, d))
			delta += impact[1] * (bowl + rim)
	return delta


## Project nearby jittered lattice nodes into the tangent plane. Each crescent
## fits within 0.8 cell of its node including jitter and radial displacement.
func _barchans(up: Vector3, p: Vector3) -> float:
	var across := up.cross(_wind_axis)
	var strength := smoothstep(0.05, 0.35, across.length())
	if strength == 0:
		return 0
	across = across.normalized()
	var wind := across.cross(up)
	var key := Vector3i(p.floor())
	var sand := 0.0
	for offset in OFFSETS:
		var node: Vector3 = Vector3(key + offset)
		var jitter := _noise.get_noise_3dv(node * 1.37)
		var d := p - node - Vector3(0.08, -0.09, 0.07) * jitter
		var influence := 1 - smoothstep(0.12, 0.38, absf(d.dot(up)))
		if influence <= 0:
			continue
		var side := d.dot(across) / (0.32 + 0.03 * jitter)
		if absf(side) >= 1:
			continue
		var along := d.dot(wind) - 0.24 * side * side
		var ramp := smoothstep(-0.31, 0.0, along)
		var slip := 1 - smoothstep(0.0, 0.13, along)
		sand += influence * ramp * slip * (1 - side * side)
	return sand * strength


## Metre-scale forms use the same continuous body frame as the control field.
## X = exposed rock, Y = incision depth, Z = wind-blown sand.
func _forms(up: Vector3, q: Vector3, w: Vector4, warp: float) -> Vector3:
	var p := q * 4.5
	var district := _noise.get_noise_3dv(p * 0.41 + Vector3(7, 2, 3))
	var contour := _noise.get_noise_3dv(p + Vector3.ONE * (0.12 * warp))
	var grit := _noise.get_noise_3dv(p * 6.3)
	var rock := maxf(w.x, w.y * 0.75) * smoothstep(-0.18, 0.35, district)
	var ledge := smoothstep(0.06, 0.21, contour + grit * 0.036)
	var outcrop := rock * ledge * (0.036 + 0.006 * grit)
	var cut := 0.0
	if _profile.climate.source != "airless":
		var channel := absf(contour + 0.06 * grit)
		var erosion := (1 - w.z) * smoothstep(-0.05, 0.36, -district)
		cut = erosion * (1 - smoothstep(0.0, 0.23, channel)) * (0.012 + 0.018 * w.x)
	var sand := 0.0
	if w.z > 0:
		sand = w.z * _barchans(up, p * 1.35) * 0.011
	return Vector3(outcrop, cut, sand) * (_scale * _local)


func _shape(up: Vector3, h: float) -> Dictionary:
	var sea: float = _source.sea_level(_profile)
	var airless: bool = _profile.climate.source == "airless"
	var strength: float = _settings.intensity * _source.detail_mask(up, _profile)
	if not airless:
		strength *= smoothstep(0.0, _scale * 0.15, h - sea)
	var pos := up * _radius
	var w := _weights(pos) if strength > 0.0 else Vector4.ZERO
	var q := pos / _scale
	var broad := _noise.get_noise_3dv(q * 0.35)
	var warp := _noise.get_noise_3dv(q * 1.9)
	var small := _noise.get_noise_3dv(q * 11.0)
	var ridge := 0.34 - absf(_noise.get_noise_3dv(q + Vector3.ONE * (0.15 * warp)))
	var shelves := smoothstep(-0.09, 0.09, broad + 0.07 * warp) - 0.5
	var wind := deg_to_rad(_settings.wind_deg)
	var phase := TAU * (q.dot(Vector3(cos(wind), 0, sin(wind))) * 2.6 + 0.23 * warp)
	var dune := sin(phase) + 0.24 * sin(2.0 * phase + 0.6)
	var plain := 0.012 * broad + 0.002 * small
	var cliff := smoothstep(-0.12, 0.12, warp + small * 0.13) - 0.5
	var shape := plain + w.x * (ridge * 0.25 + 0.035 * warp + w.w * cliff * 0.068)
	shape += w.y * shelves * 0.13 + w.z * dune * (0.02 - 0.012 * _local)
	var impact := 0.0
	if strength > 0.0 and _settings.impacts > 0:
		impact = _craters(pos, _scale * 3, 0) + _craters(pos, _scale * 0.55, 1)
	var forms := Vector3.ZERO
	if strength > 0 and _local > 0:
		forms = _forms(up, q, w, warp) * strength
	var delta := (impact + shape * _scale) * strength + forms.x - forms.y + forms.z
	if _settings.has("overlay_m"):
		# Preserve the authored slopes. Only superimpose local landforms.
		var limit: float = _settings.overlay_m
		forms *= limit / (limit + absf(forms.x) + absf(forms.y) + absf(forms.z))
		delta = forms.x - forms.y + forms.z
	if not airless and h > sea:
		delta = maxf(delta, -0.9 * (h - sea))
	return {"outcrop_m": forms.x, "ravine_m": forms.y, "sand_crest_m": forms.z,
		"base_m": h, "elevation_m": h + delta, "delta_m": delta, "crater_m": impact * strength,
		"ridge_weight": w.x, "plateau_weight": w.y, "dune_weight": w.z, "exposure": w.w}


func protected_zone(up: Vector3, margin := 0.0) -> bool:
	return _source.protected_zone(up, _profile, margin)


func displacement(up: Vector3) -> float:
	return _shape(up, _source.base_height(up, _profile)).delta_m


func height(up: Vector3) -> float:
	return _shape(up, _source.base_height(up, _profile)).elevation_m


func sample(_p: Dictionary, up: Vector3, inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var result := _shape(up, inputs.geography.elevation_m)
	var tangent := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var step := _scale * (0.002 if _local > 0 and _settings.intensity > 0 else 0.01)
	var gradient := Vector3.ZERO
	for axis in [tangent, up.cross(tangent)]:
		var v: Vector3 = axis * (step / _radius)
		gradient += axis * ((height((up + v).normalized()) - height((up - v).normalized())) / (2.0 * step))
	result.slope_deg = rad_to_deg(atan(gradient.length()))
	result.normal = (up - gradient).normalized()
	return result
