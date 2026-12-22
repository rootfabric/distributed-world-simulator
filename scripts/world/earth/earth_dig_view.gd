extends Node3D

# Positions in the mesh are relative to the lower corner of each 2 m cube.
# Tile coordinates themselves are exact integers even on the far side of Earth.
const SIDE := 2.0
const REC_WIDTH := 256
var _texture: ImageTexture
var _material: ShaderMaterial
var _models: Dictionary[Vector3i, MeshInstance3D] = {}
var _cuts: Dictionary[Vector3i, PackedVector4Array] = {}


func setup(world, anchor: Transform3D) -> void:
	_texture = ImageTexture.create_from_image(Image.create(REC_WIDTH, 1, false, Image.FORMAT_RGBAF))
	_material = world.bind_dig_surface(anchor, _texture)


func setup_moon(bed: Texture2D, grit: Texture2D) -> void:
	_material = ShaderMaterial.new()
	_material.shader = preload("../moon_range/regolith.gdshader")
	_material.set_shader_parameter("bed",bed)
	_material.set_shader_parameter("grit",grit)


func update_tiles(tiles: Dictionary) -> void:
	if tiles.is_empty() or _material == null:
		return
	for key: Vector3i in tiles:
		var data: Dictionary = tiles[key]
		if data.is_empty():
			_cuts.erase(key)
			if _models.has(key):
				_models[key].queue_free()
				_models.erase(key)
			continue
		if data.cuts.is_empty():
			_cuts.erase(key)
		else:
			_cuts[key] = data.cuts
		if data.indices.is_empty():
			if _models.has(key):
				_models[key].queue_free()
				_models.erase(key)
			continue
		if not _models.has(key):
			var model := MeshInstance3D.new()
			model.name = "Dig_%d_%d_%d" % [key.x, key.y, key.z]
			model.material_override = _material
			model.position = Vector3(key) * SIDE
			add_child(model)
			_models[key] = model
		_models[key].mesh = _make_mesh(key, data)
	if _texture != null:
		_upload_cuts()


# Sparse 3D lookup for both shaders. Header, linear-probed hash slots, then
# variable-length lists of spheres centred relative to each tile. Negative
# radius marks the end of a list. Empty cubes must also hide the old terrain.
func _upload_cuts() -> void:
	var slots := maxi(4, nearest_po2(_cuts.size() * 4))
	var count := slots + 1
	for list: PackedVector4Array in _cuts.values():
		count += list.size()
	var image := Image.create(REC_WIDTH, ceili(float(count) / REC_WIDTH), false, Image.FORMAT_RGBAF)
	var occupied := PackedByteArray()
	occupied.resize(slots)
	var next := slots + 1
	var longest := 0
	for key: Vector3i in _cuts:
		var cuts := _cuts[key]
		if cuts.is_empty():
			continue
		var bucket := ((key.x * 73856093) ^ (key.y * 19349663) ^ (key.z * 83492791)) & (slots - 1)
		var probes := 1
		while occupied[bucket]:
			bucket = (bucket + 1) & (slots - 1)
			probes += 1
		occupied[bucket] = 1
		longest = maxi(longest, probes)
		var address := bucket + 1
		image.set_pixel(address % REC_WIDTH, address / REC_WIDTH, Color(key.x, key.y, key.z, next))
		var origin := Vector3(key) * SIDE
		for i in cuts.size():
			var c := cuts[i]
			var p := Vector3(c.x, c.y, c.z) - origin
			var radius := -c.w if i == cuts.size() - 1 else c.w
			image.set_pixel(next % REC_WIDTH, next / REC_WIDTH, Color(p.x, p.y, p.z, radius))
			next += 1
	image.set_pixel(0, 0, Color(slots - 1, longest, 0.0, 0.0))
	if _texture.get_height() == image.get_height():
		_texture.update(image)
	else:
		_texture.set_image(image)


static func _make_mesh(key: Vector3i, data: Dictionary) -> ArrayMesh:
	if data.indices.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data.vertices
	arrays[Mesh.ARRAY_NORMAL] = data.normals
	arrays[Mesh.ARRAY_COLOR] = data.colors
	if data.has("hill"):
		var uv := PackedVector2Array()
		for d in data.damage:
			uv.append(Vector2(d,0.0))
		arrays[Mesh.ARRAY_TEX_UV2] = uv
	arrays[Mesh.ARRAY_INDEX] = data.indices
	var samples := PackedFloat32Array()
	samples.resize(4 * data.vertices.size())
	var depths: PackedFloat32Array = data.depth
	for i in depths.size():
		samples[i * 4] = key.x
		samples[i * 4 + 1] = key.y
		samples[i * 4 + 2] = key.z
		samples[i * 4 + 3] = depths[i]
	arrays[Mesh.ARRAY_CUSTOM0] = samples
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
		Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh
