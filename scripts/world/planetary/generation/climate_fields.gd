extends RefCounted
## Annual fields in body coordinates. No dependence on the camera or elapsed time.
const GRID := "res://assets/planetary/earth_power_v1.bin"
const DIGEST := "32a74f9d2b73b1f5a419448a89369d98d84228a977a46bb0b645fc69347c034a"
const WIDTH := 576
const HEIGHT := 361
const CHANNELS := 6

var _grid := PackedByteArray()
var _weather: FastNoiseLite


func setup(profile: Dictionary) -> bool:
	var config = profile.get("climate")
	if not config is Dictionary:
		return false
	match config.get("source"):
		"power_2001_2020":
			if profile.source != "earth" or FileAccess.get_sha256(GRID) != DIGEST:
				return false
			_grid = FileAccess.get_file_as_bytes(GRID)
			return _grid.size() == WIDTH * HEIGHT * CHANNELS * 2
		"airless":
			return profile.source in ["lunar", "procedural"]
		"procedural":
			if profile.source == "lunar" or (profile.source == "earth" and config.get("sea_level_m") != 0):
				return false
			for field in ["equator_c", "polar_drop_c", "lapse_c_per_km", "humidity",
					"rain_mm_year", "weather_scale_m", "seasonality_c", "sea_level_m"]:
				var value = config.get(field)
				if typeof(value) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(value):
					return false
				if field not in ["equator_c", "sea_level_m"] and value < 0:
					return false
			if config.humidity > 1 or config.weather_scale_m < 1:
				return false
			_weather = FastNoiseLite.new()
			_weather.seed = int(profile.seed) ^ 42137
			_weather.frequency = 1.0 / config.weather_scale_m
			return true
	return false


func _mapped(up: Vector3) -> Array:
	var x := fposmod(atan2(-up.z, up.x) / TAU + 0.5, 1.0) * WIDTH
	var y := (asin(clampf(up.y, -1, 1)) / PI + 0.5) * (HEIGHT - 1)
	var col := floori(x)
	var row := floori(y)
	var result := []
	for channel in CHANNELS:
		var total := 0.0
		var weight := 0.0
		for dy in 2:
			for dx in 2:
				var index := mini(row + dy, HEIGHT - 1) * WIDTH + (col + dx) % WIDTH
				var raw := _grid.decode_s16(2 * (index * CHANNELS + channel))
				if channel == 3 and raw < 0:
					continue
				var wx := x - col if dx else 1.0 - (x - col)
				var wy := y - row if dy else 1.0 - (y - row)
				var w := wx * wy
				total += w * raw
				weight += w
		result.append(total / (100.0 * weight) if weight > 0 else -1.0)
	return result


func sample(p: Dictionary, up: Vector3, inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var c: Dictionary = p.climate
	var geo: Dictionary = inputs.geography
	var temp: float
	var humidity := 0.0
	var rain := 0.0
	var wetness := -1.0
	var cold: float
	var warm: float
	match c.source:
		"power_2001_2020":
			var values := _mapped(up)
			temp = values[0]
			humidity = values[1] / 100.0
			rain = values[2] * 365.25
			wetness = values[3] if geo.land else -1.0
			cold = values[4]
			warm = values[5]
		"procedural":
			var latitude := absf(up.y)
			var altitude := maxf(0.0, geo.elevation_m - geo.sea_level_m)
			var variation := _weather.get_noise_3dv(up * p.radius_m)
			temp = c.equator_c - latitude * latitude * c.polar_drop_c - altitude * c.lapse_c_per_km / 1000.0
			var belt := 0.16 * cos(6.0 * latitude)
			humidity = clampf(c.humidity * (1.0 + variation + belt), 0, 1)
			rain = c.rain_mm_year * humidity * (1.0 - 0.65 * latitude)
			wetness = clampf(rain / (800.0 + 30.0 * maxf(temp, 0.0)), 0, 1) if geo.land else -1.0
			cold = temp - c.seasonality_c * latitude
			warm = temp + c.seasonality_c * latitude
		_:
			temp = geo.reference_temp_c
			cold = temp
			warm = temp
	# Gameplay index, distinct from relative humidity and measured soil wetness.
	var availability := clampf(rain / (500.0 + 25.0 * maxf(temp, 0.0)), 0, 1)
	var moisture := availability if wetness < 0 else lerpf(availability, wetness, 0.25)
	return {"source": c.source, "temp_c": temp, "cold_month_c": cold, "warm_month_c": warm,
		"relative_humidity": humidity, "precip_mm_year": rain, "root_wetness": wetness,
		"moisture": moisture, "aridity": 1.0 - moisture}
