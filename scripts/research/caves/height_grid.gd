extends RefCounted
## Parallel precomputation of the simulation's natural surface height on a
## local (x, z) tangent grid. Mirrors EarthVoxelMap.surface() and Elevation
## get_surface_height() exactly, using thread-local image crops so workers
## never contend on shared Image mutexes.

const Field = preload("res://scripts/research/surface_cave/earth_field.gd")


static func compute(map, x0: float, z0: float, x1: float, z1: float, step: float = 0.5) -> Dictionary:
	var step_safe := maxf(0.25, step)
	var gw := maxi(2, int(ceil((x1 - x0) / step_safe)) + 1)
	var gh := maxi(2, int(ceil((z1 - z0) / step_safe)) + 1)
	# Warm shared DEM fields on the main thread outside the graded pad.
	var _warm: float = map.surface(Vector3(2000.0, Field.SEA + 969.0, 2000.0).normalized())
	if map._dem.fields.is_empty():
		map._dem.setup_fields()
	# Guard against partial/unloaded DEM fields so worker threads never touch them.
	var fields_ok := true
	for key in ["earth", "alps", "detail", "joints"]:
		if not map._dem.fields.has(key) or not (map._dem.fields[key] is Image) or (map._dem.fields[key] as Image).get_width() == 0:
			fields_ok = false
			break
	if not fields_ok:
		return _compute_main_thread(map, x0, z0, step_safe, gw, gh)
	var threads := clampi(mini(16, OS.get_processor_count()), 2, 16)
	threads = mini(threads, gh)
	var partials := []
	partials.resize(threads)
	var ids := []
	for t in threads:
		ids.append(WorkerThreadPool.add_task(_compute_rows.bind(map, t, threads, gw, gh, x0, z0, step_safe, partials), false, "cave_height_%d" % t))
	for id in ids:
		WorkerThreadPool.wait_for_task_completion(id)
	var data := PackedFloat32Array()
	data.resize(gw * gh)
	var filled := PackedByteArray()
	filled.resize(threads)
	for part in partials:
		if not (part is Array) or part.size() < 2:
			continue
		var start: int = part[0]
		var arr: PackedFloat32Array = part[1]
		for j in arr.size():
			if start + j >= 0 and start + j < data.size():
				data[start + j] = arr[j]
		var idx_t := partials.find(part)
		if idx_t >= 0 and idx_t < filled.size():
			filled[idx_t] = 1
	# Any failed task row band is filled synchronously on the main thread.
	for t in threads:
		if filled[t] == 0:
			var r0 := t * gh / threads
			var r1 := (t + 1) * gh / threads
			_fill_main_rows(map, x0, z0, step_safe, gw, r0, r1, data)
	return {"data": data, "w": gw, "h": gh, "x0": x0, "z0": z0, "step": step_safe}


static func _fill_main_rows(map, x0: float, z0: float, step: float, gw: int, r0: int, r1: int, data: PackedFloat32Array) -> void:
	for iz in range(r0, r1):
		var z := z0 + float(iz) * step
		for ix in range(gw):
			var x := x0 + float(ix) * step
			var u := Vector3(x, 6371969.0, z).normalized()
			data[iz * gw + ix] = float(map.surface(u))


static func _compute_main_thread(map, x0: float, z0: float, step: float, gw: int, gh: int) -> Dictionary:
	var data := PackedFloat32Array()
	data.resize(gw * gh)
	_fill_main_rows(map, x0, z0, step, gw, 0, gh, data)
	return {"data": data, "w": gw, "h": gh, "x0": x0, "z0": z0, "step": step}


static func _sample_crop(img: Image, uv: Vector2, ox: int, oy: int, ow: int, oh: int) -> float:
	var p := uv * Vector2(ow, oh) - Vector2(0.5, 0.5)
	var i := floori(p.x)
	var j := floori(p.y)
	var fx := p.x - float(i)
	var fy := p.y - float(j)
	var cw := img.get_width()
	var ch := img.get_height()
	var a := clampi((i & (ow - 1)) - ox, 0, cw - 1)
	var b := clampi(((i + 1) & (ow - 1)) - ox, 0, cw - 1)
	var c := clampi((j & (oh - 1)) - oy, 0, ch - 1)
	var d := clampi(((j + 1) & (oh - 1)) - oy, 0, ch - 1)
	return lerpf(lerpf(img.get_pixel(a, c).r, img.get_pixel(b, c).r, fx),
		lerpf(img.get_pixel(a, d).r, img.get_pixel(b, d).r, fx), fy)


static func _tri(img: Image, p: Vector3, w: Vector3, ow: int, oh: int, ox: int, oy: int, wrap_full: bool) -> float:
	if wrap_full:
		return _full_tri(img, p, w)
	return w.dot(Vector3(_sample_crop(img, Vector2(p.z, p.y), ox, oy, ow, oh),
		_sample_crop(img, Vector2(p.x, p.z), ox, oy, ow, oh),
		_sample_crop(img, Vector2(p.y, p.x), ox, oy, ow, oh)))


static func _full_tri(img: Image, p: Vector3, w: Vector3) -> float:
	var ww := img.get_width() - 1
	var hh := img.get_height() - 1
	return w.dot(Vector3(_full_sample(img, Vector2(p.z, p.y), ww, hh), _full_sample(img, Vector2(p.x, p.z), ww, hh),
		_full_sample(img, Vector2(p.y, p.x), ww, hh)))


static func _full_sample(img: Image, uv: Vector2, ww: int, hh: int) -> float:
	var p := uv * Vector2(ww + 1, hh + 1) - Vector2.ONE * 0.5
	var i := floori(p.x)
	var j := floori(p.y)
	return lerpf(lerpf(img.get_pixel(i & ww, j & hh).r, img.get_pixel((i + 1) & ww, j & hh).r, p.x - i),
		lerpf(img.get_pixel(i & ww, (j + 1) & hh).r, img.get_pixel((i + 1) & ww, (j + 1) & hh).r, p.x - i), p.y - j)


static func _crop_for(img: Image, pts: Array, margin: int) -> Array:
	var min_x := img.get_width()
	var min_y := img.get_height()
	var max_x := 0
	var max_y := 0
	for uv: Vector2 in pts:
		var p := uv * Vector2(img.get_size()) - Vector2.ONE * 0.5
		min_x = mini(min_x, int(floor(p.x)) - margin)
		min_y = mini(min_y, int(floor(p.y)) - margin)
		max_x = maxi(max_x, int(ceil(p.x)) + margin)
		max_y = maxi(max_y, int(ceil(p.y)) + margin)
	if min_x < 0 or min_y < 0 or max_x >= img.get_width() or max_y >= img.get_height():
		# Fallback for antimeridian/pole seams: full private copy, full-size indexing.
		var full := img.duplicate() as Image
		return [full, 0, 0, true]
	var rect := Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)
	return [img.get_region(rect), min_x, min_y, false]


static func _compute_rows(map, task_idx: int, total: int, gw: int, gh: int, x0: float, z0: float, step: float, out: Array) -> void:
	var anchor: Basis = map.anchor
	var dem = map._dem
	var elevation_const = dem.get_script()
	var radius: float = elevation_const.RADIUS
	var periods: Vector3 = elevation_const.PERIODS
	var relief = dem.relief

	# Estimate UV bounds for earth and alps over this task's row band.
	var earth_uvs := []
	var alps_uvs := []
	var r0 := task_idx * gh / total
	var r1 := (task_idx + 1) * gh / total
	for z in [z0 + r0 * step, z0 + (r1 - 1) * step, z0 + (r0 + r1) * 0.5 * step]:
		for x in [x0, x0 + (gw - 1) * step, x0 + (gw - 1) * 0.5 * step]:
			var u := Vector3(x, 6371969.0, z).normalized()
			var w: Vector3 = (anchor * u).normalized()
			earth_uvs.append(Vector2(0.5 + atan2(-w.z, w.x) / TAU, clampf(acos(clampf(w.y, -1.0, 1.0)) / PI, 0.5 / 4096.0, 1.0 - 0.5 / 4096.0)))
			var coord: Vector3 = (dem.alpine.transposed() * w) * radius
			alps_uvs.append(Vector2(coord.x, coord.z) / 49000.0 + Vector2.ONE * 0.5)
			alps_uvs.append(Vector2(coord.x, coord.z) / 49000.0 + Vector2.ONE * 0.5 + Vector2(1.0 / 1024.0, 1.0 / 1024.0))

	var earth_crop := _crop_for(dem.fields["earth"], earth_uvs, 4)
	var alps_crop := _crop_for(dem.fields["alps"], alps_uvs, 4)
	var detail: Image = dem.fields["detail"].duplicate()
	var joints: Image = dem.fields["joints"].duplicate()

	var e_img: Image = earth_crop[0]
	var e_ox: int = earth_crop[1]
	var e_oy: int = earth_crop[2]
	var e_full: bool = earth_crop[3]
	var a_img: Image = alps_crop[0]
	var a_ox: int = alps_crop[1]
	var a_oy: int = alps_crop[2]
	var a_full: bool = alps_crop[3]

	var pad_center: Vector3 = dem.pad_center
	var pad_height: float = dem.pad_height
	var pad_radii: Vector2 = dem.pad_radii

	var arr := PackedFloat32Array()
	arr.resize((r1 - r0) * gw)
	for iz in range(r0, r1):
		var z := z0 + iz * step
		for ix in range(gw):
			var x := x0 + ix * step
			var up := Vector3(x, 6371969.0, z).normalized()
			var world := anchor * up
			var n := world.normalized()
			# Exact mirror of EarthVoxelMap.surface() pad short-circuit.
			if pad_radii.y > 0.0 and (world - pad_center).length_squared() * radius * radius <= pad_radii.x ** 2:
				arr[(iz - r0) * gw + ix] = pad_height
				continue
			var blend := 1.0
			if pad_radii.y > 0.0:
				blend = smoothstep(pad_radii.x, pad_radii.y, (n - pad_center).length() * radius)
				if blend <= 0.0:
					arr[(iz - r0) * gw + ix] = pad_height
					continue
			var uv_e := Vector2(0.5 + atan2(-n.z, n.x) / TAU, clampf(acos(clampf(n.y, -1.0, 1.0)) / PI, 0.5 / 4096.0, 1.0 - 0.5 / 4096.0))
			var h: float = _sample_crop(e_img, uv_e, e_ox, e_oy, 8192, 4096) if not e_full else _full_sample(e_img, uv_e, 8191, 4095)
			var coord: Vector3 = (dem.alpine.transposed() * n) * radius
			var uv := Vector2(coord.x, coord.z) / 49000.0
			var weight := (1.0 - smoothstep(0.36, 0.495, maxf(absf(uv.x), absf(uv.y)))) if coord.y > 0.0 else 0.0
			if weight > 0.0:
				var ha: float = _sample_crop(a_img, uv + Vector2.ONE * 0.5, a_ox, a_oy, 1024, 1024) if not a_full else _full_sample(a_img, uv + Vector2.ONE * 0.5, 1023, 1023)
				h = lerpf(h, ha, weight)
			var w := n * n
			w *= w
			w /= w.x + w.y + w.z
			var heights := Vector3(17.0 + smoothstep(180.0, 2400.0, h) * 110.0, 3.1, 0.12)
			heights.x *= 1.0 - weight
			var terrain_noise := 0.0
			for i in range(3):
				var p := n * (radius / periods[i])
				terrain_noise += _full_tri(detail, p, w) * heights[i]
			if relief != null and relief.mode > 0 and h > 3.0:
				var layers := Vector3.ZERO
				for i in range(3):
					layers[i] = _full_tri(detail, relief.center(n, i), w)
				terrain_noise += relief.profile(h, weight, layers.x, layers.y, layers.z)
				var grade := 0.0
				if weight > 0.0:
					var base_uv := uv + Vector2.ONE * 0.5
					var dx := Vector2(1.0 / 1024.0, 0.0)
					var dy := Vector2(0.0, 1.0 / 1024.0)
					var g1 := _sample_crop(a_img, base_uv + dx, a_ox, a_oy, 1024, 1024) if not a_full else _full_sample(a_img, base_uv + dx, 1023, 1023)
					var g2 := _sample_crop(a_img, base_uv - dx, a_ox, a_oy, 1024, 1024) if not a_full else _full_sample(a_img, base_uv - dx, 1023, 1023)
					var g3 := _sample_crop(a_img, base_uv + dy, a_ox, a_oy, 1024, 1024) if not a_full else _full_sample(a_img, base_uv + dy, 1023, 1023)
					var g4 := _sample_crop(a_img, base_uv - dy, a_ox, a_oy, 1024, 1024) if not a_full else _full_sample(a_img, base_uv - dy, 1023, 1023)
					grade = Vector2(g1 - g2, g3 - g4).length() / (98000.0 / 1024.0)
				var relief_script = relief.get_script()
				var strength: float = relief_script.exposure(h, weight, grade, layers.y)
				if strength > 0.0:
					for i in range(3):
						var rock := _full_tri(joints, relief.center(n, i, true), w)
						terrain_noise += strength * relief_script.JOINT_RISE[i] * rock
			var ungraded := maxf(0.0, h + terrain_noise * smoothstep(-15.0, 60.0, h))
			arr[(iz - r0) * gw + ix] = lerpf(pad_height, ungraded, blend)
	out[task_idx] = [r0 * gw, arr]
