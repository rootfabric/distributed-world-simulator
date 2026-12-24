extends "res://scripts/research/surface_cave/landscape_field.gd"
## Distances are in metres in the local Earth frame. Negative is solid.
const Fall = preload("res://scripts/research/surface_cave/rockfall.gd")
const SITES := [Vector2(45, 100), Vector2(45, 35), Vector2(45, 40)]
const ZONES := ["Равнина", "Предгорье", "Горы"]
const NAMES := ["Гранит", "Пласты", "Базальт", "Разломы", "Известняк", "Смешанный"]
enum { GRANITE, BEDS, BASALT, BROKEN, KARST, MIXED }
enum { HEIGHT, STEEP, SIZE, JOINTS, DIP, DAMAGE, EROSION, SCREE, SOIL }
# Integral slider ticks give each parameter set an unambiguous save slot.
const DEFAULTS := [85, 92, 36, 60, 8, 45, 55, 90, 55]
const RANGES := [[10, 110], [0, 100], [18, 64], [0, 100], [-35, 35],
	[0, 100], [0, 100], [0, 175], [0, 150]]
var mode := GRANITE
var settings := DEFAULTS.duplicate()
var base := PackedFloat32Array()
var zone := 0
var relief_m := 0.0
var exposure := 0.0
var block_m := 0.0
var joints := 0.0
var damage := 0.0
var erosion := 0.0
var steepness := 0.0


func configure(site: int, kind: int, params: Array) -> void:
	if location != SITES[site]:
		base.clear()
	location = SITES[site]
	mode = kind
	settings = params.duplicate()
	horizon_scale = 0.0


func snapshot(include_detail := false):
	var copy = super.snapshot(include_detail)
	if copy:
		copy.configure(SITES.find(location), mode, settings)
		copy.base = base
		copy.zone = zone
		copy.relief_m = relief_m
		copy.exposure = exposure
		copy._parameters()
	return copy


func configure_stone(stone: ShaderMaterial) -> void:
	stone.set_shader_parameter("formation", mode)
	stone.set_shader_parameter("fracture_scale", block_m)
	stone.set_shader_parameter("phase", phase)
	stone.set_shader_parameter("joint_strength", joints)


func _parameters() -> void:
	height = settings[HEIGHT] * 0.1
	steepness = settings[STEEP] * 0.01
	block_m = settings[SIZE] * 0.1
	joints = settings[JOINTS] * 0.01
	dip = tan(deg_to_rad(settings[DIP]))
	damage = settings[DAMAGE] * 0.01
	erosion = settings[EROSION] * 0.01
	scree_density = settings[SCREE] * 0.01 * (1.5 if mode == BROKEN else 1.0) * exposure


func _prepare_outcrop() -> void:
	# Measure the parent terrain first, without the local seed or the cliff.
	if base.is_empty():
		base.resize(ROW * ROW)
		for j in ROW:
			for i in ROW:
				base[i + j * ROW] = earth_height(ORIGIN.x + STEP * i, ORIGIN.z + STEP * j)
	var low := INF
	var high := -INF
	for j in range(0, ROW, 8):
		for i in range(0, ROW, 8):
			var v := base[i + j * ROW]
			low = minf(low, v)
			high = maxf(high, v)
	relief_m = high - low
	var mountain := float(rules.sample(up).mountain_mask)
	exposure = smoothstep(1.8, 12.0, relief_m) * 0.78 + 0.22 * smoothstep(0.02, 0.35, mountain)
	zone = 0 if exposure < 0.12 else (1 if exposure < 0.72 else 2)
	_parameters()
	for i in ROW:
		var x := ORIGIN.x + STEP * i
		# Large planar facets share one fault strike across neighbouring blocks.
		var u := x / block_m + phase
		var k := floorf(u)
		front[i] = 0.4 + 1.4 * sin(x * 0.23 + phase) + 0.12 * x * sin(phase) \
			+ 0.85 * lerpf(sin(3.2*k + phase), sin(3.2*(k+1) + phase), u - k)


func ridge_height(_x: float, _z: float, ground: float) -> float:
	return ground


func _formation(x: float, z: float) -> int:
	if mode != MIXED:
		return mode
	var belt := x + sin(phase + 0.28 * z) * 2.2 + phase
	if belt < -12: return KARST
	if belt < -5: return BEDS
	if belt < 3: return GRANITE
	if belt < 11: return BASALT
	return BROKEN


# Signed distance to the nearest hexagonal prism and its centre.
func _prism(x: float, z: float) -> Vector3:
	var pitch := block_m * 0.62
	var row := roundi(z / (pitch * 0.8660254))
	var best := Vector3(0, 0, INF)
	for r in range(row - 1, row + 2):
		var shift := (r & 1) * 0.5
		var cx := (roundf(x / pitch - shift) + shift) * pitch
		var cz := r * pitch * 0.8660254
		var dx := absf(x - cx)
		var d := maxf(dx, dx * 0.5 + absf(z - cz) * 0.8660254) - pitch * 0.5
		if d < best.z:
			best = Vector3(cx, cz, d)
	return best


func _column(i: int, j: int, hanging: Dictionary) -> void:
	var x := ORIGIN.x + i * STEP
	var z := ORIGIN.z + j * STEP
	var idx := i + j * ROW
	var kind := _formation(x, z)
	var n := noise.get_noise_2d(x, z)
	var grade := (base[i + maxi(j-4,0)*ROW] - base[i + mini(j+4,ROW-1)*ROW]) / 4.0
	var envelope := smoothstep(22.0, 16.5, absf(x)) * smoothstep(-21.0, -12.0, z)
	var scale := exposure * envelope
	var distance := z - front[i]
	var cut := incision[idx] * erosion * (0.05 + 1.28 * exposure)
	var apron := maxf(0.0, 1.0 - absf(distance - 0.65) / 4.7)
	var fan := scale * apron * (0.28 + damage * 1.25 + n * 0.27) * smoothstep(1.0, 0.0, cut) * minf(1, scree_density)
	var ground := maxf(-7.0, base[idx] + fan - cut + n * scale * 0.16)
	var width := block_m
	var block := floorf(x / width + phase + 0.13 * z / width)
	var panel := sin(block * 73.17 + phase)
	var rise := height * scale * clampf(0.95 + grade * 0.16, 0.74, 1.12)
	var retreat := distance
	var top := ground + rise * (0.92 + 0.11 * panel + 0.04 * n)
	var prism := Vector3.ZERO
	match kind:
		GRANITE:
			retreat -= panel * 0.84 + 0.21 * (x - (block - phase) * width)
			top -= scale * damage * absf(panel)
		BEDS:
			top += scale * (0.6 * sin(x * 0.24) - panel * 0.38)
		BASALT:
			prism = _prism(x + phase, z)
			var cell := sin(prism.x * 23.37 + prism.y * 27.53 + phase)
			top = base[idx] + rise * (0.95 + 0.22 * cell) - cut
			retreat = prism.y - front[clampi(roundi((prism.x - phase - ORIGIN.x) / STEP), 0, ROW-1)] - 0.7
		BROKEN:
			top -= rise * (0.28 + panel * 0.25) * (0.45 + damage)
			retreat -= (1.2 + damage) * panel
		KARST:
			top += scale * (1.4 * sin(x * 1.37 + phase) + n)
	top = clampf(top - cut * (0.7 + 1.9 * apron) * scale, ground, 11.35)
	var soil: float = settings[SOIL] * 0.01
	cover[idx] = maxf(0, soil * (1 + 0.35*n) - cut - fan)
	if (absf(distance) < 2.5 and rise > 0.8) or cut > 0.55:
		cover[idx] = 0.0
	# The lower bed collects shallow sediment rather than exposing a
	# continuous runway of the cliff material all the way to the rim.
	if distance > 4.0 and cut > 0.1:
		cover[idx] = soil * smoothstep(4.0, 10.0, distance) * (0.78 + 0.48 * n)
	var last := 0
	var gap := false
	for iy in CELLS.y + 1:
		var y := ORIGIN.y + STEP * iy
		var d := y - ground
		if rise > 0.01 and z > -15.0 and z < 10.0 and d >= -STEP and y <= top + STEP:
			var h := y - ground
			var bed := y + dip * x + 0.055 * z
			var back := (1.0 - steepness) * h * 0.85
			var face := retreat + back
			var fault := (x + 0.13 * z + 0.08 * bed) / width + phase
			var seam := absf(fault - roundf(fault)) * width
			var split := minf(joints * 0.54 - seam, distance + width * (0.54 + damage))
			var plane_y := y - top
			# Erosion preferentially removes the weaker bed below the cap.
			var notch := smoothstep(1.1, 0.25, absf(y - 2.1 + 0.09 * x + phase * 0.35))
			notch *= smoothstep(-0.72, 0.45, sin(0.67*x + phase) + 0.4*n)
			match kind:
				GRANITE:
					face += 0.27 * sin(floorf(bed / (width * 0.74)) * 3.5 + panel) - 0.09 * h + notch * erosion * 1.85
					var horizontal := absf(fposmod(bed, width * 0.65) - width * 0.325)
					face = maxf(face, minf(0.18 * joints - horizontal, distance + 0.8))
					face = maxf(face, split)
				BEDS:
					var tier := bed / (width * 0.34)
					face += sin(floorf(tier) * 2.62) * (0.47 + erosion * 0.42)
					face += 0.36 * smoothstep(0.24, 0.0, fposmod(tier, 1.0))
					face = maxf(face, minf(split, distance + 1.1))
				BASALT:
					face = maxf(face, minf(prism.z + joints * 0.23, h - rise * 0.32))
					face = maxf(face, distance - 1.35 + notch * erosion * 3.6)
					plane_y += fposmod(bed, width) * 0.045
				BROKEN:
					face += (0.19 * h + 0.45) * sin(block * 61.3 + floorf(bed / 2.1))
					var diagonal := absf(fposmod(x + z * 0.57 - bed * 0.48, width) - 0.5 * width)
					face = maxf(face, maxf(split, minf(0.7*joints - diagonal, distance + 3.1)))
				KARST:
					face += 0.57 * noise.get_noise_3d(x, y, z) + sin(1.2*x + phase) * 0.7
					var arch := Vector2(fposmod(x + phase, 2.2*width) - 1.1*width, (bed - dip*x - 2.1) * 0.88)
					var hollow := width * (0.25 + 0.39 * erosion) - arch.length() + n * 0.45
					face = maxf(face, minf(hollow, z + 6.7))
					face = maxf(face, split)
			# Near the back of the plateau blend all undercuts into one height.
			face = minf(face, z + 11.0)
			d = minf(d, maxf(plane_y, face))
		elif z <= -15.0:
			d = y - top
		values[i + iy * ROW + j * PLANE] = _bounded(d)
		if d < 0:
			if gap:
				hanging[Vector3i(i, iy, j)] = true
			last = iy
		else:
			gap = true
	_set_top(i, j, last)


func material_at(q: Vector3i) -> String:
	# Resolve a sub-cell veneer consistently on the initial half-metre mesh.
	# Otherwise the same thin layer alternates stone and soil at grid crossings.
	if not placed.has(q) and (q.x | q.y | q.z) % 2 == 0:
		var p := half(q)
		if p.x >= 0 and p.z >= 0 and p.x < ROW and p.z < ROW:
			var idx := p.x + p.z * ROW
			if tops[idx] - (ORIGIN.y + p.y * STEP) <= STEP:
				return Materials.SOIL if cover[idx] >= 0.18 else Materials.ROCK
	return super.material_at(q)


func rockfall(feet: Vector3) -> Dictionary:
	return Fall.apply(self, feet)
