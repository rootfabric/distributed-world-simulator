extends SceneTree
## Convert ProcThreeTree buffers into standalone meshes for the Earth MultiMeshes.

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var models: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	for model in models:
		var mesh := ArrayMesh.new()
		mesh.resource_name = model
		for part in models[model]:
			_add_surface(mesh, part)
		var error := ResourceSaver.save(mesh, "res://assets/earth/treegen/%s.res" % model, ResourceSaver.FLAG_COMPRESS)
		if error != OK:
			push_error(error_string(error))
			quit(1)
			return
	quit()


func _vectors(encoded: String) -> PackedVector3Array:
	var values := Marshalls.base64_to_raw(encoded).to_float32_array()
	var result := PackedVector3Array()
	result.resize(values.size() / 3)
	for i in result.size():
		result[i] = Vector3(values[3*i], values[3*i+1], values[3*i+2])
	return result


func _add_surface(mesh: ArrayMesh, part: Dictionary) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _vectors(part.positions)
	arrays[Mesh.ARRAY_NORMAL] = _vectors(part.normals)
	arrays[Mesh.ARRAY_INDEX] = Marshalls.base64_to_raw(part.indices).to_int32_array()
	var colors := PackedColorArray()
	for rgb in _vectors(part.colors):
		# The Earth compatibility renderer reads vertex colors in display space.
		colors.append(Color(rgb.x, rgb.y, rgb.z).linear_to_srgb())
	arrays[Mesh.ARRAY_COLOR] = colors
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if part.has("uv"):
		var values := Marshalls.base64_to_raw(part.uv).to_float32_array()
		var uv := PackedVector2Array()
		for i in range(0, values.size(), 2):
			uv.append(Vector2(values[i], values[i+1]))
		arrays[Mesh.ARRAY_TEX_UV] = uv
		var image := Image.create_from_data(part.size, part.size, false, Image.FORMAT_RGBA8,
			Marshalls.base64_to_raw(part.pixels))
		image.generate_mipmaps()
		var texture := PortableCompressedTexture2D.new()
		texture.keep_compressed_buffer = true
		texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
		mat.albedo_texture = texture
		if mesh.get_surface_count() == 1:
			mat.albedo_color = Color(0.69, 0.71, 0.68)
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			mat.alpha_scissor_threshold = 0.33
	else:
		mat.albedo_color = Color(0.88, 0.9, 0.8)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
