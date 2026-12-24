extends SceneTree
## Fixed 8 m cube. Compare the same spherical cut at 64 sub-cell offsets
## against its analytic volume, independently of camera, hardware and frame rate.
const Field = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
const Mesher = preload("res://scripts/world/matter/meshing/matter_tetrahedral_mesher.gd")
const R := Field.BRUSH
const EXACT := 4.0 * PI * R * R * R / 3.0
const PHASES := 4


func _initialize() -> void:
	var previous := INF
	for step in [1.0, 0.5, 0.25]:
		var error := 0.0
		var worst := 0.0
		var contour := 0.0
		var missing := 0
		var triangles := 0
		var count := PHASES * PHASES * PHASES
		for i in count:
			var offset := Vector3(i % PHASES, (i / PHASES) % PHASES, i / (PHASES * PHASES))
			var result := cut(step, offset * (step / PHASES))
			var relative := absf(result.volume - EXACT) / EXACT
			error += relative / count
			worst = maxf(worst, relative)
			contour = maxf(contour, result.radial_error)
			missing += int(result.faces == 0)
			triangles += result.faces
		var row := roundi(8.0 / step) + 1
		print("step=", step, " samples=", row * row * row, " phases=", count,
			" missing=", missing, " mean_pct=", 100 * error, " worst_pct=", 100 * worst,
			" max_centroid_m=", contour, " mean_faces=", float(triangles) / count)
		if error >= previous or (step <= 0.5 and missing != 0):
			quit(1)
			return
		previous = error
	print("CAVE_SCALE_PASS")
	quit(0)


func cut(step: float, center: Vector3) -> Dictionary:
	var cells := roundi(8.0 / step)
	var row := cells + 1
	var origin := Vector3.ONE * -4.0
	var values := PackedFloat32Array()
	values.resize(row * row * row)
	var removed := 0
	for z in row:
		for y in row:
			for x in row:
				var p := origin + Vector3(x, y, z) * step
				var d := R - p.distance_to(center)
				removed += int(d > 0)
				values[x + row * (y + row * z)] = (1 if d > 0 else -1) * clampf(absf(d), Field.MIN_DISTANCE, step)
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var cache := {}
	var white := []
	white.resize(8)
	white.fill(Color.WHITE)
	var reach := ceili(R / step) + 1
	for z in range(cells / 2 - reach, cells / 2 + reach):
		for y in range(cells / 2 - reach, cells / 2 + reach):
			for x in range(cells / 2 - reach, cells / 2 + reach):
				var ids := []
				var positions := []
				var gradients := []
				var distances := []
				for corner in Mesher.CUBE_CORNERS:
					var q: Vector3i = Vector3i(x, y, z) + corner
					var id := q.x + row * (q.y + row * q.z)
					var p := origin + Vector3(q) * step
					ids.append(id)
					positions.append(p)
					gradients.append(p.direction_to(center))
					distances.append(values[id])
				for tetra in Mesher.TETRAHEDRA:
					Mesher._polygonize_tetra(tetra, ids, positions, distances, gradients,
						white, 0.0, cache, points, normals, colors, indices)
	var worst := 0.0
	for i in range(0, indices.size(), 3):
		var centroid := (points[indices[i]] + points[indices[i+1]] + points[indices[i+2]]) / 3
		worst = maxf(worst, absf(centroid.distance_to(center) - R))
	return {"volume": removed * step * step * step, "faces": indices.size() / 3, "radial_error": worst}
