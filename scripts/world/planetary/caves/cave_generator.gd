extends RefCounted
## Deterministic surface-connected cave generator for the research stand.
## Every cave is expressed exclusively as standard simulation cut spheres of
## radius Field.RADIUS (1.0 m) at integer millimetre centres. The resulting
## pages Dictionary (16 m chunk -> sorted Array of Vector3 mm) is in the exact
## format used by EarthVoxelPages / EarthExcavation and works unmodified with
## EarthField.add_cut, SurfaceNet, join_frames()/receive() and dig().

const Catalog = preload("res://scripts/world/planetary/caves/cave_catalog.gd")
const Pages = preload("res://scripts/world/earth/earth_voxel_pages.gd")
const Field = preload("res://scripts/research/surface_cave/earth_field.gd")

const CHUNK_M := 16.0
const BALL_R := Field.RADIUS

var _sink: Stamps
var _rng := RandomNumberGenerator.new()
var _noise := FastNoiseLite.new()
var _height_fn: Callable
var _type := "karst_dendritic"
var _len := 100.0
var _size := 7.0
var _branch := 0.5
var _heading := 0.0
var _ox := 0.0
var _oz := 0.0
var _main_paths: Array = []
var _passages: Array = []
var _chambers: Array = []
var _entrances: Array = []
var _axis_total_m := 0.0
var _light_points: Array = []
var _cc_override := Vector3.INF
var _cn_override := Vector3.ZERO


func generate(params: Dictionary) -> Dictionary:
	_type = str(params.get("type", Catalog.IDS[0]))
	if not Catalog.TYPES.has(_type):
		_type = Catalog.IDS[0]
	var spec: Dictionary = Catalog.get_type(_type)
	_len = clampf(float(params.get("length", spec.len_def)), float(spec.len_min), float(spec.len_max))
	_size = clampf(float(params.get("size", spec.size_def)), float(spec.size_min), float(spec.size_max))
	_branch = clampf(float(params.get("branching", spec.branch_def)), 0.0, 1.0)
	var seed_val := int(params.get("seed", 1))
	_heading = float(params.get("heading", 0.42))
	_ox = float(params.get("origin_x", 0.0))
	_oz = float(params.get("origin_z", 0.0))
	_height_fn = params.get("height_fn", Callable())

	_sink = Stamps.new()
	_rng.seed = int((absi(seed_val) % 100000000) * 1000003 + Catalog.index_of(_type) * 917671 + 1337)
	_noise.seed = int((_rng.randi() & 0x7fffffff) % 2000000000)
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.31
	_noise.fractal_octaves = 2
	_main_paths = []
	_passages = []
	_chambers = []
	_entrances = []
	_axis_total_m = 0.0
	_light_points = []
	_cc_override = Vector3.INF
	_cn_override = Vector3.ZERO

	match _type:
		"karst_dendritic":
			_build_karst_dendritic()
		"karst_labyrinth":
			_build_karst_labyrinth()
		"karst_shaft":
			_build_karst_shaft()
		"lava_tube":
			_build_lava_tube()
		"sea_cave":
			_build_sea_cave()
		"tectonic_fissure":
			_build_tectonic_fissure()
		"talus_boulder":
			_build_talus_boulder()
		"aeolian_alcove":
			_build_aeolian_alcove()
		"glacier_moulin":
			_build_glacier_moulin()
		"suffosion_pipe":
			_build_suffosion_pipe()

	var pages := _sink.to_pages()
	var total_stamps := 0
	var bmin := Vector3(INF, INF, INF)
	var bmax := Vector3(-INF, -INF, -INF)
	for key: Vector3i in pages:
		var arr: Array = pages[key]
		total_stamps += arr.size()
		for p: Vector3 in arr:
			var pm := p * 0.001
			bmin = bmin.min(pm)
			bmax = bmax.max(pm)
	if total_stamps == 0:
		bmin = Vector3(_ox - 10, -20, _oz - 10)
		bmax = Vector3(_ox + 10, 5, _oz + 10)
	var pad := BALL_R + 0.5
	bmin -= Vector3.ONE * pad
	bmax += Vector3.ONE * pad
	var bounds := AABB(bmin, bmax - bmin)
	var main_path: PackedVector3Array = _main_paths[0] if not _main_paths.is_empty() else PackedVector3Array([Vector3(_ox, -5, _oz), Vector3(_ox + 10, -5, _oz)])
	var main_len := _poly_length(main_path)
	var axis_u := Vector3.RIGHT
	var p_a := _sample_poly_at(main_path, 0.38)
	var p_b := _sample_poly_at(main_path, 0.62)
	var local_tan := Vector3(p_b.x - p_a.x, 0.0, p_b.z - p_a.z)
	if local_tan.length_squared() < 0.04 and main_path.size() >= 2:
		local_tan = Vector3(main_path[main_path.size() - 1].x - main_path[0].x, 0.0, main_path[main_path.size() - 1].z - main_path[0].z)
	if local_tan.length_squared() > 0.01:
		axis_u = local_tan.normalized()
	var cut_c := _sample_poly_at(main_path, 0.5) if _cc_override.x == INF else _cc_override
	var cut_n := Vector3(-axis_u.z, 0.0, axis_u.x).normalized()
	if _cn_override.length_squared() > 0.5:
		cut_n = _cn_override.normalized()
	var c_mid := bounds.get_center()
	var surf_prof := PackedVector2Array()
	var u0 := Vector2(c_mid.x, c_mid.z) - Vector2(axis_u.x, axis_u.z) * (bounds.size.x + bounds.size.z) * 0.32
	var u1 := Vector2(c_mid.x, c_mid.z) + Vector2(axis_u.x, axis_u.z) * (bounds.size.x + bounds.size.z) * 0.32
	for i in range(49):
		var t := float(i) / 48.0
		var sx := lerpf(u0.x, u1.x, t)
		var sz := lerpf(u0.y, u1.y, t)
		surf_prof.append(Vector2(sx, _gy(sx, sz)))

	# Bookmarks & navigation targets derived from actual carved geometry.
	var largest := {"pos": main_path[main_path.size() / 2], "radii": Vector3(_size, _size * 0.6, _size), "pillar": 0.0}
	var best_vol := 0.0
	for ch: Dictionary in _chambers:
		var r: Vector3 = ch.radii
		var v := r.x * r.y * r.z
		if v > best_vol:
			best_vol = v
			largest = ch
	var hall_pos: Vector3 = largest.pos
	var pillar_r: float = float(largest.get("pillar", 0.0))
	if pillar_r > 0.0:
		hall_pos = largest.pos + Vector3(pillar_r + maxf(1.4, float(largest.radii.x) * 0.34), 0.4, 0.0)
	var first_ent: Dictionary = _entrances[0] if not _entrances.is_empty() else {"surface_pos": Vector3(_ox, 0, _oz), "outside_pos": Vector3(_ox, 1, _oz), "look_target": largest.pos}
	var c_center := bounds.get_center()
	var min_ground := INF
	for e: Dictionary in _entrances:
		min_ground = minf(min_ground, float(e.surface_pos.y))

	return {
		"type": _type,
		"seed": seed_val,
		"length": _len,
		"size": _size,
		"branching": _branch,
		"pages": pages,
		"bounds": bounds,
		"grid_rect": Rect2(bounds.position.x - 10.0, bounds.position.z - 10.0, bounds.size.x + 20.0, bounds.size.z + 20.0),
		"stamps": total_stamps,
		"pages_count": pages.size(),
		"pages_bytes": total_stamps * Pages.RECORD,
		"main_path": main_path,
		"axis_u": axis_u,
		"cut_center": cut_c,
		"cut_normal": cut_n,
		"surface_profile": surf_prof,
		"passages": _passages.duplicate(),
		"chambers": _chambers.duplicate(true),
		"entrances": _entrances.duplicate(true),
		"entrance_count": _entrances.size(),
		"chamber_count": _chambers.size(),
		"main_length_m": main_len,
		"total_length_m": _axis_total_m,
		"axis_total_m": _axis_total_m,
		"spawn_outside": first_ent.outside_pos,
		"look_from_outside": first_ent.look_target,
		"first_entrance": first_ent.surface_pos,
		"inside_hall_pos": hall_pos,
		"largest_chamber": largest,
		"focus_center": Vector3(c_center.x, lerpf(min_ground if min_ground < INF else c_center.y, c_center.y, 0.35), c_center.z),
		"min_y": bounds.position.y,
		"max_y": bounds.end.y,
	}


func _gy(x: float, z: float) -> float:
	if _height_fn.is_valid():
		return float(_height_fn.call(x, z))
	return 0.0


func _ground_point(x: float, z: float, lift := 0.0) -> Vector3:
	return Vector3(x, _gy(x, z) + lift, z)


func _dir_h(angle_offset := 0.0) -> Vector3:
	var a := _heading + angle_offset
	return Vector3(cos(a), 0.0, sin(a))


func _perp_h(angle_offset := 0.0) -> Vector3:
	return _dir_h(angle_offset + PI * 0.5)


static func _poly_length(pts: PackedVector3Array) -> float:
	var s := 0.0
	for i in range(1, pts.size()):
		s += pts[i - 1].distance_to(pts[i])
	return s


static func _catmull(pts: PackedVector3Array, per_seg := 10) -> PackedVector3Array:
	if pts.size() < 2:
		return pts
	if pts.size() == 2:
		var out := PackedVector3Array()
		for i in range(per_seg + 1):
			out.append(pts[0].lerp(pts[1], float(i) / float(per_seg)))
		return out
	var out := PackedVector3Array()
	var n := pts.size()
	for i in range(n - 1):
		var p0 := pts[maxi(0, i - 1)] if i > 0 else pts[0] * 2.0 - pts[1]
		var p1 := pts[i]
		var p2 := pts[i + 1]
		var p3 := pts[min(n - 1, i + 2)] if i + 2 < n else pts[n - 1] * 2.0 - pts[n - 2]
		for j in range(per_seg):
			var t := float(j) / float(per_seg)
			var t2 := t * t
			var t3 := t2 * t
			var v := 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)
			out.append(v)
	out.append(pts[n - 1])
	return out


static func _resample(pts: PackedVector3Array, step: float) -> PackedVector3Array:
	if pts.size() < 2:
		return pts
	var lengths := PackedFloat64Array([0.0])
	var total := 0.0
	for i in range(1, pts.size()):
		total += pts[i - 1].distance_to(pts[i])
		lengths.append(total)
	if total < 0.01:
		return PackedVector3Array([pts[0]])
	var count := maxi(1, int(ceil(total / maxf(0.1, step))))
	var out := PackedVector3Array()
	var seg := 0
	for k in range(count + 1):
		var target := total * float(k) / float(count)
		while seg < pts.size() - 2 and lengths[seg + 1] < target:
			seg += 1
		var span := maxf(1e-6, lengths[seg + 1] - lengths[seg])
		var t := clampf((target - lengths[seg]) / span, 0.0, 1.0)
		out.append(pts[seg].lerp(pts[seg + 1], t))
	return out


func _fit_cover(p: Vector3, rh: float, min_cover: float) -> Vector3:
	var gy := _gy(p.x, p.z)
	return Vector3(p.x, minf(p.y, gy - rh - min_cover), p.z)


func _half_width(shape: String, v: float, rw: float, rh: float) -> float:
	match shape:
		"slot":
			var t := clampf(absf(v) / maxf(0.01, rh), 0.0, 1.0)
			return rw * pow(maxf(0.0, 1.0 - pow(t, 6.0)), 1.0 / 6.0)
		"arch":
			var bottom := rh * 0.85
			if v < 0.0:
				var t := clampf(absf(v) / maxf(0.01, bottom), 0.0, 1.0)
				return rw * pow(maxf(0.0, 1.0 - pow(t, 2.6)), 1.0 / 2.2)
			var t2 := clampf(v / maxf(0.01, rh), 0.0, 1.0)
			return rw * sqrt(maxf(0.0, 1.0 - t2 * t2))
		"keyhole":
			var yc := rh * 0.22
			var ry_u := rh * 0.78
			var tube_hw := 0.0
			var et := (v - yc) / maxf(0.01, ry_u)
			if absf(et) <= 1.0:
				tube_hw = rw * sqrt(maxf(0.0, 1.0 - et * et))
			var canyon_hw := 0.0
			if v >= -rh * 1.05 and v <= yc:
				canyon_hw = maxf(0.45, rw * 0.28)
			return maxf(tube_hw, canyon_hw)
		_: # ellipse
			var t3 := clampf(absf(v) / maxf(0.01, rh), 0.0, 1.0)
			return rw * sqrt(maxf(0.0, 1.0 - t3 * t3))


func _section_bounds_y(shape: String, rh: float) -> Vector2:
	if shape == "arch":
		return Vector2(-rh * 0.85, rh)
	if shape == "keyhole":
		return Vector2(-rh * 1.05, rh)
	return Vector2(-rh, rh)


# Carve one cross-section (given centre and two orthogonal cross-section axes).
func _section(c: Vector3, right: Vector3, up: Vector3, rw: float, rh: float, shape: String, rough: float, inset := 0.85, max_spacing := 1.22, row_step := 1.05) -> void:
	rw = maxf(0.55, rw)
	rh = maxf(0.6, rh)
	var yb := _section_bounds_y(shape, rh)
	var y_lo := yb.x
	var y_hi := yb.y
	var span := y_hi - y_lo
	var lo := minf(y_hi, y_lo + inset)
	var hi := maxf(y_lo, y_hi - inset)
	if span < inset * 2.0:
		lo = (y_lo + y_hi) * 0.5 - minf(span * 0.2, 0.2)
		hi = (y_lo + y_hi) * 0.5 + minf(span * 0.2, 0.2)
	var n_rows := maxi(0, int(ceil((hi - lo) / row_step))) if hi - lo > 0.05 else 0
	var rough_m := rough * rw * 0.22
	for r in range(n_rows + 1):
		var v := (lo + hi) * 0.5 if n_rows == 0 else lerpf(lo, hi, float(r) / float(n_rows))
		var hw := _half_width(shape, v, rw, rh)
		var floor_scale := 0.35 if v < y_lo + (y_hi - y_lo) * 0.28 else 1.0
		var wob := _noise.get_noise_3dv(c + up * (v * 1.3) + Vector3(r, float(r) * 0.13, 0.0)) * rough_m * floor_scale
		var hw_eff := maxf(0.0, hw - inset + wob)
		if hw_eff < 0.06:
			_sink.add(c + up * v)
			continue
		var n_int := maxi(1, int(ceil(2.0 * hw_eff / max_spacing)))
		var step_x := 2.0 * hw_eff / float(n_int)
		for k in range(n_int + 1):
			var u := -hw_eff + float(k) * step_x
			_sink.add(c + right * u + up * v)


func _frames(pts: PackedVector3Array) -> Array:
	var out := []
	var n := pts.size()
	if n < 2:
		return out
	var prev_up := Vector3.UP
	for i in range(n):
		var a := pts[maxi(0, i - 1)]
		var b := pts[mini(n - 1, i + 1)]
		var t := (b - a)
		if t.length_squared() < 1e-10:
			t = pts[1] - pts[0]
		t = t.normalized() if t.length_squared() > 1e-12 else Vector3(0, 0, 1)
		var u := Vector3.ZERO
		if i == 0:
			if absf(t.y) < 0.94:
				u = (Vector3.UP - t * t.y).normalized()
			else:
				u = (Vector3.FORWARD - t * Vector3.FORWARD.dot(t)).normalized()
		else:
			u = prev_up - t * prev_up.dot(t)
			if u.length_squared() < 1e-7:
				u = Vector3.RIGHT.cross(t)
			u = u.normalized()
		var right := t.cross(u).normalized()
		u = right.cross(t).normalized()
		prev_up = u
		out.append([right, u, t])
	return out


func _carve_poly(pts: PackedVector3Array, rw0: float, rh0: float, rw1: float, rh1: float, shape: String, rough: float, ds := 1.08, is_main := false) -> PackedVector3Array:
	if pts.size() < 2:
		return pts
	var dense := _catmull(pts, 8) if shape != "slot" else _subdivide_linear(pts, 6)
	var samples := _resample(dense, ds)
	var frames := _frames(samples)
	var n := samples.size()
	for i in range(n):
		var t := float(i) / float(maxi(1, n - 1))
		var rw := lerpf(rw0, rw1, t)
		var rh := lerpf(rh0, rh1, t)
		var fr: Array = frames[i]
		_section(samples[i], fr[0], fr[1], rw, rh, shape, rough)
	_axis_total_m += _poly_length(samples)
	_passages.append(samples)
	if is_main:
		_main_paths.append(samples)
	return samples


static func _subdivide_linear(pts: PackedVector3Array, per_seg: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in range(pts.size() - 1):
		for j in range(per_seg):
			out.append(pts[i].lerp(pts[i + 1], float(j) / float(per_seg)))
	out.append(pts[pts.size() - 1])
	return out


func _carve_hall(center: Vector3, rx: float, ry: float, rz: float, rough: float, pillar_r := 0.0, inset := 0.85) -> void:
	var y_lo := -ry * 0.78
	var y_hi := ry
	var lo := y_lo + minf(inset, ry * 0.35)
	var hi := y_hi - minf(inset, ry * 0.35)
	var n_y := maxi(1, int(ceil(maxf(0.0, hi - lo) / 1.05)))
	var max_s := 1.25
	var rough_m := rough * minf(rx, rz) * 0.2
	for j in range(n_y + 1):
		var y := lerpf(lo, hi, float(j) / float(n_y)) if n_y > 0 else 0.0
		var denom := ry if y >= 0.0 else maxf(0.1, ry * 0.78)
		var k := sqrt(maxf(0.0, 1.0 - (y / denom) * (y / denom)))
		var wx := maxf(0.0, rx * k - inset)
		var wz := maxf(0.0, rz * k - inset)
		var wob := _noise.get_noise_3dv(center + Vector3(0, y * 1.4, 0.0)) * rough_m
		wx = maxf(0.0, wx + wob)
		wz = maxf(0.0, wz + wob * 0.7)
		var n_z := maxi(1, int(ceil(2.0 * wz / 1.1))) if wz > 0.06 else 0
		for iz in range(n_z + 1):
			var z := 0.0 if n_z == 0 else lerpf(-wz, wz, float(iz) / float(n_z))
			if absf(z) > maxf(wz, 0.001) + 0.01:
				continue
			var xch := wx * sqrt(maxf(0.0, 1.0 - (z / maxf(wz, 0.01)) * (z / maxf(wz, 0.01)))) if wz > 0.06 else wx
			var nx := maxi(1, int(ceil(2.0 * xch / max_s))) if xch > 0.06 else 0
			for ix in range(nx + 1):
				var x := 0.0 if nx == 0 else lerpf(-xch, xch, float(ix) / float(nx))
				if pillar_r > 0.0 and Vector2(x, z).length() < pillar_r:
					continue
				_sink.add(center + Vector3(x, y, z))
	_axis_total_m += maxf(1.0, ry * 0.4)
	_chambers.append({"pos": center, "radii": Vector3(rx, ry, rz), "floor_y": center.y + y_lo, "pillar": pillar_r})
	_light_points.append(center + Vector3(0.0, ry * 0.25, 0.0))


func _slope_entrance(anchor_under: Vector3, out_dir: Vector3, r_in: float, shape := "arch", rough := 0.7, kind := "Наклонный вход") -> Dictionary:
	var d := Vector3(out_dir.x, 0.0, out_dir.z)
	if d.length_squared() < 1e-5:
		d = _dir_h()
	d = d.normalized()
	var gy0 := _gy(anchor_under.x, anchor_under.z)
	var depth := maxf(r_in * 2.2, gy0 - anchor_under.y)
	var run := maxf(r_in * 3.0, depth / 0.60)
	var mxz := Vector2(anchor_under.x, anchor_under.z) + Vector2(d.x, d.z) * run
	var mgy := _gy(mxz.x, mxz.y)
	var p1 := Vector3(lerpf(anchor_under.x, mxz.x, 0.33), lerpf(anchor_under.y, mgy, 0.33), lerpf(anchor_under.z, mxz.y, 0.33))
	var p2 := Vector3(lerpf(anchor_under.x, mxz.x, 0.72), lerpf(anchor_under.y, mgy, 0.75), lerpf(anchor_under.z, mxz.y, 0.72))
	p1 = _fit_cover(p1, r_in * 0.9, maxf(0.5, r_in * 0.45))
	p2 = _fit_cover(p2, r_in * 0.9, maxf(0.4, r_in * 0.35))
	var p3 := Vector3(mxz.x, mgy + r_in * 0.5, mxz.y)
	var p4 := p3 + d * (r_in * 1.5) + Vector3(0.0, r_in * 0.15, 0.0)
	var samples := _carve_poly(PackedVector3Array([anchor_under, p1, p2, p3, p4]), r_in, r_in * 0.95, r_in * 1.12, r_in, shape, rough)
	var s_pos := Vector3(mxz.x, mgy, mxz.y)
	var outside := s_pos + d * (r_in * 2.6) + Vector3(0.0, 0.8, 0.0)
	outside.y = maxf(outside.y, _gy(outside.x, outside.z) + 0.8)
	var ent := {"surface_pos": s_pos, "outside_pos": outside, "look_target": anchor_under, "inside_start": anchor_under, "kind": kind}
	_entrances.append(ent)
	return ent


func _shaft_entrance(anchor_under: Vector3, r_shaft: float, funnel := true, offset := Vector2.ZERO, label := "Провальный вход") -> Dictionary:
	var txz := Vector2(anchor_under.x + offset.x, anchor_under.z + offset.y)
	var max_g := _gy(txz.x, txz.y)
	for k in range(8):
		var a := TAU * float(k) / 8.0
		for rad in [r_shaft, r_shaft * 1.6]:
			max_g = maxf(max_g, _gy(txz.x + cos(a) * rad, txz.y + sin(a) * rad))
	var top_y := max_g + r_shaft * 0.7 + 1.8
	var ctrl := PackedVector3Array()
	var steps := maxi(3, int(ceil((top_y - anchor_under.y) / 7.0)))
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var wig := sin(t * PI * 2.2) * minf(1.6, r_shaft * 0.22) * sin(t * PI)
		var base := anchor_under.lerp(Vector3(txz.x, top_y, txz.y), t)
		base.x += wig
		base.z += cos(t * PI * 1.7) * wig * 0.6
		ctrl.append(base)
	_carve_poly(ctrl, r_shaft, r_shaft, r_shaft, r_shaft, "ellipse", 0.45, 1.05)
	if funnel:
		var f_depth := maxf(2.5, r_shaft * 1.25)
		var f_top_r := r_shaft * 1.9
		var layers := maxi(2, int(ceil(f_depth / 0.9)))
		for j in range(layers + 1):
			var t := float(j) / float(layers)
			var y := lerpf(max_g + 1.8, max_g - f_depth, t)
			var rr := lerpf(f_top_r, r_shaft * 0.95, t)
			_section(Vector3(txz.x, y, txz.y), Vector3.RIGHT, Vector3.BACK, rr, rr, "ellipse", 0.5, 0.85)
	var s_pos := Vector3(txz.x, _gy(txz.x, txz.y), txz.y)
	var ent := {"surface_pos": s_pos, "outside_pos": s_pos + Vector3(0.0, 2.5, 0.0), "look_target": anchor_under, "inside_start": anchor_under, "kind": label}
	_entrances.append(ent)
	return ent


# ---------------------------------------------------------------------------
# 1. Dendritic karst
# ---------------------------------------------------------------------------
func _build_karst_dendritic() -> void:
	var d := _dir_h()
	var side := _perp_h()
	var L := _len
	var rw := _size * 0.5
	var rh := _size * 0.52
	var depth_base := clampf(_size * 0.9 + 4.0, 6.0, 24.0)
	var cover := maxf(2.8, _size * 0.45)
	var n_ctrl := maxi(4, int(round(L / 26.0)))
	var ctrl := PackedVector3Array()
	for i in range(n_ctrl + 1):
		var t := float(i) / float(n_ctrl) - 0.5
		var along := t * L
		var meander := sin(t * TAU * 1.35 + 0.4) * minf(20.0, L * 0.11) + _rng.randf_range(-3.0, 3.0)
		var xz := Vector2(_ox, _oz) + Vector2(d.x, d.z) * along + Vector2(side.x, side.z) * meander
		var dep := depth_base * (1.0 + 0.3 * sin(t * 5.0)) + _rng.randf_range(-1.5, 1.5)
		var y := _gy(xz.x, xz.y) - maxf(dep, rh + cover)
		ctrl.append(Vector3(xz.x, y, xz.y))
	var main := _carve_poly(ctrl, rw * 0.9, rh * 0.9, rw, rh, "keyhole", 0.85, 1.08, true)

	# Breakdown halls along main passage.
	var hall_ts := [0.24, 0.5, 0.76]
	for idx in hall_ts.size():
		var t: float = hall_ts[idx]
		var p := _sample_poly_at(main, t)
		var hx := _size * _rng.randf_range(0.85, 1.25)
		var hz := _size * _rng.randf_range(0.8, 1.15)
		var hy := _size * _rng.randf_range(0.62, 0.88)
		p = _fit_cover(p + Vector3(0, (hy - rh) * 0.3, 0), hy, cover)
		var pillar := _size * 0.12 if idx == 1 and _size >= 6.0 else 0.0
		_carve_hall(p, hx, hy, hz, 0.8, pillar)

	# Side branches (tributaries) heading in varied directions.
	var n_br := int(round(2.0 + _branch * 5.0 + L / 70.0))
	for b in range(n_br):
		var t0 := (float(b) + 0.6) / float(n_br + 0.8)
		var start := _sample_poly_at(main, clampf(t0, 0.12, 0.9))
		var sgn := 1.0 if b % 2 == 0 else -1.0
		var dir_b := (d * _rng.randf_range(0.2, 0.9) + side * sgn * _rng.randf_range(0.6, 1.2)).normalized()
		var blen := L * _rng.randf_range(0.22, 0.42) * (0.75 + 0.5 * _branch)
		var bctrl := PackedVector3Array([start])
		var bsteps := maxi(2, int(ceil(blen / 18.0)))
		for j in range(1, bsteps + 1):
			var f := float(j) / float(bsteps)
			var wiggle := sin(f * PI * 2.0 + float(b)) * minf(8.0, blen * 0.14)
			var bxz := Vector2(start.x, start.z) + Vector2(dir_b.x, dir_b.z) * (blen * f) + Vector2(side.x, side.z) * wiggle * sgn
			var dep_b := maxf(rw * 1.3 + cover, depth_base * 0.9 + f * 4.0)
			bctrl.append(_fit_cover(Vector3(bxz.x, _gy(bxz.x, bxz.y) - dep_b, bxz.y), rh * 0.7, cover))
		var rw_b := maxf(1.15, rw * _rng.randf_range(0.55, 0.8))
		var br_samples := _carve_poly(bctrl, rw_b, rw_b * 1.05, rw_b * 0.85, rw_b * 0.9, "ellipse", 0.9)
		var end_p := br_samples[br_samples.size() - 1]
		if b % 2 == 0:
			_carve_hall(end_p, _size * 0.55, _size * 0.42, _size * 0.55, 0.85)
		# Some branches emerge on the surface as extra cave mouths.
		if b < 2 or (_branch > 0.65 and b == n_br - 1):
			var out_b := (Vector3(end_p.x - start.x, 0, end_p.z - start.z)).normalized()
			_slope_entrance(end_p, out_b, maxf(1.4, rw_b), "arch", 0.7, "Вход через боковую ветвь")

	# Main upstream sloped entrance and downstream spring exit + 2 sinkhole skylights.
	var start_m := main[0]
	var end_m := main[main.size() - 1]
	_slope_entrance(start_m, -d, rw * 1.15, "arch", 0.7, "Главный вход (пологий)")
	_slope_entrance(end_m, d, rw * 1.1, "arch", 0.7, "Нижний выход / источник")
	_shaft_entrance(_sample_poly_at(main, 0.34), maxf(1.2, rw * 0.38), true, Vector2.ZERO, "Карстовая воронка-провал")
	_shaft_entrance(_sample_poly_at(main, 0.66), maxf(1.2, rw * 0.42), true, Vector2.ZERO, "Провальный вход")


# ---------------------------------------------------------------------------
# 2. Labyrinth karst
# ---------------------------------------------------------------------------
func _build_karst_labyrinth() -> void:
	var cell := maxf(13.0, _size * 2.3)
	var nx := maxi(3, int(round(_len / cell)))
	nx = mini(nx, 14)
	var nz := maxi(3, int(round(nx * (0.45 + 0.45 * _branch))))
	nz = mini(nz, 12)
	cell = _len / float(nx)
	var span_x := cell * float(nx - 1)
	var span_z := cell * float(nz - 1)
	var basis_x := _dir_h()
	var basis_z := _perp_h()
	var nodes := []
	var start_xz := Vector2(_ox, _oz) - Vector2(basis_x.x, basis_x.z) * (span_x * 0.5) - Vector2(basis_z.x, basis_z.z) * (span_z * 0.5)
	var depth0 := maxf(9.0, _size * 1.5 + 4.0)
	var cover := maxf(2.5, _size * 0.42)
	for ix in range(nx):
		var col := []
		for iz in range(nz):
			var wx := start_xz + Vector2(basis_x.x, basis_x.z) * (ix * cell) + Vector2(basis_z.x, basis_z.z) * (iz * cell)
			wx.x += _rng.randf_range(-cell * 0.13, cell * 0.13)
			wx.y += _rng.randf_range(-cell * 0.13, cell * 0.13)
			var dep := depth0 + (1.0 if (ix + iz) % 3 == 0 else 0.0) * _size * 0.55 + _rng.randf_range(-1.0, 1.0)
			col.append(Vector3(wx.x, _gy(wx.x, wx.y) - dep, wx.y))
		nodes.append(col)

	# Spanning tree guarantees connectivity, then extra ring edges controlled by branching.
	var visited := {}
	var edges := {}
	visited[Vector2i(0, 0)] = true
	var frontier := [Vector2i(0, 0)]
	while not frontier.is_empty():
		var cur: Vector2i = frontier[_rng.randi() % frontier.size()]
		var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
		var nexts := []
		for dd: Vector2i in dirs:
			var nb := cur + dd
			if nb.x >= 0 and nb.y >= 0 and nb.x < nx and nb.y < nz and not visited.has(nb):
				nexts.append(nb)
		if nexts.is_empty():
			frontier.erase(cur)
			continue
		var chosen: Vector2i = nexts[_rng.randi() % nexts.size()]
		edges[_edge_key(cur, chosen)] = true
		visited[chosen] = true
		frontier.append(chosen)
	for ix in range(nx):
		for iz in range(nz):
			var cur := Vector2i(ix, iz)
			for dd: Vector2i in [Vector2i(1, 0), Vector2i(0, 1)]:
				var nb := cur + dd
				if nb.x >= nx or nb.y >= nz:
					continue
				var ek := _edge_key(cur, nb)
				if not edges.has(ek) and _rng.randf() < (0.12 + 0.5 * _branch):
					edges[ek] = true

	# Count degrees from edge keys.
	var degree_map := {}
	for ek: String in edges:
		var parts := ek.split("|")
		var a := Vector2i(int(parts[0]), int(parts[1]))
		var b := Vector2i(int(parts[2]), int(parts[3]))
		degree_map[a] = int(degree_map.get(a, 0)) + 1
		degree_map[b] = int(degree_map.get(b, 0)) + 1

	var rw := maxf(1.3, _size * 0.45)
	var rh := maxf(1.3, _size * 0.50)
	var all_paths := []
	for ek: String in edges:
		var parts := ek.split("|")
		var a := Vector2i(int(parts[0]), int(parts[1]))
		var b := Vector2i(int(parts[2]), int(parts[3]))
		var pa: Vector3 = nodes[a.x][a.y]
		var pb: Vector3 = nodes[b.x][b.y]
		var mid := pa.lerp(pb, 0.5)
		mid += Vector3(_rng.randf_range(-1.3, 1.3), _rng.randf_range(-0.5, 0.5), _rng.randf_range(-1.3, 1.3))
		mid = _fit_cover(mid, rh, cover)
		all_paths.append(_carve_poly(PackedVector3Array([pa, mid, pb]), rw, rh, rw, rh, "arch", 0.75))
	# Continuous corridor spine found by BFS along actual carved corridor edges.
	var mid_row := int(nz / 2)
	var adj_g := {}
	for ek: String in edges:
		var pp := ek.split("|")
		var a := Vector2i(int(pp[0]), int(pp[1]))
		var b := Vector2i(int(pp[2]), int(pp[3]))
		if not adj_g.has(a): adj_g[a] = []
		if not adj_g.has(b): adj_g[b] = []
		adj_g[a].append(b)
		adj_g[b].append(a)
	var start_n := Vector2i(0, mid_row)
	var goal_n := Vector2i(nx - 1, mid_row)
	var prev_map := {start_n: start_n}
	var bfs_q := [start_n]
	while not bfs_q.is_empty():
		var u_n: Vector2i = bfs_q.pop_front()
		if u_n == goal_n:
			break
		for v_n: Vector2i in adj_g.get(u_n, []):
			if not prev_map.has(v_n):
				prev_map[v_n] = u_n
				bfs_q.append(v_n)
	var spine := PackedVector3Array()
	var cur_p := goal_n
	if prev_map.has(cur_p):
		while true:
			spine.append(nodes[cur_p.x][cur_p.y])
			if cur_p == start_n:
				break
			cur_p = prev_map[cur_p]
		spine.reverse()
	else:
		for ix in range(nx):
			spine.append(nodes[ix][mid_row])
	_main_paths.append(_resample(spine, 1.5))
	_axis_total_m = 0.0
	for p: PackedVector3Array in all_paths:
		_axis_total_m += _poly_length(p)

	# Chambers at high-degree junctions (cap to ~6).
	var hall_budget := clampi(int(nx * nz / 5.0), 3, 8)
	var placed_halls := 0
	var keys_sorted := degree_map.keys()
	keys_sorted.sort_custom(func(a, b): return int(degree_map[a]) > int(degree_map[b]))
	for node_key: Vector2i in keys_sorted:
		if placed_halls >= hall_budget:
			break
		if int(degree_map[node_key]) < 3 and placed_halls < 2:
			continue
		var p: Vector3 = nodes[node_key.x][node_key.y]
		_carve_hall(p, _size * 0.62, _size * 0.55, _size * 0.62, 0.8)
		placed_halls += 1

	# Entrances: two sloped mouths from outer nodes + 2-3 vertical shafts.
	var corners := [Vector2i(0, 0), Vector2i(nx - 1, nz - 1), Vector2i(nx - 1, 0), Vector2i(0, nz - 1)]
	var c0: Vector3 = nodes[0][0]
	var c1: Vector3 = nodes[nx - 1][nz - 1]
	_slope_entrance(c0, -basis_x - basis_z, rw * 1.1, "arch", 0.7, "Боковой вход А")
	_slope_entrance(c1, basis_x + basis_z, rw * 1.1, "arch", 0.7, "Боковой вход Б")
	var n_sky := clampi(1 + int(round(_branch * 2.0)), 1, 3)
	for i in range(n_sky):
		var idx_x := 1 + (i * maxi(1, nx - 2)) / maxi(1, n_sky)
		var idx_z := (nz - 2) if i % 2 == 0 else 1
		_shaft_entrance(nodes[idx_x][idx_z], maxf(1.1, rw * 0.55), true, Vector2.ZERO, "Карстовый провал")
	# Ignore unused warning for corners.
	var _unused := corners


static func _edge_key(a: Vector2i, b: Vector2i) -> String:
	if a.x < b.x or (a.x == b.x and a.y < b.y):
		return "%d|%d|%d|%d" % [a.x, a.y, b.x, b.y]
	return "%d|%d|%d|%d" % [b.x, b.y, a.x, a.y]


static func _sample_poly_at(pts: PackedVector3Array, t: float) -> Vector3:
	if pts.is_empty():
		return Vector3.ZERO
	if pts.size() == 1:
		return pts[0]
	var f := clampf(t, 0.0, 1.0) * float(pts.size() - 1)
	var i := mini(pts.size() - 2, int(floor(f)))
	return pts[i].lerp(pts[i + 1], f - float(i))


# ---------------------------------------------------------------------------
# 3. Vertical karst pit / shaft
# ---------------------------------------------------------------------------
func _build_karst_shaft() -> void:
	var depth := _len
	var r_shaft := maxf(2.0, _size * 0.46)
	var top_g := _gy(_ox, _oz)
	var bottom_y := top_g - depth
	var cover := 3.0

	# Slightly sinuous vertical main well from funnel throat down to bottom hall.
	var well_ctrl := PackedVector3Array()
	var stages := 7
	for i in range(stages + 1):
		var t := float(i) / float(stages)
		var off_x := sin(t * TAU * 0.9) * r_shaft * 0.35
		var off_z := cos(t * TAU * 0.8) * r_shaft * 0.3
		well_ctrl.append(Vector3(_ox + off_x, lerpf(top_g + 2.0, bottom_y + _size * 0.25, t), _oz + off_z))
	var well := _carve_poly(well_ctrl, r_shaft * 0.92, r_shaft * 0.92, r_shaft * 1.05, r_shaft * 1.05, "ellipse", 0.8, 1.05, true)

	# Broad surface funnel (sinkhole doline) widening upward.
	var f_layers := 10
	var f_top := top_g + 3.5
	var f_depth := maxf(6.0, _size * 0.85)
	for j in range(f_layers + 1):
		var t := float(j) / float(f_layers)
		var y := lerpf(f_top, f_top - f_depth, t)
		var r := lerpf(r_shaft * 2.5, r_shaft * 0.95, pow(t, 0.8))
		_section(Vector3(_ox, y, _oz), Vector3.RIGHT, Vector3.BACK, r, r, "ellipse", 0.65)
	_entrances.append({"surface_pos": Vector3(_ox, _gy(_ox, _oz), _oz), "outside_pos": Vector3(_ox + r_shaft * 2.6, _gy(_ox + r_shaft * 2.6, _oz) + 0.8, _oz), "look_target": Vector3(_ox, bottom_y, _oz), "inside_start": Vector3(_ox, bottom_y, _oz), "kind": "Провальная воронка над шахтой"})

	# Bottom dome hall and side galleries at two depths.
	var bottom_center := Vector3(_ox, bottom_y - _size * 0.1, _oz)
	_carve_hall(bottom_center, _size * 1.05, _size * 0.85, _size * 1.0, 0.85, _size * 0.11 if _size > 7.0 else 0.0)
	var galleries := 1 + (1 if _branch > 0.35 else 0)
	for g in range(galleries):
		var at_depth_t := 0.62 if g == 0 else 0.96
		var start := _sample_poly_at(well, at_depth_t)
		var dir_g := _dir_h(g * 2.1 + 0.3).normalized()
		var glen := depth * (0.48 if g == 0 else 0.34) + _size * 1.6
		var gctrl := PackedVector3Array([start])
		for s in range(1, 5):
			var f := float(s) / 4.0
			var p := start + dir_g * (glen * f) + Vector3(-dir_g.z, 0, dir_g.x) * sin(f * PI * 2.0) * 4.0
			p.y = minf(start.y, _gy(p.x, p.z) - (_size * 0.6 + cover))
			gctrl.append(p)
		var grw := _size * 0.34
		_carve_poly(gctrl, grw, grw * 1.05, grw, grw * 1.05, "arch", 0.8)
		var end_g := gctrl[gctrl.size() - 1]
		_carve_hall(end_g, _size * 0.85, _size * 0.68, _size * 0.85, 0.85)

	# Walkable sloped side rift from surface down to mid/bottom so a player on foot can descend.
	var rift_dir := _dir_h(0.75).normalized()
	var rift_start := bottom_center + Vector3(0, _size * 0.25, 0)
	_slope_entrance(rift_start, rift_dir, maxf(1.8, _size * 0.2), "arch", 0.85, "Наклонная щель для спуска")
	# Longitudinal cut plane through the vertical shaft axis and sloped rift.
	_cc_override = Vector3(_ox, lerpf(top_g, bottom_y, 0.48), _oz)
	_cn_override = Vector3(-rift_dir.z, 0.0, rift_dir.x).normalized()


# ---------------------------------------------------------------------------
# 4. Lava tube
# ---------------------------------------------------------------------------
func _build_lava_tube() -> void:
	var d := _dir_h()
	var side := _perp_h()
	var L := _len
	var rw := _size * 0.5
	var rh := _size * 0.36
	var n_ctrl := maxi(5, int(round(L / 24.0)))
	var ctrl := PackedVector3Array()
	var base_dep := maxf(rh * 2.6 + 3.5, _size * 1.15 + 4.0)
	for i in range(n_ctrl + 1):
		var t := float(i) / float(n_ctrl) - 0.5
		var along := t * L
		var meander := sin(t * TAU * 1.1 + 0.7) * minf(16.0, L * 0.065) + _rng.randf_range(-2.0, 2.0)
		var xz := Vector2(_ox, _oz) + Vector2(d.x, d.z) * along + Vector2(side.x, side.z) * meander
		# Gentle downhill lava flow grade: upstream higher, downstream lower.
		var grade_drop := -t * L * 0.045
		var gy := _gy(xz.x, xz.y)
		var y := minf(gy - (rh + 3.0), gy - base_dep + grade_drop)
		ctrl.append(Vector3(xz.x, y, xz.y))
	var main := _carve_poly(ctrl, rw, rh, rw * 0.95, rh * 0.95, "arch", 0.42, 1.05, true)

	# Skylights along the tube roof — signature of lava tubes.
	var n_sky := clampi(int(round(L / 55.0)) + int(round(_branch * 2.0)), 1, 6)
	for i in range(n_sky):
		var t := 0.18 + 0.64 * float(i) / float(maxi(1, n_sky - 1)) if n_sky > 1 else 0.5
		var p := _sample_poly_at(main, t)
		_shaft_entrance(p + Vector3(0, rh * 0.35, 0), maxf(1.3, rw * 0.36), true, Vector2.ZERO, "Провал в крыше трубки (skylight)")

	# Shallow-angle branch tube.
	if _branch > 0.2:
		var start := _sample_poly_at(main, 0.42)
		var dir_b := (d * 0.92 + side * 0.38).normalized()
		var blen := L * (0.25 + 0.2 * _branch)
		var bctrl := PackedVector3Array([start])
		for j in range(1, 5):
			var f := float(j) / 4.0
			var bxz := Vector2(start.x, start.z) + Vector2(dir_b.x, dir_b.z) * (blen * f)
			bctrl.append(_fit_cover(Vector3(bxz.x, start.y - blen * f * 0.03, bxz.y), rh * 0.8, 3.0))
		_carve_poly(bctrl, rw * 0.72, rh * 0.72, rw * 0.6, rh * 0.62, "arch", 0.4)
		_slope_entrance(bctrl[bctrl.size() - 1], dir_b, rw * 0.65, "arch", 0.45, "Выход из боковой трубки")

	# Wide low lava chamber with basalt column pillars and entrance tube mouth.
	var mid_hall := _sample_poly_at(main, 0.55)
	_carve_hall(mid_hall, rw * 1.55, rh * 1.35, rw * 1.4, 0.4)
	_slope_entrance(main[0], -d, rw * 0.95, "arch", 0.4, "Главный вход в лавовую трубку")
	_slope_entrance(main[main.size() - 1], d, rw * 0.85, "arch", 0.4, "Торцевой выход")


# ---------------------------------------------------------------------------
# 5. Sea cave (carved into coastal slope)
# ---------------------------------------------------------------------------
func _find_slope_face(target_len: float) -> Dictionary:
	# Search outward from (ox, oz) for strong uphill grade so grotto bores into rock.
	var best_score := -1e9
	var best_pos := Vector2(_ox, _oz)
	var best_uphill := _dir_h()
	var target_slope := clampf((_size * 1.1) / maxf(8.0, target_len * 0.45), 0.14, 0.55)
	for ring in range(1, 12):
		var radius := float(ring) * 22.0
		for k in range(16):
			var a := TAU * float(k) / 16.0
			var x := _ox + cos(a) * radius
			var z := _oz + sin(a) * radius
			var h_c := _gy(x, z)
			var hx1 := _gy(x + 12.0, z)
			var hx0 := _gy(x - 12.0, z)
			var hz1 := _gy(x, z + 12.0)
			var hz0 := _gy(x, z - 12.0)
			var grad := Vector2((hx1 - hx0) / 24.0, (hz1 - hz0) / 24.0)
			var g := grad.length()
			if g < 0.04:
				continue
			# Prefer slope matching cave proportions and close to requested site.
			var score := -absf(g - target_slope) * 4.0 - radius * 0.004
			if score > best_score:
				best_score = score
				best_pos = Vector2(x, z)
				best_uphill = Vector3(grad.x, 0.0, grad.y).normalized()
	return {"pos": best_pos, "uphill": best_uphill, "grade": best_score}


func _build_sea_cave() -> void:
	var face := _find_slope_face(_len)
	var origin := face.pos as Vector2
	var up_slope := (face.uphill as Vector3).normalized()
	var shore := Vector3(-up_slope.z, 0.0, up_slope.x).normalized()
	_ox = origin.x
	_oz = origin.y
	var S := _size
	var L := _len
	var rw := S * 0.46
	var rh := S * 0.44

	# Mouth at slope toe; tunnel bores inland following wave action along joints.
	var mouth_g := _gy(origin.x, origin.y)
	var start_in := Vector3(origin.x, mouth_g + rh * 0.12, origin.y)
	var inner := start_in + up_slope * L
	var in_g := _gy(inner.x, inner.z)
	# Keep passage under slope cover while following coastal joint.
	var mid1 := start_in.lerp(inner, 0.33) + shore * (_rng.randf_range(-1.5, 1.5))
	var mid2 := start_in.lerp(inner, 0.68) + shore * (_rng.randf_range(-1.5, 1.5))
	mid1.y = minf(mid1.y + L * 0.06, _gy(mid1.x, mid1.z) - rh - 3.0)
	mid2.y = minf(mid2.y + L * 0.08, _gy(mid2.x, mid2.z) - rh - 3.5)
	var main := _carve_poly(PackedVector3Array([start_in, mid1, mid2, inner]), rw, rh, rw * 0.85, rh * 0.85, "arch", 0.85, 1.05, true)

	# Wide entrance bell arch and terminal grotto.
	_carve_hall(start_in + up_slope * (rw * 0.9) + Vector3(0, rh * 0.15, 0), rw * 1.25, rh * 1.15, rw * 1.2, 0.7)
	_carve_hall(inner, rw * 1.35, rh * 1.2, rw * 1.45, 0.85)

	# Blowhole chimney from inner grotto ceiling to surface (narrow).
	var blow_top_g := _gy(inner.x, inner.z)
	var blow_ctrl := PackedVector3Array([inner + Vector3(0, rh * 0.4, 0), Vector3(inner.x + shore.x * 2.0, lerpf(inner.y, blow_top_g, 0.55), inner.z + shore.z * 2.0), Vector3(inner.x + shore.x * 2.6, blow_top_g + 3.5, inner.z + shore.z * 2.6)])
	_carve_poly(blow_ctrl, maxf(0.9, rw * 0.14), maxf(0.9, rw * 0.14), maxf(0.9, rw * 0.14), maxf(0.9, rw * 0.14), "ellipse", 0.5, 1.0)

	# Optional second entrance / coastal arch through headland when branching high.
	if _branch > 0.38:
		var side_m := start_in + shore * (S * 1.05)
		var join_m := mid2
		_carve_poly(PackedVector3Array([side_m, side_m.lerp(join_m, 0.5) + up_slope * 2.0, join_m]), rw * 0.8, rh * 0.8, rw * 0.8, rh * 0.8, "arch", 0.8)
		_carve_hall(side_m, rw * 1.05, rh * 0.95, rw * 1.05, 0.7)
		_entrances.append({"surface_pos": Vector3(side_m.x, _gy(side_m.x, side_m.z), side_m.z), "outside_pos": side_m - up_slope * (rw * 2.4) + Vector3(0, 0.8, 0), "look_target": join_m, "inside_start": join_m, "kind": "Второй грот / морская арка"})

	# Explicit entrance record on slope face (mouth already cut open by start_in above local ground).
	_entrances.push_front({"surface_pos": Vector3(start_in.x, _gy(start_in.x, start_in.z), start_in.z), "outside_pos": start_in - up_slope * (rw * 2.8) + Vector3(0.0, 0.8, 0.0), "look_target": inner, "inside_start": inner, "kind": "Морской портал в склоне"})
	# Also clear portal opening just above ground to guarantee wide open arch on face.
	_section(start_in + Vector3(0, rh * 0.25, 0) - up_slope * 1.0, shore, Vector3.UP, rw, rh, "arch", 0.6)
	# Slice along the grotto axis from slope portal to inner dome.
	_cc_override = start_in.lerp(inner, 0.45)
	_cn_override = shore.normalized()


# ---------------------------------------------------------------------------
# 6. Tectonic / crevice fissure caves
# ---------------------------------------------------------------------------
func _build_tectonic_fissure() -> void:
	var rw := maxf(1.3, _size * 0.14) # half-width -> narrow slot ~0.28*S wide
	var rh := maxf(2.5, _size * 0.5)  # half-height -> tall slot ~S high
	var L := _len
	var az1 := _dir_h(0.0)
	var cover := maxf(3.0, _size * 0.22)
	var n_parallel := 2 + int(round(_branch * 2.0))
	var spacing_f := maxf(rw * 3.4, _size * 0.78)
	var perp_xz := Vector2(_perp_h().x, _perp_h().z)
	var az1_xz := Vector2(az1.x, az1.z)

	var fissures: Array = []
	var n_seg := clampi(int(round(L / maxf(10.0, _size * 1.4))), 4, 14)
	var seg_len := (L / float(n_seg)) * float(n_parallel) * 0.42
	for p in range(n_parallel):
		var lateral := (float(p) - float(n_parallel - 1) * 0.5) * spacing_f
		var origin_xz := Vector2(_ox, _oz) - az1_xz * (L * 0.42) + perp_xz * lateral
		var pts := PackedVector3Array()
		var cur_xz := origin_xz
		var use_a1 := true
		for s in range(n_seg):
			var dir2 := az1_xz if use_a1 else perp_xz
			if not use_a1 and p % 2 == 1:
				dir2 = -dir2
			var step_l := seg_len * (1.0 if use_a1 else 0.5) * _rng.randf_range(0.85, 1.15)
			cur_xz += dir2 * step_l
			var g := _gy(cur_xz.x, cur_xz.y)
			var depth := rh + cover + _rng.randf_range(0.0, 3.5)
			pts.append(Vector3(cur_xz.x, g - depth, cur_xz.y))
			use_a1 = not use_a1
		# Normalize planar zig-zag length to requested L.
		var xz_len := 0.0
		for i in range(1, pts.size()):
			xz_len += Vector2(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z).length()
		var scale_xz := L / maxf(1.0, xz_len)
		for i in range(pts.size()):
			var nx2 := pts[0].x + (pts[i].x - pts[0].x) * scale_xz
			var nz2 := pts[0].z + (pts[i].z - pts[0].z) * scale_xz
			pts[i] = Vector3(nx2, _gy(nx2, nz2) - (rh + cover + float(i % 3)), nz2)
		var samples := _carve_sharp_poly(pts, rw, rh, "slot", 0.5)
		fissures.append(samples)
		_axis_total_m += _poly_length(samples)
		if p == 0:
			_main_paths.append(samples)

	# Cross-links between neighbouring parallel fissures.
	for p in range(1, fissures.size()):
		var fa: PackedVector3Array = fissures[p - 1]
		var fb: PackedVector3Array = fissures[p]
		if fa.is_empty() or fb.is_empty():
			continue
		for f in [0.35, 0.72]:
			var pa := _sample_poly_at(fa, f)
			var pb := _sample_poly_at(fb, f)
			var link := _carve_sharp_poly(PackedVector3Array([pa, pb]), rw * 0.85, rh * 0.85, "slot", 0.45)
			_axis_total_m += _poly_length(link)

	# Open tension-crack trenches on the surface leading down into two fissures.
	for p in range(mini(2, fissures.size())):
		var f0: PackedVector3Array = fissures[p]
		if f0.size() < 2:
			continue
		var fissure_pt := f0[0]
		var gx := fissure_pt.x
		var gz := fissure_pt.z
		var gy := _gy(gx, gz)
		# Trench runs along az1 on the surface and drops to fissure level at inner end.
		_carve_column(Vector3(gx, gy + 2.5, gz), fissure_pt, rw * 1.1)
		var outer := Vector3(gx - az1.x * (rw * 3.0), gy, gz - az1.z * (rw * 3.0))
		_carve_column(Vector3(outer.x, gy + 2.2, outer.z), Vector3(outer.x, _gy(outer.x, outer.z) - rh * 0.7, outer.z), rw * 1.05)
		_carve_sharp_poly(PackedVector3Array([Vector3(outer.x, _gy(outer.x, outer.z) - rh * 0.7, outer.z), fissure_pt]), rw, rh * 0.8, "slot", 0.4)
		var s_pos := Vector3(gx, gy, gz)
		var out_pos := Vector3(outer.x - az1.x * 2.0, 0.0, outer.z - az1.z * 2.0)
		out_pos.y = _gy(out_pos.x, out_pos.z) + 0.8
		_entrances.append({"surface_pos": s_pos, "outside_pos": out_pos, "look_target": f0[mini(2, f0.size() - 1)], "inside_start": fissure_pt, "kind": "Открытая тектоническая щель"})
	if not fissures.is_empty():
		var f0p: PackedVector3Array = fissures[0]
		var fc0 := _sample_poly_at(f0p, 0.5)
		var ta := _sample_poly_at(f0p, 0.35)
		var tb := _sample_poly_at(f0p, 0.65)
		var lt := Vector3(tb.x - ta.x, 0.0, tb.z - ta.z).normalized()
		if lt.length_squared() < 0.2:
			lt = az1.normalized()
		_cc_override = fc0
		_cn_override = Vector3(-lt.z, 0.0, lt.x).normalized()


func _carve_column(a: Vector3, b: Vector3, r: float) -> void:
	var samples := _resample(PackedVector3Array([a, b]), 0.95)
	var frames := _frames(samples)
	for i in range(samples.size()):
		var fr: Array = frames[i]
		_section(samples[i], fr[0], fr[1], r, r, "ellipse", 0.35, 0.85, 1.2, 1.05)


func _carve_sharp_poly(pts: PackedVector3Array, rw: float, rh: float, shape: String, rough: float) -> PackedVector3Array:
	# Straight segments preserving sharp tectonic corners, with dense overlap at corners.
	var samples := _subdivide_linear(pts, 10)
	samples = _resample(samples, 1.0)
	var frames := _frames(samples)
	for i in range(samples.size()):
		var fr: Array = frames[i]
		_section(samples[i], fr[0], fr[1], rw, rh, shape, rough, 0.85, 1.2, 1.05)
	_passages.append(samples)
	return samples


# ---------------------------------------------------------------------------
# 7. Talus / boulder interstitial caves
# ---------------------------------------------------------------------------
func _build_talus_boulder() -> void:
	var span := _len
	var pocket_r := maxf(2.2, _size * 0.52)
	var step_xy := pocket_r * 2.05 + 1.3 # leaves rock boulders between pockets
	var half_span := span * 0.5
	var nxz := maxi(2, int(round(half_span / (step_xy * 0.5))))
	nxz = mini(nxz, 9)
	var layers := clampi(int(round(_size / maxf(3.0, _size * 0.42))), 2, 3)
	var nodes_by_layer := []
	var all_nodes := []
	for ly in range(layers):
		var row_pts := []
		var y_frac := float(ly) / float(maxi(1, layers - 1)) - 0.5
		for ix in range(-nxz, nxz + 1):
			var r_ := []
			for iz in range(-nxz, nxz + 1):
				var x := _ox + ix * step_xy * 0.62 + _rng.randf_range(-1.0, 1.0)
				var z := _oz + iz * step_xy * 0.62 + _rng.randf_range(-1.0, 1.0)
				# Round footprint of talus pile; upper layers narrower.
				var rr := Vector2(x - _ox, z - _oz).length() / maxf(1.0, half_span)
				var allow := (1.05 - 0.35 * absf(y_frac)) if absf(y_frac) > 0.25 else 1.08
				if rr > allow:
					r_.append(Vector3.INF)
					continue
				var gy := _gy(x, z)
				# Top layer near surface (some poke out -> surface boulder openings), lower deeper.
				var dep := (float(layers - 1 - ly) * pocket_r * 1.25) + pocket_r * 0.85
				var y := gy - dep
				var p := Vector3(x, y, z)
				r_.append(p)
				all_nodes.append(p)
			row_pts.append(r_)
		nodes_by_layer.append(row_pts)
		var _u := y_frac

	# Carve irregular boulder-sized void pockets (flattened domes).
	for p: Vector3 in all_nodes:
		var rx := pocket_r * _rng.randf_range(0.66, 0.82)
		var rz := pocket_r * _rng.randf_range(0.66, 0.82)
		var ry := pocket_r * _rng.randf_range(0.52, 0.68)
		_carve_hall(p, rx, ry, rz, 1.15)

	# Connect neighbouring pockets with narrow crevices so network is connected.
	# Connect within each layer grid and vertically between layers.
	var idx_map := {}
	for ly in range(layers):
		for ix in range(2 * nxz + 1):
			for iz in range(2 * nxz + 1):
				var p: Vector3 = nodes_by_layer[ly][ix][iz]
				if p == Vector3.INF:
					continue
				idx_map[Vector3i(ly, ix, iz)] = p
	var adj_t := {}
	var link_len_sum := 0.0
	for key: Vector3i in idx_map:
		var p: Vector3 = idx_map[key]
		for off: Vector3i in [Vector3i(0, 1, 0), Vector3i(0, 0, 1), Vector3i(1, 1, 1)]:
			var nk := key + off
			if off.x == 1 and (key.y % 2 != 0 or key.z % 3 != 0):
				continue
			if not idx_map.has(nk):
				continue
			var q: Vector3 = idx_map[nk]
			var dist := p.distance_to(q)
			if dist > pocket_r * 5.5:
				continue
			if dist < pocket_r * 2.3 and _rng.randf() > 0.75:
				continue
			var mid := p.lerp(q, 0.5) + Vector3(_rng.randf_range(-0.8, 0.8), 0, _rng.randf_range(-0.8, 0.8))
			_carve_sharp_poly(PackedVector3Array([p, mid, q]), maxf(1.05, pocket_r * 0.24), maxf(1.2, pocket_r * 0.36), "slot", 0.7)
			link_len_sum += dist
			if not adj_t.has(key): adj_t[key] = []
			if not adj_t.has(nk): adj_t[nk] = []
			adj_t[key].append(nk)
			adj_t[nk].append(key)
	_axis_total_m = link_len_sum

	# Longest shortest-path chain through pocket graph -> follows carved crevices and pockets.
	if not idx_map.is_empty():
		var bfs_start: Vector3i = idx_map.keys()[0]
		for step_bfs in range(2):
			var dist_map := {bfs_start: 0}
			var prev_t := {}
			var queue := [bfs_start]
			while not queue.is_empty():
				var uk: Vector3i = queue.pop_front()
				for vk: Vector3i in adj_t.get(uk, []):
					if not dist_map.has(vk):
						dist_map[vk] = int(dist_map[uk]) + 1
						prev_t[vk] = uk
						queue.append(vk)
			var far_k: Vector3i = bfs_start
			var best_d := 0
			for kk: Vector3i in dist_map:
				if int(dist_map[kk]) > best_d:
					best_d = int(dist_map[kk])
					far_k = kk
			if step_bfs == 0:
				bfs_start = far_k
			else:
				var chain_pts := PackedVector3Array()
				var ck_t := far_k
				if prev_t.has(ck_t):
					while true:
						chain_pts.append(idx_map[ck_t])
						if ck_t == bfs_start:
							break
						ck_t = prev_t[ck_t]
					chain_pts.reverse()
					_main_paths.append(_resample(chain_pts, 1.2))
				else:
					_main_paths.append(_resample(PackedVector3Array([idx_map[bfs_start]]), 1.0))

	# Multiple irregular openings to the surface between boulders.
	var top_layer: Array = nodes_by_layer[layers - 1]
	var openings := 0
	for ix in range(0, 2 * nxz + 1, 2):
		for iz in range(0, 2 * nxz + 1, 2):
			var p: Vector3 = top_layer[ix][iz]
			if p == Vector3.INF:
				continue
			openings += 1
			if openings % 2 == 1 or _branch > 0.5:
				var gy := _gy(p.x, p.z)
				var top := Vector3(p.x + _rng.randf_range(-1.0, 1.0), gy + 2.8, p.z + _rng.randf_range(-1.0, 1.0))
				_carve_sharp_poly(PackedVector3Array([p, p.lerp(top, 0.5), top]), maxf(1.1, pocket_r * 0.26), maxf(1.3, pocket_r * 0.34), "slot", 0.8)
				if openings <= 3:
					_entrances.append({"surface_pos": Vector3(p.x, gy, p.z), "outside_pos": Vector3(p.x + 2.5, gy + 1.2, p.z + 2.5), "look_target": p, "inside_start": p, "kind": "Щель между валунами"})
	# Ensure at least a couple of outside spawn entrances recorded.
	if _entrances.is_empty():
		var p0 := Vector3(_ox, _gy(_ox, _oz) - pocket_r, _oz)
		_shaft_entrance(p0, maxf(1.2, pocket_r * 0.3), false, Vector2.ZERO, "Вход в валунное навалование")


# ---------------------------------------------------------------------------
# 8. Aeolian alcove / tafoni arches
# ---------------------------------------------------------------------------
func _build_aeolian_alcove() -> void:
	var face := _find_slope_face(_size * 1.6)
	var origin := face.pos as Vector2
	var up_slope := (face.uphill as Vector3).normalized()
	var along_wall := Vector3(-up_slope.z, 0.0, up_slope.x).normalized()
	_ox = origin.x
	_oz = origin.y
	var L := _len
	var S := _size
	var n_alcoves := clampi(int(round(L / maxf(10.0, S * 0.95))), 2, 6)
	var span := maxf(L * 0.75, S * float(n_alcoves - 1) * 0.92)
	var centers := []

	# Series of wide shallow alcoves along slope face with rock fins between them.
	for i in range(n_alcoves):
		var t := 0.0 if n_alcoves == 1 else (float(i) / float(n_alcoves - 1) - 0.5)
		var xz := origin + Vector2(along_wall.x, along_wall.z) * (t * span)
		var gy := _gy(xz.x, xz.y)
		# Place grotto back from slope face into the rock, mouth opens on face.
		var inset_back := S * 0.32
		var cx := xz.x + up_slope.x * inset_back
		var cz := xz.y + up_slope.z * inset_back
		var gy_c := _gy(cx, cz)
		var c := Vector3(cx, lerpf(gy, gy_c, 0.35) + S * 0.16, cz)
		var rx := S * 0.56
		var ry := S * 0.42
		var rz := S * 0.50
		# Use oriented hall via rotated carving in local wall axes:
		_oriented_hall(c, along_wall, Vector3.UP, up_slope, Vector3(rx, ry, rz), 0.5)
		# Open wide mouth apron on the slope face itself so every alcove opens clearly.
		var mouth_p := Vector3(xz.x, gy + ry * 0.12, xz.y) - up_slope * (S * 0.12)
		_section_oriented_arch(mouth_p, along_wall, Vector3.UP, rx * 1.02, ry * 0.95, 0.5, up_slope)
		centers.append(c)
		_entrances.append({"surface_pos": Vector3(xz.x, gy, xz.y), "outside_pos": Vector3(xz.x - up_slope.x * (S * 0.85), 0, xz.y - up_slope.z * (S * 0.85)), "look_target": c, "inside_start": c, "kind": "Вход в эоловый грот"})
		_entrances[_entrances.size() - 1].outside_pos.y = _gy(_entrances[_entrances.size() - 1].outside_pos.x, _entrances[_entrances.size() - 1].outside_pos.z) + 1.0

	# Natural arch windows / bridges through fins between adjacent alcoves (back of rock bridge).
	for i in range(n_alcoves - 1):
		var a: Vector3 = centers[i]
		var b: Vector3 = centers[i + 1]
		var mid := a.lerp(b, 0.5) + up_slope * (S * 0.38)
		var arch_pts := PackedVector3Array([a + up_slope * (S * 0.12), mid + Vector3(0, S * 0.12, 0), b + up_slope * (S * 0.12)])
		_carve_oriented_poly(arch_pts, S * 0.20, S * 0.26, 0.45)

	# Tafoni honeycomb niches embedded in alcove walls and ceiling edges.
	var niches := int(round(10.0 + _branch * 18.0))
	for n in range(niches):
		var pick_c: Vector3 = centers[n % centers.size()]
		var ang := _rng.randf_range(0.0, TAU)
		var off := along_wall * (cos(ang) * S * 0.5) + Vector3(0, sin(ang) * S * 0.36, 0) - up_slope * (S * _rng.randf_range(0.1, 0.32))
		var np := pick_c + off
		var rr := maxf(1.05, S * _rng.randf_range(0.09, 0.15))
		_carve_hall(np, rr * 1.15, rr, rr * 1.1, 0.4)

	var main_line := PackedVector3Array()
	for c: Vector3 in centers:
		main_line.append(c)
	_main_paths.append(_catmull(main_line, 6))
	_axis_total_m = float(n_alcoves) * S * 2.2 + span
	if centers.size() >= 2:
		var mid_c: Vector3 = (centers[centers.size() / 2] as Vector3).lerp(centers[centers.size() / 2 - 1] as Vector3, 0.5)
		_cc_override = mid_c
		# Cut perpendicular to wall (contains up_slope and UP) so section slices grotto depth.
		_cn_override = along_wall.normalized()
		# cut_normal is normal TO plane: normal = along_wall puts plane along up_slope (bore direction).
		# (Plane contains directions perpendicular to cut_normal -> keep along_wall as normal.)


func _section_oriented_arch(c: Vector3, right: Vector3, up: Vector3, rw: float, rh: float, rough: float, into: Vector3) -> void:
	# Sweep a short arch from outside face into the rock so it clearly cuts the wall.
	for s in range(5):
		var p := c + into * (float(s) * rw * 0.35) - Vector3(0, 0.0, 0)
		_section(p, right, up, rw, rh, "arch", rough, 0.85, 1.25, 1.05)


func _oriented_hall(center: Vector3, right: Vector3, up: Vector3, fwd: Vector3, radii: Vector3, rough: float) -> void:
	# Carve ellipsoid along oriented basis by sampling local horizontal slices in (right, fwd).
	var y_lo := -radii.y * 0.78
	var y_hi := radii.y
	var lo := y_lo + 0.8
	var hi := y_hi - 0.8
	var n_y := maxi(2, int(ceil((hi - lo) / 1.05)))
	for j in range(n_y + 1):
		var y := lerpf(lo, hi, float(j) / float(n_y))
		var denom := radii.y if y >= 0.0 else maxf(0.1, radii.y * 0.78)
		var k := sqrt(maxf(0.0, 1.0 - (y / denom) * (y / denom)))
		_section(center + up * y, right, fwd, maxf(0.6, radii.x * k), maxf(0.6, radii.z * k), "ellipse", rough, 0.85, 1.25, 1.05)
	_axis_total_m += radii.z
	_chambers.append({"pos": center, "radii": Vector3(radii.x, radii.y, radii.z), "floor_y": center.y + y_lo, "pillar": 0.0})
	_light_points.append(center + Vector3(0, radii.y * 0.2, 0))


func _carve_oriented_poly(pts: PackedVector3Array, rw: float, rh: float, rough: float) -> void:
	var samples := _resample(_catmull(pts, 8), 1.05)
	var frames := _frames(samples)
	for i in range(samples.size()):
		var fr: Array = frames[i]
		_section(samples[i], fr[0], fr[1], rw, rh, "arch", rough)
	_axis_total_m += _poly_length(samples)
	_passages.append(samples)


# ---------------------------------------------------------------------------
# 9. Glacier cave: moulin + englacial meltwater conduit
# ---------------------------------------------------------------------------
func _build_glacier_moulin() -> void:
	var L := _len
	var S := _size
	var rw := maxf(1.4, S * 0.48)
	var rh := maxf(1.3, S * 0.42)
	var moulin_depth := maxf(14.0, L * 0.3)
	var top_g := _gy(_ox, _oz)
	var m_ctrl := PackedVector3Array()
	var helix_r := rw * 0.55
	for i in range(15):
		var t := float(i) / 14.0
		var a := t * TAU * 1.4
		m_ctrl.append(Vector3(_ox + cos(a) * helix_r * sin(t * PI), lerpf(top_g + 3.5, top_g - moulin_depth, t), _oz + sin(a) * helix_r * sin(t * PI)))
	var moulin := _carve_poly(m_ctrl, rw * 0.58, rw * 0.58, rw * 0.68, rh * 0.72, "ellipse", 0.3, 1.05)
	# Surface collar funnel of moulin.
	var collar_layers := 5
	for j in range(collar_layers + 1):
		var t := float(j) / float(collar_layers)
		var r := lerpf(rw * 1.35, rw * 0.6, t)
		_section(Vector3(_ox, top_g + 2.2 - t * (rw * 1.2 + 2.0), _oz), Vector3.RIGHT, Vector3.BACK, r, r, "ellipse", 0.3)

	# Englacial conduit snaking from moulin base toward glacier snout (downhill-ish direction).
	var start := moulin[moulin.size() - 1]
	var d := _dir_h()
	var side := _perp_h()
	var n_ctrl := maxi(6, int(round(L / 16.0)))
	var ctrl := PackedVector3Array([start])
	for i in range(1, n_ctrl + 1):
		var t := float(i) / float(n_ctrl)
		var along := t * L
		var meander := sin(t * TAU * 2.1) * minf(14.0, L * 0.09)
		var xz := Vector2(start.x, start.z) + Vector2(d.x, d.z) * along + Vector2(side.x, side.z) * meander
		var gy := _gy(xz.x, xz.y)
		var y := minf(start.y - t * L * 0.06, gy - (rh + 4.0))
		ctrl.append(Vector3(xz.x, y, xz.y))
	var conduit := _carve_poly(ctrl, rw * 0.92, rh * 0.92, rw * 1.05, rh, "ellipse", 0.35, 1.05)
	# Prepend moulin path to main so main_path runs moulin -> conduit.
	_main_paths.clear()
	_main_paths.append(moulin + conduit)

	# Terminal meltwater sump chamber + spring outlet portal.
	var end_c := conduit[conduit.size() - 1]
	_carve_hall(end_c, rw * 1.4, rh * 1.2, rw * 1.5, 0.4)
	_slope_entrance(end_c, d, rw * 0.95, "ellipse", 0.35, "Выход талой воды у ледяного языка")
	_entrances.push_front({"surface_pos": Vector3(_ox, top_g, _oz), "outside_pos": Vector3(_ox + rw * 1.8, _gy(_ox + rw * 1.8, _oz) + 1.0, _oz), "look_target": start, "inside_start": start, "kind": "Мулен (ледяная шахта) — вид сверху"})

	# Optional anastomosing loop branch (water divides and rejoins).
	if _branch > 0.25:
		var a := _sample_poly_at(conduit, 0.3)
		var b := _sample_poly_at(conduit, 0.72)
		var mid := a.lerp(b, 0.5) + side * (rw * 3.2 + 4.0)
		mid = _fit_cover(mid, rh * 0.8, 3.5)
		_carve_poly(PackedVector3Array([a, mid, b]), rw * 0.65, rh * 0.62, rw * 0.65, rh * 0.62, "ellipse", 0.3)
	# Plane contains both the vertical moulin shaft and main englacial conduit.
	_cc_override = start.lerp(ctrl[mini(ctrl.size() - 1, int(ctrl.size() / 2))], 0.35)
	_cn_override = side.normalized()


# ---------------------------------------------------------------------------
# 10. Suffosion / piping pseudokarst
# ---------------------------------------------------------------------------
func _build_suffosion_pipe() -> void:
	var L := _len
	var S := _size
	var rw := maxf(1.15, S * 0.5)
	var rh := maxf(1.15, S * 0.46)
	var d := _dir_h()
	var side := _perp_h()
	var n_ctrl := maxi(8, int(round(L / 11.0)))
	var ctrl := PackedVector3Array()
	var dep_base := maxf(rh + 4.2, S * 1.35 + 2.8)
	for i in range(n_ctrl + 1):
		var t := float(i) / float(n_ctrl) - 0.5
		var along := t * L
		var meander := sin(t * TAU * 3.4) * minf(12.0, S * 1.4 + L * 0.04) + _rng.randf_range(-1.5, 1.5)
		var xz := Vector2(_ox, _oz) + Vector2(d.x, d.z) * along + Vector2(side.x, side.z) * meander
		var gy := _gy(xz.x, xz.y)
		var dep := dep_base * (1.0 + 0.25 * sin(t * 19.0))
		ctrl.append(Vector3(xz.x, gy - maxf(rh + 3.0, dep), xz.y))
	var samples_dense := _catmull(ctrl, 10)
	var samples := _resample(samples_dense, 1.05)
	var frames := _frames(samples)
	# Variable width necks and bulbs along pipe.
	for i in range(samples.size()):
		var t := float(i) / float(maxi(1, samples.size() - 1))
		var pulse := 0.78 + 0.32 * (0.5 + 0.5 * sin(t * TAU * float(maxi(4, int(L / 14.0)))))
		var fr: Array = frames[i]
		_section(samples[i], fr[0], fr[1], rw * pulse, rh * pulse, "ellipse", 0.7, 0.85, 1.15, 1.05)
	_axis_total_m += _poly_length(samples)
	_passages.append(samples)
	_main_paths.append(samples)

	# Beaded chain of collapse sinkholes along the trace.
	var n_pits := clampi(int(round(L / 26.0)), 3, 8)
	for i in range(n_pits):
		var t := 0.12 + 0.76 * float(i) / float(maxi(1, n_pits - 1))
		var p := _sample_poly_at(samples, t)
		_shaft_entrance(p, maxf(0.95, rw * 0.52), true, Vector2.ZERO, "Просадочная воронка суффозии")

	# Short side pipe branches for higher branching.
	if _branch > 0.45:
		for b in range(2):
			var s := _sample_poly_at(samples, 0.3 + b * 0.4)
			var dir_b := (d * 0.4 + side * (1.0 if b == 0 else -1.0)).normalized()
			var ep := s + dir_b * (L * 0.2)
			ep = _fit_cover(ep, rh * 0.8, 2.8)
			_carve_poly(PackedVector3Array([s, s.lerp(ep, 0.5) + Vector3(0, 0.6, 0), ep]), rw * 0.72, rh * 0.72, rw * 0.65, rh * 0.65, "ellipse", 0.8)


class Stamps:
	var chunk_sets := {}

	func add(p: Vector3) -> void:
		var mm := Vector3i(int(round(p.x * 1000.0)), int(round(p.y * 1000.0)), int(round(p.z * 1000.0)))
		var key := Vector3i(int(floor(float(mm.x) / 16000.0)), int(floor(float(mm.y) / 16000.0)), int(floor(float(mm.z) / 16000.0)))
		if not chunk_sets.has(key):
			chunk_sets[key] = {}
		chunk_sets[key][mm] = true

	func to_pages() -> Dictionary:
		var out := {}
		var keys := chunk_sets.keys()
		keys.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
			if a.x != b.x: return a.x < b.x
			if a.y != b.y: return a.y < b.y
			return a.z < b.z)
		for key: Vector3i in keys:
			var mm_list: Array = chunk_sets[key].keys()
			mm_list.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
				if a.x != b.x: return a.x < b.x
				if a.y != b.y: return a.y < b.y
				return a.z < b.z)
			var arr := []
			for mm: Vector3i in mm_list:
				arr.append(Vector3(mm))
			out[key] = arr
		return out
