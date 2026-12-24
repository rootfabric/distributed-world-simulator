extends RefCounted

# Game profiles, degrees Celsius. Directions are in each body's fixed frame.
# The MVP sites keep their original illumination at server tick zero.
const EARTH_DAY_S := 86400.0
const MOON_DAY_S := 29.5 * EARTH_DAY_S
const MOON_NIGHT_C := -170.0
const MOON_NOON_C := 120.0


static func sunlight(initial: Vector3, seconds: float, period: float) -> Vector3:
	return initial.normalized().rotated(Vector3.UP, -TAU * fposmod(seconds, period) / period)


# The table spans the absolute latitude 0..90 at equal intervals.
static func interpolate(values: PackedFloat64Array, latitude_rad: float) -> float:
	var last := values.size() - 1
	var position := clampf(absf(latitude_rad) / (PI * 0.5), 0.0, 1.0) * last
	var i := mini(floori(position), last - 1)
	return lerpf(values[i], values[i + 1], position - i)


static func moon(direction: Vector3, sun: Vector3) -> Dictionary:
	var light := clampf(direction.normalized().dot(sun.normalized()), -1.0, 1.0)
	# Cold regolith warms rapidly after sunrise. No terrestrial lapse rate.
	var heating := sqrt(maxf(light, 0.0))
	return {
		"temperature_c": lerpf(MOON_NIGHT_C, MOON_NOON_C, heating),
		"sun_elevation_sine": light, "weather": "none", "snow_mask": 0.0,
		"tree_density": 0.0, "grass_density": 0.0, "biome": "regolith",
	}


# Add transient conditions only to an observer's sample, never to a terrain
# batch. Two travelling waves give neighbours the same fronts across ±180°.
static func weather(state: Dictionary, sun: Vector3, seconds: float) -> Dictionary:
	var n: Vector3 = state.direction
	var light := clampf(n.dot(sun.normalized()), -1.0, 1.0)
	var temp := float(state.mean_temperature_c) + float(state.daily_amplitude_c) * light
	var phase := TAU * fposmod(seconds, 10800.0) / 10800.0
	var front := 0.5 + 0.3 * sin(n.x * 27.0 + n.z * 12.0 + phase * 3.0) \
		+ 0.2 * sin(n.z * 36.0 - n.y * 23.0 + phase * 2.0)
	var cloud := float(state.moisture) * 0.65 + front * 0.35
	state.sun_elevation_sine = light
	state.temperature_c = temp
	state.weather = "cloudy" if cloud >= 0.50 else "clear"
	if cloud >= 0.68:
		state.weather = "snow" if temp <= 0.0 else "rain"
	return state
