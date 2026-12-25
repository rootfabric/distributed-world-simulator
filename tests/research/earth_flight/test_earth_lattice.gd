extends SceneTree

# Mirrors the world-locked lattice of ground.gdshader in float32 and checks the
# properties the renderer relies on: world lock under camera travel, a seamless
# hand-over between levels for every window offset, a hole that never exposes a
# boundary vertex and a camera that never leaves its level. Uniforms of the real
# surface are checked at the end.
const Surface := preload("res://scripts/research/earth_flight/surface.gd")
const HOLE := Surface.LATTICE_HOLE
const SPAN := Surface.LATTICE_SPAN
var failed := false

func _initialize() -> void:
	_test.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true

func cell(level: int) -> float:
	return Surface.LATTICE_CELL * (1 << level)

# Lattice metres relative to the coarse nadir cell, as the vertex shader does.
func _vertex(eye_coarse: Vector2, eye_fine: Vector2, level: int, ij: Vector2) -> Dictionary:
	var c := Vector2(cell(level), 0.).x
	var eye_g := eye_coarse + eye_fine
	var origin := ((eye_g / (2. * c)).floor() - (eye_coarse / (2. * c)).floor()) * (2. * c)
	var cell_pos := origin + c * ij
	var inside := false
	if level > 0:
		var finer := ((eye_g / c).floor() - (eye_coarse / c).floor()) * c
		inside = maxf(absf((cell_pos.x - finer.x) / c), absf((cell_pos.y - finer.y) / c)) < Surface.LATTICE_CELLS * .25
	# Camera distance in cells, like the shader; both rims stay exact.
	var ring := maxf(absf(cell_pos.x - eye_fine.x), absf(cell_pos.y - eye_fine.y)) / c
	var morph := 0.
	if level < Surface.LATTICE_LEVELS - 1:
		morph = smoothstep(Surface.LATTICE_CELLS * .25 + 3., Surface.LATTICE_CELLS * .5 - 6., ring)
	var pos := origin + c * ij.lerp((ij * .5).floor() * 2., morph)
	return {"pos": pos, "inside": inside, "ring": ring, "morph": morph, "c": c, "origin": origin}

# Chart position -> body-fixed direction (inverse gnomonic).
func _direction(centre: Vector3, east: Vector3, site: Vector2) -> Vector3:
	return (centre + (east * site.x + centre.cross(east) * site.y) / Surface.RADIUS).normalized()

func _ij(index: int, n: int) -> Vector2:
	return Vector2(index % n - SPAN, int(index / n) - SPAN)

func _test() -> void:
	var n := Surface.LATTICE_CELLS + 1
	check(is_equal_approx(Surface.GRID_HALF, cell(Surface.LATTICE_LEVELS - 1) * SPAN), "grid half")
	# The shader mirrors these constants; keep them locked together.
	var shader := FileAccess.get_file_as_string("res://scripts/research/earth_flight/ground.gdshader")
	check(shader.contains("const float LATTICE_LEVELS = %d.;" % Surface.LATTICE_LEVELS), "shader levels")
	check(shader.contains("const float LATTICE_CELLS = %d.;" % Surface.LATTICE_CELLS), "shader cells")
	check(shader.contains("const float GRID_HALF = %.0f.;" % Surface.GRID_HALF), "shader grid half")
	check(shader.contains("const float LATTICE_CELL = .%d;" % int(round(Surface.LATTICE_CELL * 100.0))), "shader cell")
	var surface := Surface.new()
	var mesh := surface._lattice()
	check(mesh.get_surface_count() == Surface.LATTICE_LEVELS, "one surface per level")
	var hole_cells := 2 * HOLE
	for level in Surface.LATTICE_LEVELS:
		var arrays := mesh.surface_get_arrays(level)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		check(points.size() == n * n, "level vertex count")
		check(points[0].y == 2. + level and points[0].x == -SPAN and points[0].z == -SPAN, "level tag")
		check(points[n * n - 1].x == SPAN, "level extent")
		var cells := Surface.LATTICE_CELLS * Surface.LATTICE_CELLS - hole_cells * hole_cells if level > 0 else Surface.LATTICE_CELLS * Surface.LATTICE_CELLS
		check(index.size() == cells * 6, "level triangles")
		var used := {}
		for idx in index:
			used[idx] = true
		if level > 0:
			# Only cells that are inside the finer window for every offset are omitted;
			# their interior vertices (|i|,|j| <= 29) are never referenced.
			for idx in used:
				var ij := _ij(idx, n)
				check(absf(ij.x) > HOLE - 1 or absf(ij.y) > HOLE - 1, "omitted cells are always interior")
	var disc := surface._disc()
	var rings: PackedVector3Array = disc.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	check(rings.size() == Surface.RINGS * Surface.SECTORS + 1, "radial disc")
	# The disc starts inside the lattice square and still reaches the limb.
	for i in [1, 2, Surface.RINGS]:
		var t := rings[1 + (i - 1) * Surface.SECTORS].y
		var dist := Surface.GRID_HALF * .9 * exp(log(1.63 * Surface.RADIUS / (Surface.GRID_HALF * .9)) * t)
		check(dist >= Surface.GRID_HALF * .9 - 1. and dist <= 1.63 * Surface.RADIUS + 1., "disc range")
	var centre := Vector3.UP
	var east := Vector3.RIGHT
	var north := centre.cross(east)
	# Chart metres of the nadir at several distances from the chart origin, with
	# both parities of the window offset between neighbouring levels.
	var sites: Array[Vector2] = [Vector2(0.37, -0.91), Vector2(131072.42, -77.3), Vector2(2.4e6, 1.9e6), Vector2(1.3, 2.7)]
	for site in sites:
		var coarse := (site / Surface.LATTICE_COARSE).floor() * Surface.LATTICE_COARSE
		var fine := site - coarse
		var up := _direction(centre, east, site)
		var round_trip := Vector2(up.dot(east), up.dot(north)) / up.dot(centre) * Surface.RADIUS
		check(round_trip.distance_to(site) < 2., "chart round trip")
		# Camera travel by a third of a metre must not move any lattice vertex.
		var moved := site + Vector2(.3, -.2)
		var coarse_m := (moved / Surface.LATTICE_COARSE).floor() * Surface.LATTICE_COARSE
		var shift := coarse_m - coarse
		for level in Surface.LATTICE_LEVELS:
			var c := cell(level)
			var index: PackedInt32Array = mesh.surface_get_arrays(level)[Mesh.ARRAY_INDEX]
			var by_position := {}
			var by_index := {}
			var used := {}
			for idx in index:
				if used.has(idx):
					continue
				used[idx] = true
				var ij := _ij(idx, n)
				var v := _vertex(coarse, fine, level, ij)
				by_index[ij] = v
				if not v.inside:
					by_position[v.pos] = v
			var origin: Vector2 = by_index.values()[0].origin
			check(maxf(absf(fine.x - origin.x), absf(fine.y - origin.y)) <= 2. * c + 1.e-3, "camera inside the window")
			if level > 0:
				# The finer level's morphed rim lands exactly on this level's kept vertices,
				# whatever the offset between the two windows.
				var finer_index: PackedInt32Array = mesh.surface_get_arrays(level - 1)[Mesh.ARRAY_INDEX]
				var seen := {}
				for idx in finer_index:
					var ij := _ij(idx, n)
					if seen.has(idx) or maxf(absf(ij.x), absf(ij.y)) != SPAN:
						continue
					seen[idx] = true
					var vf := _vertex(coarse, fine, level - 1, ij)
					check(vf.morph == 1. and by_position.has(vf.pos), "seam coincidence")
					var q: Vector2 = (vf.pos - origin) / c
					check(absf(q.x - roundf(q.x)) < 1.e-3 and absf(q.y - roundf(q.y)) < 1.e-3, "seam on coarse lattice")
				check(seen.size() == Surface.LATTICE_CELLS * 4, "finer rim closed")
			# World lock: the same lattice vertex keeps its chart position and morph
			# for both cameras whenever it is near both. Only vertices inside the
			# morph zone may differ by a fraction of a cell with camera distance.
			var compared := 0
			var index_m: PackedInt32Array = mesh.surface_get_arrays(level)[Mesh.ARRAY_INDEX]
			var used_m := {}
			for idx in index_m:
				if used_m.has(idx):
					continue
				used_m[idx] = true
				var ij_m := _ij(idx, n)
				var vm := _vertex(coarse_m, moved - coarse_m, level, ij_m)
				var ij_a: Vector2 = ij_m + (vm.origin - origin) / c
				check(absf(ij_a.x - roundf(ij_a.x)) < 1.e-3 and absf(ij_a.y - roundf(ij_a.y)) < 1.e-3, "lattice step between windows")
				ij_a = ij_a.round()
				var pos_a: Vector2 = vm.pos - shift
				if maxf(absf(pos_a.x - fine.x), absf(pos_a.y - fine.y)) > 48. * c or not by_index.has(ij_a):
					continue
				var same: Dictionary = by_index[ij_a]
				var morphing: bool = maxf(vm.ring, same.ring) > Surface.LATTICE_CELLS * .25 + 2.
				var tolerance: float = c * .11 if morphing else 1.e-4
				check((same.pos - pos_a).length() <= tolerance, "world lock under travel")
				if not morphing:
					check(same.morph == vm.morph, "world lock morph")
				compared += 1
			check(compared > 0, "world lock compared")
	# Uniforms of the real surface follow the camera frame.
	surface.setup(Environment.new(), false)
	surface.set_lattice_chart(centre, east)
	for step in [1, 2, 3]:
		var travel := Vector2(1000.37 * step, -733.2 * step)
		var up := _direction(centre, east, travel)
		var local_east := Vector3.UP.cross(up).normalized()
		surface.update_surface(Basis(local_east, up, local_east.cross(up)), 2., 0., Vector3.UP, Vector2.ZERO)
		var mat: ShaderMaterial = surface.materials[0]
		check(mat.get_shader_parameter("lattice_on") == true, "lattice on")
		var coarse: Vector2 = mat.get_shader_parameter("lattice_coarse")
		var fine: Vector2 = mat.get_shader_parameter("lattice_fine")
		check((coarse + fine).distance_to(travel) < 2., "nadir chart metres")
		check(fine.x >= 0. and fine.y >= 0. and fine.x < Surface.LATTICE_COARSE and fine.y < Surface.LATTICE_COARSE, "coarse split")
		check(absf(fmod(coarse.x, Surface.LATTICE_COARSE)) < 1.e-3 and absf(fmod(coarse.y, Surface.LATTICE_COARSE)) < 1.e-3, "coarse multiple")
		var le: Vector3 = mat.get_shader_parameter("lattice_e")
		var ln: Vector3 = mat.get_shader_parameter("lattice_n")
		var lc: Vector3 = mat.get_shader_parameter("lattice_c")
		var sec: float = mat.get_shader_parameter("lattice_sec")
		check(absf(le.length() - 1.) < 1.e-5 and absf(ln.length() - 1.) < 1.e-5 and absf(lc.length() - 1.) < 1.e-5, "chart axes unit")
		check(absf(le.dot(lc)) < 1.e-5 and absf(ln.dot(lc)) < 1.e-5 and absf(le.dot(ln)) < 1.e-5, "chart axes orthogonal")
		check(absf(lc.y - 1. / sec) < 1.e-6, "chart secant")
		check(surface.chart_center == centre, "chart kept near the spawn")
	# Far from the chart the surface re-anchors once instead of stretching.
	var far := _direction(centre, east, Vector2(8.e6, 0.))
	var far_east := Vector3.UP.cross(far).normalized()
	surface.update_surface(Basis(far_east, far, far_east.cross(far)), 2., 0., Vector3.UP, Vector2.ZERO)
	check(surface.chart_center.distance_to(far) < 1.e-6, "chart re-anchored")
	surface.free()
	print("EARTH_LATTICE_TEST ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
