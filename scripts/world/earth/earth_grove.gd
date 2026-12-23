extends Node3D
## Client-only decoration in the same tangent frame as the range tape.
const Shapes = preload("earth_grove_mesh.gd")
const RangeView = preload("earth_mvp_range.gd")
const Soil = preload("earth_excavation.gd")
const SEED := 64872
const STEP := 8.0
const DEPTH := 46.0
const CLEARANCE := 7.0
# Keep clusters, including the 3.5 m undergrowth offset, on the graded pad.
const MAX_RADIUS := Soil.Field.PlanetMap.Earth.SITE_RADII_M.x - 4.0

var _soil: Soil
var _roots := {}


func bind(soil: Soil) -> void:
	if soil == _soil:
		return
	if _soil != null:
		_soil.rebuilt.disconnect(_refresh)
	else:
		physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		_plant(soil.map)
	_soil = soil
	_soil.rebuilt.connect(_refresh)
	_refresh(_roots)


func _plant(map) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var templates := [
		Shapes.new().tree(0, 371, -32), Shapes.new().tree(3, 805, 26),
		Shapes.new().tree(1, 210, 17), Shapes.new().tree(4, 539, -11),
		Shapes.new().shrub(3, 1), Shapes.new().shrub(4, 2),
		Shapes.new().herb(2), Shapes.new().herb(3),
	]
	var groups := []
	for shape in templates:
		groups.append([])
	var low: Vector2 = RangeView.CORNERS[0]
	var high: Vector2 = RangeView.CORNERS[2]
	var center := (low + high) * 0.5
	var half := (high - low) * 0.5
	var extent := Vector2i(((half + Vector2.ONE * DEPTH) / STEP).ceil())
	# Jitter a single grid across all four edges so corners are planted once.
	for x in range(-extent.x, extent.x + 1):
		for z in range(-extent.y, extent.y + 1):
			var p := Vector2(x, z) * STEP + Vector2(rng.randf_range(-2.6, 2.6), rng.randf_range(-2.6, 2.6))
			var outside := p.abs() - half
			var depth := maxf(outside.x, outside.y)
			if depth < CLEARANCE or depth > DEPTH or p.length() > MAX_RADIUS:
				continue
			# Leave clear approaches through the middle of each edge, including both buggies.
			if absf(p.x) < 15.0 or absf(p.y) < 11.0:
				continue
			var density := 0.67 + 0.24 * sin(p.x * 0.11) * cos(p.y * 0.17)
			if rng.randf() > density:
				continue
			var kind := rng.randi_range(0, 3)
			var height := rng.randf_range(6.0, 13.0)
			var width := height * (0.38 if kind < 2 else 0.52)
			_place(groups[kind], map, rng, center + p, Vector3(width, height, width))
			for j in rng.randi_range(2, 6):
				var offset := Vector2.RIGHT.rotated(rng.randf() * TAU) * rng.randf_range(1.4, 3.5)
				var group := rng.randi_range(4, 5) if j < 2 else rng.randi_range(6, 7)
				var size := rng.randf_range(0.7, 1.65) if group < 6 else rng.randf_range(0.36, 0.75)
				_place(groups[group], map, rng, center + p + offset, Vector3.ONE * size)

	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.roughness = 1.0
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	for i in templates.size():
		var layer := MultiMeshInstance3D.new()
		layer.name = ("Tree" if i < 4 else ("Shrub" if i < 6 else "Herb")) + str(i)
		layer.material_override = material
		layer.visibility_range_end = 850.0 if i < 4 else 340.0
		if i >= 4:
			layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = templates[i]
		batch.instance_count = groups[i].size()
		for index in batch.instance_count:
			var pose: Transform3D = groups[i][index]
			var tile := Soil.Field.tile_of(pose.origin)
			if not _roots.has(tile):
				_roots[tile] = []
			_roots[tile].append({"batch":batch, "index":index, "pose":pose})
		layer.multimesh = batch
		add_child(layer)
	print("EarthGrove seed=", SEED, " plants=", groups.map(func(group): return group.size()),
		" layout=", var_to_bytes(groups).hex_encode().sha256_text())


func _place(group: Array, map, rng: RandomNumberGenerator, p: Vector2, size: Vector3) -> void:
	var frame: Basis = map.basis(p.x, p.y) * Basis(Vector3.UP, rng.randf() * TAU)
	group.append(Transform3D(frame.scaled_local(size), map.point(p.x, 0.0, p.y)))


func _refresh(tiles: Dictionary) -> void:
	# Only revisit roots in edited tiles. A reset restores the original transform.
	for tile in tiles:
		if not _roots.has(tile):
			continue
		for entry in _roots[tile]:
			var pose: Transform3D = entry.pose
			entry.hidden = _soil.distance(pose.origin) > 0.02
			if entry.hidden:
				pose.basis = Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
			entry.batch.set_instance_transform(entry.index, pose)
