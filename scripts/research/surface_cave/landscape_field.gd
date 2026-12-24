extends "res://scripts/research/surface_cave/lab_earth_field.gd"
## A bounded outcrop in the Earth tangent frame. The fine edit grid, support
## solver and rigid fragments are shared with the cave experiment.
const Talus = preload("res://scripts/research/surface_cave/talus.gd")
const FULL := Rect2i(1, 2, 6, 4)
var cover := PackedFloat32Array()
var channel := PackedFloat32Array()
var incision := PackedFloat32Array()
var front := PackedFloat32Array()
var dip := 0.0
var phase := 0.0
var height := 0.0
var scree_density := 1.0


func snapshot(include_detail := false):
	var copy = super.snapshot(include_detail)
	if copy:
		copy.cover = cover
		copy.channel = channel
		copy.incision = incision
		copy.front = front
		copy.dip = dip
		copy.phase = phase
		copy.height = height
		copy.scree_density = scree_density
	return copy


func volume_column(column: Vector2i) -> bool:
	return FULL.has_point(column)


func generate(local_seed := 0, _carve := true) -> bool:
	if not _setup(0):
		return false
	for entries in [changes, inventory, placed, packing, cracks, flex, blocks, heights]:
		entries.clear()
	stock = 0
	revision = 0
	initial_units = 0
	set_center(Vector3.ZERO)
	noise.seed = local_seed
	profiles = Materials.mechanics()
	if profiles.is_empty():
		return false
	var geology := RandomNumberGenerator.new()
	geology.seed = local_seed ^ 0x47524F55
	phase = geology.randf_range(-PI, PI)
	dip = geology.randf_range(-0.19, 0.19)
	height = geology.randf_range(6.7, 9.1)
	var offset := geology.randf_range(-7.0, 7.0)
	var drift := geology.randf_range(-0.23, 0.23)
	var side := 1 if geology.randf() < 0.5 else -1
	front.resize(ROW)
	for i in ROW:
		var x := ORIGIN.x + STEP * i
		front[i] = 0.8 + 2.5 * sin(x * 0.29 + phase) + dip * x * 0.76 \
			+ 2.3 * noise.get_noise_2d(x * 0.62, 47.0) + 0.72 * sin(x * 1.14 - phase)
	channel.resize(ROW)
	incision.resize(ROW * ROW)
	# A pair of converging drainage basins, draining south. Accumulate
	# contributing area on the pre-incision slope before cutting any voxels.
	var water := PackedFloat32Array()
	water.resize(ROW)
	for j in ROW:
		var z := ORIGIN.z + j * STEP
		var axis := offset + z * drift + 1.7 * sin(phase + 0.28 * z) + noise.get_noise_2d(61.0, z * 0.5)
		channel[j] = axis
		var fork := axis + side * maxf(0.0, -z - 3.5) * 0.86
		var next := PackedFloat32Array()
		next.resize(ROW)
		for i in ROW:
			var x := ORIGIN.x + i * STEP
			var branch := absf(x - fork) < absf(x - axis)
			var target := fork if branch else axis
			var area := water[i] + STEP * STEP * (1.0 + 0.6 * noise.get_noise_2d(x, z))
			var to := clampi(i + roundi(clampf((target - x) / STEP, -1, 1)), 0, ROW - 1)
			next[to] += area
		water = next
		for i in ROW:
			var x := ORIGIN.x + i * STEP
			var flow := 0.0
			for k in range(maxi(0, i - 9), mini(ROW, i + 10)):
				# A single unbranched track can collect ~16 m² in this
				# patch. Only concentrated runoff cuts through bedrock.
				if water[k] < 20.0:
					continue
				var width := 1.35 + 0.36 * pow(water[k], 0.32)
				flow += (water[k] - 20.0) * pow(maxf(0.0, 1.0 - absf(i - k) * STEP / width), 2.8)
			var cut := log(1.0 + flow) * 0.39
			incision[i + j * ROW] = cut * smoothstep(25.0, 12.0, absf(z)) * smoothstep(22.0, 15.0, absf(x))
	_prepare_outcrop()
	tops.resize(ROW * ROW)
	cover.resize(tops.size())
	values.resize(PLANE * ROW)
	var hanging := {}
	for j in ROW:
		for i in ROW:
			_column(i, j, hanging)
	_weather(hanging)
	Talus.populate(self, local_seed)
	return true


func _prepare_outcrop() -> void:
	pass


func ridge_height(x: float, z: float, base: float) -> float:
	# Match the unmodified Earth sample at the edge of the dense patch.
	var blend := smoothstep(31.0, 19.0, maxf(absf(x), absf(z)))
	var valley := 0.34 * base - z * 0.066 + 0.7 * noise.get_noise_2d(x * 0.38, z * 0.38)
	return lerpf(base, valley + 0.19 * noise.get_noise_2d(x, z), blend)


func _column(i: int, j: int, hanging: Dictionary) -> void:
	var x := ORIGIN.x + i * STEP
	var z := ORIGIN.z + j * STEP
	var idx := i + j * ROW
	var ground := ridge_height(x, z, earth_height(x, z))
	var cut := incision[idx]
	var n := noise.get_noise_2d(x, z)
	var flank := smoothstep(22.5, 15.0, absf(x)) * smoothstep(-24.0, -14.0, z)
	var relief := height + 1.5 * sin(phase + x * 0.4) + 2.3 * noise.get_noise_2d(x * 0.54, z * 0.4)
	# Erode the plateau more deeply at the knickpoint where the flow
	# crosses the escarpment. The same drainage continues on the lower fan.
	var distance := z - front[i]
	var drop := smoothstep(8.0, 1.0, absf(distance))
	var depth := cut * (1.0 + drop * 0.32)
	var floor_y := maxf(-6.9, ground - depth)
	var crest := minf(11.25, ground + flank * relief)
	crest = maxf(floor_y, crest - depth * (1.4 + 1.8 * drop))
	var apron := clampf(1.0 - absf(distance - 0.6) / 5.2, 0.0, 1.0)
	var fan := flank * apron * (1.27 + n * 0.85) * smoothstep(1.0, 0.0, cut)
	floor_y += fan
	var exposed := (distance > -1.5 and distance < 0.95 and flank > 0.12) or cut > 0.48 or fan > 0.5
	cover[idx] = 0.0 if exposed else maxf(0.05, 0.62 + n * 0.33 - cut)
	var last := 0
	for iy in CELLS.y + 1:
		var y := ORIGIN.y + iy * STEP
		var d := y - floor_y
		if flank > 0.0 and distance < 2.0 and y >= floor_y - STEP and y <= crest + STEP:
			var face := distance
			if distance > -2.0:
				var bedding := y + dip * x + 0.12 * n
				var ledge := floorf(bedding * 0.77)
				var joint := absf(sin(x * 1.4 + bedding * 0.24 + phase))
				face += 0.39 * sin(ledge * 2.31 + phase) + 0.53 * smoothstep(0.38, 0.0, joint)
				face += 0.29 * noise.get_noise_3d(x, y, z) + 0.43 * sin(bedding * 1.18 + phase)
			d = minf(d, maxf(y - crest, face))
		values[i + iy * ROW + j * PLANE] = _bounded(d)
		if d < 0:
			if iy > last + 1 or hanging.has(Vector3i(i, iy - 1, j)):
				hanging[Vector3i(i, iy, j)] = true
			last = iy
	_set_top(i, j, last)


func _set_top(i: int, j: int, last: int) -> void:
	var a := values[i + last * ROW + j * PLANE]
	var b := values[i + (last + 1) * ROW + j * PLANE]
	tops[i + j * ROW] = ORIGIN.y + STEP * (last + a / (a - b))


func _weather(hanging: Dictionary) -> void:
	# Only spans above air need a lateral support search. Discard isolated
	# pinnacles left by the cut before placing any loose matter.
	var changed := true
	while changed:
		changed = false
		for p in hanging.keys():
			for dir in Fragments.DIRS:
				var q: Vector3i = p + dir
				if values[index(q)] < 0 and not hanging.has(q):
					hanging.erase(p)
					changed = true
					break
	for p in hanging:
		values[index(p)] = STEP
	for p in hanging:
		var y: int = p.y - 1
		while values[index(Vector3i(p.x, y, p.z))] >= 0:
			y -= 1
		_set_top(p.x, p.z, y)
	for j in range(1, ROW - 1):
		for i in range(1, ROW - 1):
			var idx := i + j * ROW
			var slope := Vector2(tops[idx + 1] - tops[idx - 1], tops[idx + ROW] - tops[idx - ROW])
			if slope.length_squared() > 1.4:
				cover[idx] = 0.0


func value(p: Vector3i) -> float:
	if p.x >= 0 and p.x < ROW and p.z >= 0 and p.z < ROW:
		# Only the volumetric face can have multiple crossings. Keep all
		# other distances bit-identical on retained height patch borders.
		if abs(p.x - 64) > 45 or abs(p.z - 64) > 22 or _inside(p * 2, 1.0):
			return values[index(p)]
	return _bounded(ORIGIN.y + p.y * STEP - _height(Vector2i(p.x, p.z)))


func material_at(q: Vector3i) -> String:
	if placed.has(q) and _inside(q, 2.0):
		return placed[q]
	var lo := Vector2i(q.x >> 1, q.z >> 1)
	var hi := Vector2i((q.x + 1) >> 1, (q.z + 1) >> 1)
	var depth := 0.5 * (_height(lo) + _height(hi)) - (ORIGIN.y + q.y * FINE)
	var soil := 0.65
	if lo.x >= 0 and lo.y >= 0 and hi.x < ROW and hi.y < ROW:
		soil = minf(cover[lo.x + lo.y * ROW], cover[hi.x + hi.y * ROW])
	return Materials.SOIL if soil > 0.0 and depth < soil else Materials.ROCK
