extends RefCounted
## Fractions of a regional cell, not individual plant positions.
const GRID := "res://assets/planetary/earth_cover_v1.bin"
const DIGEST := "8bab1b2cfba171daa2fbbe1409d4b7c7984b6fc46e5f4bd6002dc0cc115bc3c9"
const WIDTH := 3600
const HEIGHT := 1440
const MISSING := {"source": "unmapped", "trees": -1.0, "bare": -1.0, "snow_ice": -1.0}
var _grid := PackedByteArray()


func setup(profile: Dictionary) -> bool:
	if profile.get("land_cover") == "worldcover_2020":
		if profile.source != "earth":
			return false
		var compressed := FileAccess.get_file_as_bytes(GRID)
		_grid = compressed.decompress(WIDTH * HEIGHT * 3, FileAccess.COMPRESSION_DEFLATE)
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(_grid)
		return _grid.size() == WIDTH * HEIGHT * 3 and digest.finish().hex_encode() == DIGEST
	return profile.get("land_cover") == "procedural"


## WorldCover values describe cell centres. Missing channels fade to a local
## climate estimate rather than inheriting a distant valid pixel.
func blended(_p: Dictionary, _up: Vector3, inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var g: Dictionary = inputs.geography
	if _grid.is_empty() or not g.land:
		return inputs.land_cover
	var c: Dictionary = inputs.climate
	var ice := (1.0 - smoothstep(-10, 0, c.warm_month_c)) * smoothstep(0, 40, c.precip_mm_year)
	var fallback := [smoothstep(0.3, 0.75, c.moisture) * (1 - ice), 0.0, ice]
	var x: float = (g.longitude_deg + 180) * 10 - 0.5
	var y: float = (84 - g.latitude_deg) * 10 - 0.5
	var col := floori(x)
	var row := floori(y)
	var result := {"ice_edge": 0.0}
	for channel in 3:
		var sum := 0.0
		for dy in 2:
			for dx in 2:
				var raw := 255
				if row + dy >= 0 and row + dy < HEIGHT:
					raw = _grid[3 * ((row + dy) * WIDTH + posmod(col + dx, WIDTH)) + channel]
				var wx := x - col if dx else 1 - (x - col)
				var wy := y - row if dy else 1 - (y - row)
				var value: float = fallback[channel] if raw == 255 else raw * 0.01
				sum += wx * wy * value
				if channel == 2:
					# The nearest pixel has at least 1/4 of the bilinear weight.
					result.ice_edge += wx * wy * smoothstep(0.45, 0.55, value)
		result[["trees", "bare", "snow_ice"][channel]] = clampf(sum, 0, 1)
	return result


func sample(_p: Dictionary, _up: Vector3, inputs: Dictionary, _cell: Dictionary) -> Dictionary:
	var g: Dictionary = inputs.geography
	var c: Dictionary = inputs.climate
	if not g.land:
		return {"source": "ocean", "trees": 0.0, "bare": 0.0, "snow_ice": 0.0}
	if not _grid.is_empty():
		var x := posmod(floori(snappedf((g.longitude_deg + 180.0) * 10, 1e-9)), WIDTH)
		var y := floori(snappedf((84.0 - g.latitude_deg) * 10, 1e-9))
		if y < 0 or y >= HEIGHT:
			return MISSING.duplicate()
		var offset := 3 * (y * WIDTH + x)
		var result := MISSING.duplicate()
		var valid := 0
		for channel in 3:
			var raw := _grid[offset + channel]
			if raw != 255:
				result[["trees", "bare", "snow_ice"][channel]] = raw * 0.01
				valid += 1
		if valid:
			result.source = "worldcover_2020" if valid == 3 else "worldcover_partial"
		return result
	if c.source == "airless":
		return {"source": "airless", "trees": 0.0, "bare": 1.0, "snow_ice": 0.0}
	var ice := (1.0 - smoothstep(-6, 4, c.warm_month_c)) * smoothstep(0, 200, c.precip_mm_year)
	var bare := (1.0 - ice) * (1.0 - smoothstep(0.08, 0.45, c.moisture))
	var trees := (1.0 - ice - bare) * smoothstep(6, 16, c.warm_month_c) * smoothstep(0.25, 0.9, c.moisture)
	return {"source": "procedural", "trees": trees, "bare": bare, "snow_ice": ice}
