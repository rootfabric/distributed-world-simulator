extends RefCounted
## SI. Radiation is distinct from local plasma temperature: a rarefied
## million-kelvin corona does not instantaneously heat a hull to a million K.
const AU := 149_597_870_700.0
const SIGMA := 5.670374419e-8
const IRRADIANCE := 1361.0


static func sample(distance_m: float, radius_m: float) -> Dictionary:
	var height := distance_m - radius_m
	var flux := IRRADIANCE * pow(AU / maxf(distance_m, radius_m), 2.0)
	var layer := "space"
	var temperature := 0.0
	if height < 500000.0:
		layer = "photosphere"
		temperature = lerpf(5772., 4400., clampf(height / 500000., 0., 1.))
	elif height < 2500000.0:
		layer = "chromosphere"
		temperature = lerpf(4400., 20000., (height - 500000.) / 2000000.)
	elif height < 2800000.0:
		layer = "transition"
		temperature = lerpf(20000., 1.5e6, smoothstep(2500000., 2800000., height))
	elif height < radius_m * 9.:
		layer = "corona"
		temperature = 1.5e6 * pow((radius_m + 2800000.) / distance_m, 0.45)
	return {"layer":layer, "altitude_m":height, "plasma_k":temperature,
		"flux_w_m2":flux, "radius_m":radius_m, "distance_m":distance_m,
		"equilibrium_k":pow(flux / (4.0 * SIGMA), 0.25)}


## One lumped thermal mass. The vehicle supplies projected/radiating areas,
## heat capacity, optical properties and its own heat tolerance.
static func heat_step(hull: Dictionary, environment: Dictionary, dt_s: float, exposure := 1.0) -> void:
	if dt_s <= 0. or not is_finite(dt_s):
		return
	var input_w := float(environment.flux_w_m2) * clampf(exposure, 0., 1.) * float(hull.projected_m2) * float(hull.absorptivity)
	var radiation := SIGMA * float(hull.radiating_m2) * float(hull.emissivity)
	var capacity := maxf(1., float(hull.capacity_j_k))
	var old := float(hull.temperature_k)
	# Backward Euler: monotone even on large time steps.
	var low := 0.
	var high := old + input_w * dt_s / capacity
	for i in 40:
		var mid := (low + high) * .5
		if (mid - old) * capacity + dt_s * (radiation * pow(mid, 4.) - input_w) > 0.:
			high = mid
		else:
			low = mid
	hull.temperature_k = (low + high) * .5
	hull.overheated = hull.temperature_k > hull.limit_k
	hull.damage_j = float(hull.get("damage_j", 0.)) + maxf(0., float(hull.temperature_k) - float(hull.limit_k)) * dt_s * float(hull.get("damage_w_k", 1.))
