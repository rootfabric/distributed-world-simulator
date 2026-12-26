extends SceneTree

# Verifies the world-locked lattice against its production meshes:
# every sampled point of the lattice square is covered by at least one drawn
# triangle (no cracks) and at most two levels (overlap only in the 1-cell seam
# underlap, never wide double-covered sheets). Checks real morphed positions.
const Surface := preload("res://scripts/research/earth_flight/surface.gd")
const SPAN := Surface.LATTICE_SPAN
const N := Surface.LATTICE_CELLS + 1
const QUADS := Surface.LATTICE_CELLS
var failed := false

func _initialize() -> void:
	_test.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true

func f32(x: float) -> float:
	var b := PackedByteArray()
	b.resize(4); b.encode_float(0, x)
	return b.decode_float(0)

func cell(level: int) -> float:
	return Surface.LATTICE_CELL * (1 << level)

# Mirthed vertex positions p (metres relative to lattice_coarse) as the shader computes them.
func _positions(level: int, origin: Vector2, fine: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(N * N)
	var c := cell(level)
	for i in N:
		for j in N:
			var ij := Vector2(j - SPAN, i - SPAN)
			var cp := origin + c * ij
			var ring := maxf(absf(cp.x - fine.x), absf(cp.y - fine.y)) / c
			var morph := 0.0
			if level < Surface.LATTICE_LEVELS - 1:
				morph = f32(smoothstep(Surface.LATTICE_CELLS * .25 + 3., Surface.LATTICE_CELLS * .5 - 6., ring))
			var mx: float = lerpf(ij.x, floor(ij.x * 0.5) * 2.0, morph)
			var my: float = lerpf(ij.y, floor(ij.y * 0.5) * 2.0, morph)
			out[i * N + j] = Vector2(f32(origin.x + f32(c * mx)), f32(origin.y + f32(c * my)))
	return out

# Drawn quads from the real ArrayMesh index buffer (exact quad masks).
func _quad_mask(mesh: ArrayMesh) -> PackedByteArray:
	var mask := PackedByteArray()
	mask.resize(QUADS * QUADS)
	mask.fill(0)
	var index: PackedInt32Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	var tris := {}
	for k in range(0, index.size(), 3):
		var t := [index[k], index[k + 1], index[k + 2]]
		t.sort()
		tris["%d:%d:%d" % [t[0], t[1], t[2]]] = true
	for i in QUADS:
		for j in QUADS:
			var a := i * N + j
			var t1 := [a, a + N, a + 1]; t1.sort()
			var t2 := [a + 1, a + N, a + N + 1]; t2.sort()
			if tris.has("%d:%d:%d" % [t1[0], t1[1], t1[2]]) and tris.has("%d:%d:%d" % [t2[0], t2[1], t2[2]]):
				mask[i * QUADS + j] = 1
	return mask

func _area(a: Vector2, b: Vector2, c: Vector2) -> float:
	return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)

func _inside(q: Vector2, a: Vector2, b: Vector2, c: Vector2) -> bool:
	var a1 := _area(q, b, c)
	var a2 := _area(q, c, a)
	var a3 := _area(q, a, b)
	return (a1 >= -1e-5 and a2 >= -1e-5 and a3 >= -1e-5) or (a1 <= 1e-5 and a2 <= 1e-5 and a3 <= 1e-5)

func _test() -> void:
	# Constants locked to shader text.
	var shader := FileAccess.get_file_as_string("res://scripts/research/earth_flight/ground.gdshader")
	check(shader.contains("const float LATTICE_LEVELS = %d.;" % Surface.LATTICE_LEVELS), "shader levels")
	check(shader.contains("const float LATTICE_CELLS = %d.;" % Surface.LATTICE_CELLS), "shader cells")
	check(shader.contains("const float GRID_HALF = %.0f.;" % Surface.GRID_HALF), "shader grid half")
	check(shader.contains("const float LATTICE_COARSE = %d.;" % int(Surface.LATTICE_COARSE)), "shader coarse")

	check(not shader.contains("NORMAL.x"), "Godot discards normal lengths")
	check(shader.contains("spacing = c*(1.+clamp("), "LOD footprint reconstructed from level and rim")
	var surface := Surface.new()
	surface.setup(Environment.new(), false)
	var variants := []
	for level in Surface.LATTICE_LEVELS:
		variants.append(surface._level_meshes[level])

	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var uncovered := 0
	var over_covered := 0
	var worst_count := 0
	var tested := 0
	# Test through the real update_surface pipeline at different camera positions.
	surface.set_lattice_chart(Vector3.UP, Vector3.RIGHT)
	# Visit the same physical point from different faces and bearings.
	for up in [Vector3.UP, Vector3.DOWN, Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD,
			Vector3.BACK, Vector3(1.,1.,1.).normalized(), Vector3(-.4,.6,.8).normalized()]:
		var axis: Vector3 = Vector3.FORWARD if absf(up.z) < .9 else Vector3.RIGHT
		var e: Vector3 = axis.cross(up).normalized()
		var frame := Basis(e, up, e.cross(up))
		surface.update_surface(frame, 6., 0., Vector3.UP, Vector2.ZERO)
		var phase: Vector3 = surface.materials[0].get_shader_parameter("phase")
		var center := surface.chart_center
		check(center.dot(up) >= .577, "bounded gnomonic scale")
		check(phase.is_equal_approx((up * Surface.RADIUS).posmod(8192.)), "body phase")
		surface.update_surface(frame.rotated(e,PI), 1., 0., Vector3.UP, Vector2.ZERO)
		surface.update_surface(Basis(-e,up,-e.cross(up)), 1., 0., Vector3.UP, Vector2.ONE)
		check(surface.chart_center == center and surface.materials[0].get_shader_parameter("phase") == phase, "phase and chart survive detour")
	for trial in 24:
		# Pick camera nadir via gnomonic chart metres in [-30 km, +30 km] and around boundaries.
		var site := Vector2(rng.randf_range(-20000.0, 20000.0), rng.randf_range(-20000.0, 20000.0))
		if trial < 8:
			site = Vector2(rng.randf_range(-8.0, 8.0), 2048.0 - rng.randf_range(0.0, 2.0) - float(trial) * 0.3)
		var up := (Vector3.UP + (Vector3.RIGHT * site.x + Vector3.BACK * site.y) / Surface.RADIUS).normalized()
		var e := Vector3.UP.cross(up).normalized()
		var frame := Basis(e, up, e.cross(up))
		surface.update_surface(frame, 10.0, 0.0, Vector3.UP, Vector2.ZERO)
		# Extract origins and fine exactly as set by _select_level_meshes / _update_lattice.
		var mat: ShaderMaterial = surface.materials[0]
		var fine: Vector2 = mat.get_shader_parameter("lattice_fine")
		var origins := []
		var tris_by_level := []
		for level in Surface.LATTICE_LEVELS:
			var cl := cell(level)
			var o := Vector2(floor(fine.x / (2.0 * cl)) * (2.0 * cl), floor(fine.y / (2.0 * cl)) * (2.0 * cl))
			origins.append(o)
			var idx_variant: int = surface._level_variant[level]
			# Verify mesh matches variant
			check(surface.lattice_levels[level].mesh == variants[level][idx_variant], "variant mesh bound")
			tris_by_level.append(_quad_mask(variants[level][idx_variant]))
		# Precompute positions per level once per trial
		var pos_by_level := []
		for level in Surface.LATTICE_LEVELS:
			pos_by_level.append(_positions(level, origins[level], fine))
		# Sample points within +-2500 m of nadir chart position
		var centre_p: Vector2 = origins[0] + fine
		for s in 250:
			var q := centre_p + Vector2(rng.randf_range(-2500.0, 2500.0), rng.randf_range(-2500.0, 2500.0))
			var cnt := 0
			for level in Surface.LATTICE_LEVELS:
				var mask: PackedByteArray = tris_by_level[level]
				var pos: PackedVector2Array = pos_by_level[level]
				var c := cell(level)
				var o: Vector2 = origins[level]
				# q relative to origin in grid indices (x -> j, y -> i)
				var j0 := int(floor((q.x - o.x) / c)) + SPAN
				var i0 := int(floor((q.y - o.y) / c)) + SPAN
				var hit := false
				for di in range(-5, 6):
					if hit: break
					var i: int = i0 + di
					if i < 0 or i >= QUADS: continue
					for dj in range(-5, 6):
						var j: int = j0 + dj
						if j < 0 or j >= QUADS: continue
						if mask[i * QUADS + j] == 0: continue
						var p00: Vector2 = pos[i * N + j]
						var p10: Vector2 = pos[(i + 1) * N + j]
						var p01: Vector2 = pos[i * N + j + 1]
						var p11: Vector2 = pos[(i + 1) * N + j + 1]
						if _inside(q, p00, p10, p01) or _inside(q, p01, p10, p11):
							hit = true
							break
				if hit:
					cnt += 1
			tested += 1
			worst_count = maxi(worst_count, cnt)
			if cnt == 0:
				uncovered += 1
			elif cnt > 2:
				over_covered += 1
	print("coverage tested=", tested, " uncovered=", uncovered, " over_covered(>2)=", over_covered, " worst_count=", worst_count)
	check(uncovered == 0, "no uncovered points")
	check(over_covered == 0, "no overlap beyond one seam band")
	surface.free()
	print("EARTH_LATTICE_TEST ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
