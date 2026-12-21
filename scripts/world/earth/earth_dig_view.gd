extends Node3D

# One texel per 2 m tile in the range's tangent plane. The image survives
# incremental mesh updates and render-origin changes.
const MASK_SIZE := 256
const MASK_CENTER := Vector2i(MASK_SIZE / 2, MASK_SIZE / 2)
var _mask := Image.create(MASK_SIZE, MASK_SIZE, false, Image.FORMAT_R8)
var _texture: ImageTexture
var _material: ShaderMaterial
var _models: Dictionary[Vector2i, MeshInstance3D] = {}


func setup(world, anchor: Transform3D) -> void:
	_texture = ImageTexture.create_from_image(_mask)
	_material = world.bind_dig_surface(anchor, _texture)


func update_tiles(tiles: Dictionary) -> void:
	if tiles.is_empty() or _material == null:
		return
	var changed := false
	for key: Vector2i in tiles:
		var pixel := key + MASK_CENTER
		if not Rect2i(0, 0, MASK_SIZE, MASK_SIZE).has_point(pixel):
			push_error("Dig tile outside the range mask: %s" % key)
			continue
		var data: Dictionary = tiles[key]
		var mesh := _make_mesh(data)
		if not _models.has(key):
			var model := MeshInstance3D.new()
			model.name = "Dig_%d_%d" % [key.x, key.y]
			model.material_override = _material
			add_child(model)
			_models[key] = model
			_mask.set_pixelv(pixel, Color.WHITE)
			changed = true
		_models[key].mesh = mesh
	if changed:
		_texture.update(_mask)


static func _make_mesh(data: Dictionary) -> ArrayMesh:
	# An empty tile is air. It still replaces the planetary surface.
	if data.indices.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data.vertices
	arrays[Mesh.ARRAY_NORMAL] = data.normals
	arrays[Mesh.ARRAY_COLOR] = data.colors
	arrays[Mesh.ARRAY_INDEX] = data.indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
