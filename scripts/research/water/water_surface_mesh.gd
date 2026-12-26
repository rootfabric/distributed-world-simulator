extends RefCounted
## Clean mirror water surface mesh from interval slots (edge-to-edge shared corner positions,
## no overlapping side skirts -> no z-fighting stripes). Cull-disabled material makes it visible
## from underwater views as well. CA twin uses warm amber color for clear contrast.

const GridType = preload("res://scripts/research/water/water_interval_grid.gd")


static func build_water_mesh(sim, time_s := 0.0, wave_amp := 0.008) -> ArrayMesh:
	var grid = sim.grid
	var nx: int = int(grid.nx)
	var dx: float = float(grid.dx)
	var ox: float = float(grid.origin_x)
	var oz: float = float(grid.origin_z)

	var wet_levels := PackedFloat64Array()
	wet_levels.resize(int(grid.s_bot.size()))
	wet_levels.fill(-1e9)

	var wet_slots := PackedInt32Array()
	for s in grid.s_bot.size():
		var v: int = int(sim.vol_ml[s])
		if v <= 30000:
			continue
		var lvl: float = float(grid.level_from_vol_ml(s, mini(v, int(grid.s_cap_ml[s]))))
		if lvl - float(grid.s_bot[s]) < 0.015:
			continue
		wet_levels[s] = lvl
		wet_slots.append(s)

	var node_levels := {}
	var step_thresh := 0.25 # Only average corners of slots at virtually same water level.
	for s in wet_slots:
		var ci: int = int(grid.s_col[s])
		var ix: int = ci % nx
		var iz: int = ci / nx
		var lvl: float = wet_levels[s]
		var corners4 := [Vector2i(ix, iz), Vector2i(ix + 1, iz), Vector2i(ix + 1, iz + 1), Vector2i(ix, iz + 1)]
		for cn in corners4:
			var key: int = int(cn.x + 100000) * 1000000 + int(cn.y + 100000)
			if not node_levels.has(key):
				node_levels[key] = []
			node_levels[key].append(lvl)

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	for s in wet_slots:
		var ci: int = int(grid.s_col[s])
		var ix: int = ci % nx
		var iz: int = ci / nx
		var lvl: float = wet_levels[s]
		var depth: float = lvl - float(grid.s_bot[s])
		# Per-slot exact level corners (neighbors at identical level share identical corner heights).
		var h00 := _corner_h(node_levels, ix, iz, lvl, step_thresh)
		var h10 := _corner_h(node_levels, ix + 1, iz, lvl, step_thresh)
		var h11 := _corner_h(node_levels, ix + 1, iz + 1, lvl, step_thresh)
		var h01 := _corner_h(node_levels, ix, iz + 1, lvl, step_thresh)
		var x0: float = ox + float(ix) * dx
		var z0: float = oz + float(iz) * dx
		var v00 := Vector3(x0, h00 + _ripple(x0, z0, time_s, wave_amp), z0)
		var v10 := Vector3(x0 + dx, h10 + _ripple(x0 + dx, z0, time_s, wave_amp), z0)
		var v11 := Vector3(x0 + dx, h11 + _ripple(x0 + dx, z0 + dx, time_s, wave_amp), z0 + dx)
		var v01 := Vector3(x0, h01 + _ripple(x0, z0 + dx, time_s, wave_amp), z0 + dx)
		var sh: float = clampf(depth / 3.5, 0.0, 1.0)
		var col: Color = Color(0.06, 0.58, 0.95, 1.0).lerp(Color(0.02, 0.30, 0.78, 1.0), sh)
		_append_quad(vertices, normals, colors, indices, v00, v10, v11, v01, Vector3.UP, col)

	return _to_array_mesh(vertices, normals, colors, indices)


static func _corner_h(node_levels: Dictionary, gx: int, gz: int, ref_level: float, step_thresh: float) -> float:
	var key: int = int(gx + 100000) * 1000000 + int(gz + 100000)
	var sum_h := 0.0
	var cnt := 0
	for lv in node_levels.get(key, []):
		if absf(float(lv) - ref_level) <= step_thresh:
			sum_h += float(lv)
			cnt += 1
	return sum_h / float(cnt) if cnt > 0 else ref_level


static func _ripple(x: float, z: float, time_s: float, amp: float) -> float:
	return sin(x * 1.7 + time_s * 2.2) * cos(z * 2.1 - time_s * 1.8) * amp


static func build_ca_surface_mesh(ca, _time_s := 0.0) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var cell: float = float(ca.cell)
	var nx: int = int(ca.nx)
	var ny: int = int(ca.ny)
	var nz: int = int(ca.nz)
	for iz in nz:
		for ix in nx:
			var total_frac := 0.0
			var first_y := 0.0
			var found := false
			for iy in ny:
				var idx: int = ix + nx * (iy + ny * iz)
				if int(ca.open_mask[idx]) == 0:
					continue
				var v: float = float(ca.vol_m3[idx])
				if v > float(ca.cap_m3) * 0.05:
					total_frac += clampf(v / float(ca.cap_m3), 0.0, 1.0)
					if not found:
						first_y = float(ca.origin.y) + float(iy) * cell
						found = true
			if not found or total_frac < 0.04:
				continue
			var h: float = total_frac * cell
			var y_surf: float = first_y + h
			var wx: float = float(ca.origin.x) + float(ix) * cell
			var wz: float = float(ca.origin.z) + float(iz) * cell
			var col := Color(0.95, 0.56, 0.16, 1.0).lerp(Color(0.78, 0.34, 0.08, 1.0), clampf(h / 4.0, 0.0, 1.0))
			_append_quad(vertices, normals, colors, indices,
				Vector3(wx, y_surf, wz), Vector3(wx + cell, y_surf, wz),
				Vector3(wx + cell, y_surf, wz + cell), Vector3(wx, y_surf, wz + cell), Vector3.UP, col)
	return _to_array_mesh(vertices, normals, colors, indices)


static func _append_quad(vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, indices: PackedInt32Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	var base: int = vertices.size()
	vertices.append_array(PackedVector3Array([a, b, c, d]))
	for k in 4:
		normals.append(n)
		colors.append(col)
	indices.append_array(PackedInt32Array([base, base + 2, base + 1, base, base + 3, base + 2]))


static func _to_array_mesh(vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, indices: PackedInt32Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if indices.is_empty():
		return mesh
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
