extends SceneTree
## Offline orthographic views of the actual Earth meshes. The fourth view
## keeps the stands visible in overhead flight. The game never runs this pass.
const ROOT := "res://assets/earth/treegen/"
const SPECIES := ["spruce", "pine", "birch", "oak", "hazel", "rose"]
const TILE := 128
const SPAN := 2.24
const VIEWS := 4


func _initialize() -> void:
	_bake.call_deferred()


func _bake() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(TILE * VIEWS, TILE * SPECIES.size())
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = SPECIES.size() * SPAN
	camera.position.z = 4
	camera.environment = Environment.new()
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color.WHITE
	camera.environment.ambient_light_energy = 0.72
	viewport.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-56, -25, 0)
	sun.light_energy = 0.44
	viewport.add_child(sun)
	var cards := SurfaceTool.new()
	cards.begin(Mesh.PRIMITIVE_TRIANGLES)
	for view in VIEWS:
		var overhead := view == VIEWS - 1
		var rotation := Basis(Vector3.RIGHT, PI / 2) if overhead else Basis(Vector3.UP, view * PI / 3)
		var stretch := Vector3.ONE if overhead else Vector3(1, 2, 1)
		for row in SPECIES.size():
			var plant := MeshInstance3D.new()
			plant.mesh = load(ROOT + SPECIES[row] + ".res")
			var center := Vector3(view - 1.5, (SPECIES.size() - 1) * 0.5 - row, 0) * SPAN
			plant.transform = Transform3D(rotation.scaled(stretch), center)
			if not overhead:
				plant.position.y -= 1.0
			viewport.add_child(plant)
		# Invert the camera projection to put each silhouette back in plant space.
		for corner in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.ZERO, Vector2.ONE, Vector2.DOWN]:
			var plane := Vector3(corner.x - 0.5, 0.5 - corner.y, 0) * SPAN
			var offset := Vector3.UP * (0.66 if overhead else 0.5)
			cards.set_uv(Vector2((view + corner.x) / VIEWS, corner.y))
			cards.set_normal(Vector3.UP)
			cards.add_vertex(rotation.inverse() * (plane / stretch) + offset)
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	for row in SPECIES.size():
		for view in VIEWS:
			var rect := Rect2i(view * TILE, row * TILE, TILE, TILE)
			var bounds := image.get_region(rect).get_used_rect()
			if bounds.size.x < 8 or bounds.size.y < 8 or not Rect2i(1, 1, TILE-2, TILE-2).encloses(bounds):
				push_error("Missing or clipped atlas view %s %s %s" % [SPECIES[row], view, bounds])
				quit(1)
				return
	image.fix_alpha_edges()
	image.generate_mipmaps()
	var texture := PortableCompressedTexture2D.new()
	texture.keep_compressed_buffer = true
	texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://assets/earth/treegen/stand.gdshader")
	mat.set_shader_parameter("atlas", texture)
	cards.set_material(mat)
	var mesh := cards.commit()
	mesh.resource_name = "stand"
	var error := ResourceSaver.save(mesh, ROOT + "stand.res", ResourceSaver.FLAG_COMPRESS)
	quit(0 if error == OK else 1)
