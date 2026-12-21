extends Node3D

const RADIUS := 6371000.
const GRAVITY := 9.80665
const RINGS := 336
const SECTORS := 448
const PERIODS := Vector3(41000., 1800., 85.)
const ASSETS := "res://assets/earth_flight/"
const Cover := preload("res://scripts/research/earth_flight/cover.gd")
var terrain := MeshInstance3D.new()
var sun := DirectionalLight3D.new()
var materials: Array[ShaderMaterial] = []
var cover := Cover.new()
var fields := {}
var biome: Image
var alpine := Basis.IDENTITY

static func direction(lat: float, lon: float) -> Vector3:
	var angle := deg_to_rad(lon)
	var phi := deg_to_rad(lat)
	return Vector3(cos(angle)*cos(phi), sin(phi), -sin(angle)*cos(phi))

func _field(key: String, width: int, height: int) -> ImageTexture:
	var bytes := FileAccess.get_file_as_bytes(ASSETS + key + ".bin").decompress(
		width * height * 2, FileAccess.COMPRESSION_DEFLATE)
	assert(bytes.size() == width*height*2)
	var img := Image.create_from_data(width, height, false, Image.FORMAT_RH, bytes)
	img.convert(Image.FORMAT_RF)
	fields[key] = img
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func setup(env: Environment) -> void:
	var center := direction(46.55886030311718, 7.91015625)
	var east := Vector3.UP.cross(center).normalized()
	alpine = Basis(east, center, east.cross(center))
	var dem := _field("earth",8192,4096)
	var patch := _field("alps",1024,1024)
	var noise := _field("detail",512,512)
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
	if DisplayServer.get_name() == "headless":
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

func _sample(img: Image, uv: Vector2) -> float:
	var p := uv * Vector2(img.get_size()) - Vector2.ONE * .5
	var i := floori(p.x)
	var j := floori(p.y)
	var a := i & (img.get_width()-1)
	var b := (i+1) & (img.get_width()-1)
	var c := j & (img.get_height()-1)
	var d := (j+1) & (img.get_height()-1)
	return lerpf(lerpf(img.get_pixel(a,c).r,img.get_pixel(b,c).r,p.x-i),
		lerpf(img.get_pixel(a,d).r,img.get_pixel(b,d).r,p.x-i),p.y-j)

func _uv(n: Vector3) -> Vector2:
	return Vector2(.5+atan2(-n.z,n.x)/TAU, clampf(acos(clampf(n.y,-1.,1.))/PI,.5/4096.,1.-.5/4096.))

# Same height and coastline function as terrain.gdshaderinc, at full resolution.
func get_surface_height(n: Vector3) -> float:
	var h := _sample(fields.earth,_uv(n))
	var coord := (alpine.transposed()*n)*RADIUS
	var uv := Vector2(coord.x,coord.z)/49000.
	var weight := 1.-smoothstep(.36,.495,maxf(absf(uv.x),absf(uv.y))) if coord.y > 0. else 0.
	if weight > 0.:
		h = lerpf(h,_sample(fields.alps,uv+Vector2.ONE*.5),weight)
	var w := n*n
	w *= w
	w /= w.x+w.y+w.z
	var heights := Vector3(17.+smoothstep(180.,2400.,h)*110.,3.1,.12)
	heights.x *= 1.-weight
	var terrain_noise := 0.
	for i in range(3):
		var p := n * (RADIUS/PERIODS[i])
		var value := Vector3(_sample(fields.detail,Vector2(p.z,p.y)),
			_sample(fields.detail,Vector2(p.x,p.z)),_sample(fields.detail,Vector2(p.y,p.x)))
		terrain_noise += w.dot(value)*heights[i]
	return maxf(0., h + terrain_noise*smoothstep(-15.,60.,h))

func update_surface(frame: Basis, eye: float, base: float, solar: Vector3, travel: Vector2) -> void:
	var light := frame.transposed()*solar
	sun.basis = Basis.looking_at(-light, Vector3.RIGHT if absf(light.y) > .98 else Vector3.UP)
	sun.directional_shadow_max_distance = maxf(105.,eye*.012)
	var uv := _uv(frame.y)
	var texel := uv*Vector2(8192.,4096.)-Vector2.ONE*.5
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
