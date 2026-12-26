extends "res://scripts/research/earth_flight/elevation.gd"

const GRAVITY := 9.80665
# The radial disc starts inside the lattice square and reaches the limb.
const RINGS := 256
const SECTORS := 320
# World-locked lattice: nested square levels, cell doubling per level. Every
# vertex sits on a fixed chart lattice, so travel never resamples the terrain.
# Keep in step with LATTICE_* and GRID_HALF in ground.gdshader.
const LATTICE_CELL := 0.25
# Twelve levels reach 33.8 km. The disc then starts far enough for its coarser
# triangles to differ from the lattice rim by less than a pixel from the air.
const LATTICE_LEVELS := 12
# Half extent in cells. Each level reaches one (coarser) cell beyond the
# window its parent level leaves for it, so the seam never depends on which
# corner of a coarse cell the window boundary passes through.
const LATTICE_SPAN := 66
const SPAN_HALF := LATTICE_SPAN / 2
const LATTICE_CELLS := LATTICE_SPAN * 2
const GRID_HALF := LATTICE_CELL * (1 << (LATTICE_LEVELS - 1)) * LATTICE_SPAN
# The nadir's chart metres are split so float32 keeps lattice positions exact.
const LATTICE_COARSE := 2048.0

const Cover := preload("res://scripts/research/earth_flight/cover.gd")
var terrain := MeshInstance3D.new()
var lattice := Node3D.new()
var lattice_levels: Array[MeshInstance3D] = []
var _level_meshes := []
var _level_variant := PackedInt32Array()
var sun := DirectionalLight3D.new()
var materials: Array[ShaderMaterial] = []
var cover: Cover
var cover_travel := Vector2.ZERO
var _chart_root := Basis.IDENTITY
var cover_to_local := Transform2D.IDENTITY
var biome: Image
var chart_center := Vector3.ZERO
var chart_east := Vector3.UP
var chart_north := Vector3.RIGHT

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
	ground.set_shader_parameter("planet_region",Vector4.ZERO)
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
	lattice.name = "WorldLockedLattice"
	add_child(lattice)
	_level_variant.resize(LATTICE_LEVELS)
	_level_variant.fill(-1)
	for level in LATTICE_LEVELS:
		_level_meshes.append(_lattice_variants(level))
		var mi := MeshInstance3D.new()
		mi.name = "LatticeLevel%d" % level
		mi.custom_aabb = terrain.custom_aabb
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = ground
		lattice.add_child(mi)
		lattice_levels.append(mi)
	# Index buffers are swapped only when a window crosses a parity boundary.
	_select_level_meshes(Vector2.ZERO)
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

# Each ring has the same angular samples. The vertex shader expands its radius
# geometrically from the lattice rim to the visible limb.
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

# Level 0 is a full square. Level k >= 1 is a square ring whose hole is one quad
# smaller than the finer level's outer square on every side: its outer square
# spans [SPAN/2 + p, SPAN + SPAN/2 + p) quads for parity p in {0,1}, and the hole
# is inset by one quad so levels overlap by one coarse cell instead of meeting
# along exact edges (edge-to-edge grids leave hairline raster seams at float32
# rounding boundaries). The finer level's outer rim and the coarse overlap band
# both use spacing = c_k, so overlapping fragments evaluate identical heights.
# Only 4 index buffers per level cover every camera position on the planet.
static func _lattice_variants(level: int) -> Array:
	var n := LATTICE_CELLS + 1
	var half_hole := SPAN_HALF
	var points := PackedVector3Array()
	points.resize(n * n)
	for i in n:
		for j in n:
			points[i * n + j] = Vector3(j - LATTICE_SPAN, 2. + level, i - LATTICE_SPAN)
	var out := []
	for py in (2 if level > 0 else 1):
		for px in (2 if level > 0 else 1):
			var faces := PackedInt32Array()
			for i in LATTICE_CELLS:
				for j in LATTICE_CELLS:
					if level > 0 and i >= half_hole + px + 1 and i < LATTICE_CELLS - half_hole + px - 1 and j >= half_hole + py + 1 and j < LATTICE_CELLS - half_hole + py - 1:
						continue
					var a := i * n + j
					faces.append_array(PackedInt32Array([a, a + n, a + 1, a + 1, a + n, a + n + 1]))
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = points
			arrays[Mesh.ARRAY_INDEX] = faces
			var m := ArrayMesh.new()
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.append(m)
	return out

# Keeps each level's index buffer matched to the GPU window. `fine` is already
# quantised to float32 (see _update_lattice) and 2*c is a power of two, so the
# CPU origins equal the shader's floor(lattice_fine/(2*c))*(2*c) bit for bit.
func _select_level_meshes(fine: Vector2) -> void:
	if lattice_levels.is_empty():
		return
	for level in LATTICE_LEVELS:
		var v := 0
		if level > 0:
			var c: float = LATTICE_CELL * (1 << level)
			var ox: float = floor(fine.x / (2.0 * c)) * (2.0 * c)
			var oy: float = floor(fine.y / (2.0 * c)) * (2.0 * c)
			var ofx: float = floor(fine.x / c) * c
			var ofy: float = floor(fine.y / c) * c
			var px: int = int(round((ofx - ox) / c))
			var py: int = int(round((ofy - oy) / c))
			v = py * 2 + px
		if _level_variant[level] != v:
			_level_variant[level] = v
			lattice_levels[level].mesh = _level_meshes[level][v]

# Body-fixed tangent chart for the lattice. East is projected onto the tangent
# plane; north completes the frame. Unset, it follows the first rendered frame.
func set_lattice_chart(center: Vector3, east: Vector3) -> void:
	var up := center.normalized()
	var x := east.slide(up).normalized()
	_chart_root = Basis(x, up, x.cross(up))
	_select_chart(up)


# Six fixed gnomonic faces, independent of camera bearing and arrival route.
func _select_chart(up: Vector3) -> void:
	var q := _chart_root.transposed() * up
	var axis := q.abs().max_axis_index()
	chart_center = _chart_root[axis] * signf(q[axis])
	chart_east = _chart_root[2 if axis == 0 else 0]
	chart_north = chart_center.cross(chart_east)


func _update_lattice(frame: Basis) -> void:
	var up := frame.y
	_select_chart(up)
	var mat := materials[0]
	# Gnomonic metres of the nadir in the chart plane.
	var sec := 1.0 / up.dot(chart_center)
	var g := Vector2(up.dot(chart_east), up.dot(chart_north)) * sec * RADIUS
	var coarse := (g / LATTICE_COARSE).floor() * LATTICE_COARSE
	# Round to float32 so CPU index-hole selection and GLSL floor() see the exact
	# same number (e.g. 2047.9999999989 must not become 2048 on one side only).
	var fine := _f32_vec2(g - coarse)
	var anchor := chart_center + (chart_east * coarse.x + chart_north * coarse.y) / RADIUS
	mat.set_shader_parameter("lattice_on", true)
	mat.set_shader_parameter("lattice_v0", frame.transposed() * anchor)
	mat.set_shader_parameter("lattice_e", frame.transposed() * chart_east)
	mat.set_shader_parameter("lattice_n", frame.transposed() * chart_north)
	mat.set_shader_parameter("lattice_cb", chart_center)
	mat.set_shader_parameter("lattice_eb", chart_east)
	mat.set_shader_parameter("lattice_nb", chart_north)
	mat.set_shader_parameter("lattice_fine", fine)
	var c_top := LATTICE_CELL * (1 << (LATTICE_LEVELS - 1))
	var o_top := (g / (2.0 * c_top)).floor() * (2.0 * c_top)
	# Level LATTICE_LEVELS-1's outer square is centred on its own window origin o_top.
	mat.set_shader_parameter("lattice_win_center", o_top)
	_select_level_meshes(fine)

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
	cover.setup(materials, not OS.get_environment("DWS_PLANET_VIEW").is_empty())
	materials.append(sky)
	for layer in cover.layers:
		layer.material_override.set_shader_parameter("forest_land",materials[0].get_shader_parameter("earth_day"))
		for key in [&"dem", &"alps", &"patch_frame", &"periods", &"detail_map", &"pad_radii", &"pad_height", &"joint_map", &"joint_period", &"joint_rise", &"relief_period"]:
			layer.material_override.set_shader_parameter(key, materials[0].get_shader_parameter(key))

func update_surface(frame: Basis, eye: float, base: float, solar: Vector3, _travel: Vector2, climate := {}) -> void:
	var light := frame.transposed()*solar
	sun.basis = Basis.looking_at(-light, Vector3.RIGHT if absf(light.y) > .98 else Vector3.UP)
	sun.directional_shadow_max_distance = maxf(105.,eye*.012)
	_update_lattice(frame)
	# Subtract the atlas origin in double precision before shading sub-metre normals.
	var region: Vector4 = materials[0].get_shader_parameter("planet_region")
	if region.w > 0.0:
		var axis := int(absf(region.x))-1
		var v := frame.y * RADIUS
		var major := absf(v[axis])
		if major > RADIUS * .5:
			var uv := Vector2(v[(axis+1)%3],v[(axis+2)%3]) / major
			var page := (uv + Vector2.ONE) * (.5*region.w) - Vector2(region.y,region.z)
			materials[0].set_shader_parameter("planet_origin",Vector4(page.x,page.y,major,region.x))
			materials[0].set_shader_parameter("planet_uv",uv)
			materials[0].set_shader_parameter("planet_tile",Vector2(region.y,region.z))
	var uv := _uv(frame.y)
	var texel := uv*Vector2(8192.,4096.)-Vector2.ONE*.5
	var span := Cover.TREE_SPAN if OS.get_environment("DWS_PLANET_VIEW").is_empty() else Cover.FAR_SPAN
	if not climate.is_empty() and cover == null and eye < span * 0.5:
		if (frame.y - pad_center).length() * RADIUS > pad_radii.y - Cover.TREE_SPAN * 0.5:
			_setup_local_cover()
	if cover != null:
		var axis := cover.project(frame, _chart_root, RADIUS)
		cover_travel = cover.centers[axis]
		cover_to_local = cover.projections[axis]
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
			cover.update_ranges(eye, climate.grass_density, absf(frame.y.y), climate.tree_density)
	elif cover != null and biome != null:
		# Use the same land-cover mask for nearby instances and foot contacts.
		var x := floori(texel.x)
		var y := floori(texel.y)
		var rgb := biome.get_pixel(x&8191,y).lerp(biome.get_pixel((x+1)&8191,y),texel.x-x)
		rgb = rgb.lerp(biome.get_pixel(x&8191,mini(4095,y+1)).lerp(
			biome.get_pixel((x+1)&8191,mini(4095,y+1)),texel.x-x),texel.y-y)
		var dry := smoothstep(.35,.6,rgb.r)*smoothstep(.032,.103,rgb.r-rgb.b)
		var plants := (1.-dry)*(1.-smoothstep(.80,.94,absf(frame.y.y)))
		cover.update_ranges(eye,plants,absf(frame.y.y))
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
	# Reduce in CPU double precision before adding small camera-relative metres.
	materials[0].set_shader_parameter("phase", (frame.y * RADIUS).posmod(8192.0))

static func _f32_vec2(v: Vector2) -> Vector2:
	var b := PackedByteArray()
	b.resize(8)
	b.encode_float(0, v.x)
	b.encode_float(4, v.y)
	return Vector2(b.decode_float(0), b.decode_float(4))
