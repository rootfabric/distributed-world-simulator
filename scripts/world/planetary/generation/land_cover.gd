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
