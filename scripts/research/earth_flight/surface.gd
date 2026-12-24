extends "res://scripts/research/earth_flight/elevation.gd"

const GRAVITY := 9.80665
const RINGS := 336
const SECTORS := 448
const Cover := preload("res://scripts/research/earth_flight/cover.gd")
var terrain := MeshInstance3D.new()
var sun := DirectionalLight3D.new()
var materials: Array[ShaderMaterial] = []
var cover: Cover
var biome: Image

func _texture(key: String) -> ImageTexture:
	var img: Image = fields[key]
	img.convert(Image.FORMAT_RF)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func setup(env: Environment, with_cover: bool = true) -> void:
	setup_fields()
	var dem := _texture("earth")
	var patch := _texture("alps")
	var noise := _texture("detail")
	var ground := ShaderMaterial.new()
	ground.shader = preload("res://scripts/research/earth_flight/ground.gdshader")
	ground.set_shader_parameter("rock",preload("res://assets/earth_flight/rock_face_03.jpg"))
	ground.set_shader_parameter("earth_day",preload("res://assets/earth_flight/8k_earth_daymap.jpg"))
	ground.set_shader_parameter("earth_night",preload("res://assets/earth_flight/8k_earth_nightmap.jpg"))
	ground.set_shader_parameter("meadow",preload("res://assets/earth_flight/grass_path_2.jpg"))
	ground.set_shader_parameter("fields_tex",preload("res://assets/earth_flight/aerial_grass_rock.jpg"))
	ground.set_shader_parameter("gravel",preload("res://assets/earth_flight/rocky_terrain_02.jpg"))
	terrain.name = "ContinuousTerrain"
	terrain.mesh = _disc()
	terrain.custom_aabb = AABB(Vector3.ONE * -95000000, Vector3.ONE * 190000000)
	terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	terrain.material_override = ground
	add_child(terrain)
	materials.append(ground)
	if with_cover:
		cover = Cover.new()
		add_child(cover)
		cover.setup(materials)
	for mat in materials:
		mat.set_shader_parameter("dem",dem)
		mat.set_shader_parameter("alps",patch)
		mat.set_shader_parameter("patch_frame",alpine.transposed())
		mat.set_shader_parameter("periods",PERIODS)
	var sky := ShaderMaterial.new()
	sky.shader = preload("res://scripts/research/earth_flight/sky.gdshader")
	env.sky = Sky.new()
	env.sky.radiance_size = Sky.RADIANCE_SIZE_32
	env.sky.sky_material = sky
	env.background_mode = Environment.BG_SKY
	materials.append(sky)
	if not with_cover:
		biome = null
	elif DisplayServer.get_name() == "headless":
		biome = Image.new()
		var err := biome.load_jpg_from_buffer(FileAccess.get_file_as_bytes(ASSETS+"8k_earth_daymap.jpg"))
		assert(err == OK)
	else:
		biome = preload("res://assets/earth_flight/8k_earth_daymap.jpg").get_image()
		biome.clear_mipmaps()
	for mat in [sky,ground]:
		mat.set_shader_parameter("weather",preload("res://assets/earth_flight/8k_earth_clouds.jpg"))
	for mat in materials:
		mat.set_shader_parameter("detail_map",noise)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 105.
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = .04
	sun.shadow_normal_bias = .53
	add_child(sun)

# Each ring has the same angular samples. The vertex shader expands its
# radius logarithmically from the nadir, covering the entire visible limb.
func _disc() -> ArrayMesh:
	var points := PackedVector3Array([Vector3.ZERO])
	var faces := PackedInt32Array()
	for i in range(RINGS):
		for j in range(SECTORS):
			var angle := TAU * j / SECTORS
			points.append(Vector3(cos(angle), float(i+1)/RINGS, sin(angle)))
			var a := 1 + i * SECTORS + j
			var b := 1 + i * SECTORS + (j+1) % SECTORS
			if i == 0:
				faces.append_array(PackedInt32Array([0, a, b]))
			else:
				faces.append_array(PackedInt32Array([a-SECTORS, a, b, a-SECTORS, b, b-SECTORS]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = faces
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result

func grade_site(center: Vector3, elevation_m: float, radii_m: Vector2) -> void:
	super.grade_site(center, elevation_m, radii_m)
	materials[0].set_shader_parameter("joint_map", _texture("joints"))
	materials[0].set_shader_parameter("joint_period", Relief.JOINT_PERIOD)
	materials[0].set_shader_parameter("joint_rise", Relief.JOINT_RISE)
	materials[0].set_shader_parameter("relief_period", Relief.PERIOD)
	materials[0].set_shader_parameter("pad_radii", pad_radii)
	materials[0].set_shader_parameter("pad_height", pad_height)


# No scatter assets at the graded spawn or on orbital approaches. The MVP
# supplies actual plant densities, so it also needs no CPU satellite copy.
func _setup_local_cover() -> void:
	cover = Cover.new()
	add_child(cover)
	var sky := materials.pop_back() as ShaderMaterial
	cover.setup(materials)
	materials.append(sky)
	for layer in cover.layers:
		for key in [&"dem", &"alps", &"patch_frame", &"periods", &"detail_map", &"pad_radii", &"pad_height", &"joint_map", &"joint_period", &"joint_rise", &"relief_period"]:
			layer.material_override.set_shader_parameter(key, materials[0].get_shader_parameter(key))

func update_surface(frame: Basis, eye: float, base: float, solar: Vector3, travel: Vector2, climate := {}) -> void:
	var light := frame.transposed()*solar
	sun.basis = Basis.looking_at(-light, Vector3.RIGHT if absf(light.y) > .98 else Vector3.UP)
	sun.directional_shadow_max_distance = maxf(105.,eye*.012)
	var uv := _uv(frame.y)
	var texel := uv*Vector2(8192.,4096.)-Vector2.ONE*.5
	if not climate.is_empty() and cover == null and eye < Cover.TREE_SPAN * 0.5:
		if (frame.y - pad_center).length() * RADIUS > pad_radii.y - Cover.TREE_SPAN * 0.5:
			_setup_local_cover()
	if pad_radii.y > 0.0:
		var centers := Basis(relief.center(frame.y, 0), relief.center(frame.y, 1), relief.center(frame.y, 2))
		var joints := Basis(relief.center(frame.y, 0, true), relief.center(frame.y, 1, true), relief.center(frame.y, 2, true))
		for mat in materials:
			if mat != materials.back():
				mat.set_shader_parameter("relief_mode", relief.mode)
				mat.set_shader_parameter("relief_center", centers)
				mat.set_shader_parameter("joint_center", joints)
				mat.set_shader_parameter("pad_delta", (frame.y - pad_center) * RADIUS)
	if not climate.is_empty():
		materials[0].set_shader_parameter("climate_snow", climate.snow_mask)
		if cover != null:
			for layer in cover.layers:
				layer.material_override.set_shader_parameter("tangent_to_world", global_basis)
			cover.update_ranges(eye, travel, climate.grass_density, absf(frame.y.y), climate.tree_density)
	elif cover != null and biome != null:
		# Use the same land-cover mask for nearby instances and foot contacts.
		var x := floori(texel.x)
		var y := floori(texel.y)
		var rgb := biome.get_pixel(x&8191,y).lerp(biome.get_pixel((x+1)&8191,y),texel.x-x)
		rgb = rgb.lerp(biome.get_pixel(x&8191,mini(4095,y+1)).lerp(
			biome.get_pixel((x+1)&8191,mini(4095,y+1)),texel.x-x),texel.y-y)
		var dry := smoothstep(.35,.6,rgb.r)*smoothstep(.032,.103,rgb.r-rgb.b)
		var plants := (1.-dry)*(1.-smoothstep(.80,.94,absf(frame.y.y)))
		cover.update_ranges(eye,travel,plants,absf(frame.y.y))
	for mat in materials:
		mat.set_shader_parameter("frame",frame)
		mat.set_shader_parameter("sunward",light)
		mat.set_shader_parameter("eye",eye)
		mat.set_shader_parameter("base",base)
		if mat == materials.back():
			continue
		mat.set_shader_parameter("center_uv",uv)
		mat.set_shader_parameter("cell",texel.floor())
		mat.set_shader_parameter("fraction",texel-texel.floor())
		mat.set_shader_parameter("patch_origin",alpine.transposed()*frame.y*RADIUS)
		for i in range(3):
			var p := frame.y * (RADIUS/PERIODS[i])
			mat.set_shader_parameter("center%d"%i,p-p.floor())
	materials[0].set_shader_parameter("phase",travel.posmod(8192.))
