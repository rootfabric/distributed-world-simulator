extends "res://scripts/world/moon_world.gd"

# The flight scene uses the Moon radius, gravity and seed. Its
# continuous height field is independent of the persistent world's generator.
const Chart = preload("res://scripts/world/moon_range/chart.gd")
const SIDE := Chart.SIDE
const PERIODS := Chart.PERIODS
const HEIGHTS := Chart.HEIGHTS
var chart: Chart
const CONTACT_SIDE := 512
const GRID_HALF := 48
const LEVELS := 20
const CELL := .125
const MAP := preload("res://assets/lunar_flight/moon.jpg")
const GROUND := preload("res://scripts/research/lunar_flight/ground.gdshader")
const STONES := preload("res://scripts/research/lunar_flight/stones.gdshader")
# Each orthogonal projection owns a fixed pair of body axes. The primary
# projection drives the near clipmap. Materials and rock fields overlap
# across its boundaries, including both geographic poles.
const PLANES := [Basis(Vector3.FORWARD,Vector3.RIGHT,Vector3.DOWN),
	Basis.IDENTITY, Basis(Vector3.RIGHT,Vector3.BACK,Vector3.DOWN)]

var terrain := MeshInstance3D.new()
var stones := Node3D.new()
var rock_layers: Array[MultiMeshInstance3D] = []
var layer_ranges: Array[float] = []
var materials: Array[ShaderMaterial] = []
var sun := DirectionalLight3D.new()
var field: ImageTexture
var regolith: ImageTexture
var grit: ImageTexture
var breccia: ImageTexture
var contact := PackedByteArray()
var spans := Vector4.ZERO

func _read_bed(path: String, side := SIDE) -> ImageTexture:
	var bytes := FileAccess.get_file_as_bytes(path)
	assert(bytes.size() == side * side * 4, "Invalid surface field " + path)
	var data := Image.create_from_data(side, side, false, Image.FORMAT_RGBA8, bytes)
	data.generate_mipmaps()
	return ImageTexture.create_from_image(data)

func setup(_logger = null) -> void:
	if chart == null:
		chart = Chart.new()
	var data := chart.image
	field = ImageTexture.create_from_image(data)
	regolith = _read_bed("res://assets/lunar_flight/regolith.bin")
	grit = _read_bed("res://assets/lunar_flight/grit.bin")
	breccia = _read_bed("res://assets/lunar_flight/breccia.bin",512)
	terrain.name = "ContinuousSurface"
	terrain.mesh = _clipmap()
	# Keep the whole clipmap out of the short-range boulder shadow atlas.
	terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ground := _material(GROUND)
	ground.set_shader_parameter("map_tex", MAP)
	ground.set_shader_parameter("grain", _filtered(load("res://assets/textures/generated/regolith_near_albedo.png")))
	ground.set_shader_parameter("dust", _filtered(load("res://assets/textures/generated/regolith_near_normal.png")))
	terrain.material_override = ground
	terrain.custom_aabb = AABB(Vector3.ONE * -40000000, Vector3.ONE * 80000000)
	add_child(terrain)
	stones.name = "Ejecta"
	add_child(stones)
	rock_material = StandardMaterial3D.new()
	contact.resize(CONTACT_SIDE*CONTACT_SIDE*4)
	_scatter(2, 37, 0.19, 0.026)
	_scatter(0, 39, 0.53, 0.073)
	_scatter(5, 32, 2.35, 0.30)
	_scatter(4, 25, 11.0, 0.97)
	# Share the same rock meshes between projections. Only overlapping faces
	# draw extra instances, faded by the same weights as the contact map.
	for _axis in [1,2]:
		for i in 4:
			var copy := rock_layers[i].duplicate() as MultiMeshInstance3D
			var mat := copy.material_override.duplicate() as ShaderMaterial
			copy.material_override = mat
			stones.add_child(copy)
			materials.append(mat)
			rock_layers.append(copy)
			layer_ranges.append(layer_ranges[i])
	var mask := Image.create_from_data(CONTACT_SIDE,CONTACT_SIDE,false,Image.FORMAT_RGBA8,contact)
	mask.generate_mipmaps()
	ground.set_shader_parameter("contact_map", ImageTexture.create_from_image(mask))
	ground.set_shader_parameter("spans", spans)
	contact.clear()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 135
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = .041
	sun.directional_shadow_split_2 = .14
	sun.directional_shadow_split_3 = .40
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.025
	sun.shadow_normal_bias = .44
	sun.light_energy = 1.35
	add_child(sun)

func _filtered(tex: Texture2D) -> ImageTexture:
	var data := tex.get_image()
	data.generate_mipmaps()
	return ImageTexture.create_from_image(data)

func _material(shader: Shader) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("relief", field)
	mat.set_shader_parameter("bed", regolith)
	if shader == GROUND:
		mat.set_shader_parameter("half_grid", float(GRID_HALF))
		mat.set_shader_parameter("cell_size", CELL)
		mat.set_shader_parameter("grit_map", grit)
	else:
		mat.set_shader_parameter("stone_map", breccia)
	mat.set_shader_parameter("periods", PERIODS)
	mat.set_shader_parameter("amplitudes", HEIGHTS)
	mat.set_shader_parameter("radius", MOON_RADIUS)
	materials.append(mat)
	return mat

# Nested grids. A level covers the hole in the next grid and shares its
# boundary. Indices never change while walking or travelling to orbit.
func _clipmap() -> ArrayMesh:
	var points := PackedVector3Array()
	var faces := PackedInt32Array()
	var stride := GRID_HALF*2+1
	var hole := GRID_HALF >> 1
	for level in range(LEVELS):
		var first := points.size()
		for z in range(-GRID_HALF, GRID_HALF+1):
			for x in range(-GRID_HALF, GRID_HALF+1):
				points.append(Vector3(x,level,z))
				if x == GRID_HALF or z == GRID_HALF:
					continue
				if level > 0 and x >= -hole and x < hole and z >= -hole and z < hole:
					continue
				var a := first + (z+GRID_HALF)*stride + x+GRID_HALF
				var c := a + stride
				faces.append_array(PackedInt32Array([a,a+1,c+1, a,c+1,c]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = faces
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result

# One periodic channel per scatter layer. Build once with the same transforms
# as the rocks so there is no screen-space halo or per-frame projection pass.
func _imprint(layer: int, point: Vector2, size: float) -> void:
	var centre := point*CONTACT_SIDE - Vector2.ONE*.5
	var extent := ceili(size*1.28)
	for z in range(floori(centre.y)-extent, ceili(centre.y)+extent+1):
		for x in range(floori(centre.x)-extent, ceili(centre.x)+extent+1):
			var dist := centre.distance_to(Vector2(x,z))/size
			if dist < 1.28:
				var pixel := (z & (CONTACT_SIDE-1))*CONTACT_SIDE + (x & (CONTACT_SIDE-1))
				var i := 4*pixel+layer
				contact[i] = maxi(contact[i],roundi(255.*(1.-smoothstep(.39,1.28,dist))))

func _scatter(variant: int, count: int, step: float, size_m: float) -> void:
	var layer := rock_layers.size()
	spans[layer] = step*count
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	# Closed poles keep the fracture planes continuous across the top.
	var rock := SphereMesh.new()
	rock.radius = 1.
	rock.height = 2.
	rock.radial_segments = 20 if size_m > .8 else (14 if size_m > .2 else 9)
	rock.rings = 11 if size_m > .8 else (7 if size_m > .2 else 4)
	batch.mesh = rock
	batch.instance_count = count * count
	var rng := RandomNumberGenerator.new()
	rng.seed = WORLD_SEED + variant
	for i in range(batch.instance_count):
		var shape := Basis(Vector3.UP, rng.randf() * TAU).rotated(Vector3.RIGHT, rng.randf_range(-0.38, 0.38))
		var scale_m := size_m * (0.22 + 1.52 * pow(rng.randf(), 4.0))
		var stretch := Vector3(rng.randf_range(.73,1.24),rng.randf_range(.78,1.42),rng.randf_range(.72,1.24))
		batch.set_instance_transform(i, Transform3D(shape.scaled_local(stretch * Vector3(1.,.64,.88) * scale_m), Vector3.ZERO))
		var x := float(i % count) + rng.randf_range(-0.08, 1.08)
		var z := floorf(float(i) / count) + rng.randf_range(-0.08, 1.08)
		var footprint := scale_m*sqrt(stretch.x*stretch.z)*CONTACT_SIDE/spans[layer]
		_imprint(layer, Vector2(x/count,z/count), footprint)
		batch.set_instance_custom_data(i, Color(x/count, z/count, rng.randf(), rng.randf()))
	var node := MultiMeshInstance3D.new()
	node.multimesh = batch
	node.custom_aabb = AABB(Vector3.ONE * -600, Vector3.ONE * 1200)
	var mat := _material(STONES)
	mat.set_shader_parameter("span", step*count)
	node.material_override = mat
	stones.add_child(node)
	rock_layers.append(node)
	layer_ranges.append(.49 * step * count)

func get_surface_height(direction_value: Vector3) -> float:
	return chart.get_surface_height(direction_value)


# Reduce before conversion to GPU floats, including at negative coordinates.
func grid_phases(travel: Vector2) -> PackedVector2Array:
	var phases := PackedVector2Array()
	var step := CELL
	for i in range(LEVELS):
		phases.append(travel.posmod(2.*step)/step)
		step *= 2.
	return phases

static func surface_frame(up: Vector3) -> Basis:
	var plane: Basis = PLANES[up.abs().max_axis_index()]
	var east := plane.x.slide(up).normalized()
	return Basis(east,up,east.cross(up))


# Maps a displacement in the fixed plane to its tangent displacement.
# The dropped coordinate follows from dot(offset, up) == 0.
static func tangent_map(frame: Basis, plane: Basis) -> Basis:
	var n := frame.y
	var axis := plane.y / plane.y.dot(n)
	return frame.transposed() * Basis(plane.x-axis*plane.x.dot(n),plane.y,plane.z-axis*plane.z.dot(n))


func update_surface(frame: Basis, eye_height: float, ground_height: float, to_sun: Vector3, _travel := Vector2.ZERO) -> void:
	var light := frame.inverse() * to_sun
	sun.basis = Basis.looking_at(-light, Vector3.RIGHT if absf(light.y) > 0.98 else Vector3.UP)
	var nadir := frame.y * MOON_RADIUS
	var axis := frame.y.abs().max_axis_index()
	var plane: Basis = PLANES[axis]
	# Keep the far arc oriented consistently with the near grid.
	if frame.y[axis] < 0.:
		plane.z = -plane.z
	var travel := Vector2(plane.x.dot(nadir),plane.z.dot(nadir))
	materials[0].set_shader_parameter("grid_map",tangent_map(frame,plane))
	materials[0].set_shader_parameter("grid_basis",frame.transposed()*surface_frame(frame.y))
	# Switching shadow_enabled compiled another shader variant mid-flight.
	# The empty shadow atlas is cheap once the last rocks have faded.
	sun.directional_shadow_max_distance = maxf(135., eye_height*.012)
	materials[0].set_shader_parameter("grid_phase",grid_phases(travel))
	materials[0].set_shader_parameter("regional_phase", nadir.posmod(4096.0))
	var weights := Vector3.ZERO
	for i in 3:
		weights[i] = smoothstep(.4,.65,absf(frame.y[i]))
	weights /= weights.x + weights.y + weights.z
	materials[0].set_shader_parameter("plane_weights",weights)
	for i in 3:
		var phase := Vector4.ZERO
		for j in 4:
			phase[j] = fposmod(nadir[i],spans[j])/spans[j]
		materials[0].set_shader_parameter("scatter_"+"xyz"[i],phase)
	for i in range(rock_layers.size()):
		var face := i >> 2
		var node := rock_layers[i]
		node.visible = eye_height < layer_ranges[i] and weights[face] > 0.
		if not node.visible:
			continue
		var mat := node.material_override as ShaderMaterial
		var axes: Basis = PLANES[face]
		var root := Vector2(axes.x.dot(nadir),axes.z.dot(nadir))
		mat.set_shader_parameter("travel",root.posmod(spans[i%4]))
		mat.set_shader_parameter("rock_phase",root.posmod(128.))
		mat.set_shader_parameter("rock_map",tangent_map(frame,axes))
		var east := axes.x.slide(frame.y).normalized()
		mat.set_shader_parameter("rock_basis",frame.transposed()*Basis(east,frame.y,east.cross(frame.y)))
		mat.set_shader_parameter("rock_weight",sqrt(weights[face]))
	for i in materials.size():
		if i > 0 and not rock_layers[i-1].visible:
			continue
		var mat := materials[i]
		mat.set_shader_parameter("frame", frame)
		mat.set_shader_parameter("sunward", light)
		mat.set_shader_parameter("eye", eye_height)
		mat.set_shader_parameter("base", ground_height)
		if i == 0:
			mat.set_shader_parameter("bed_phase", nadir.posmod(128.0))
		for band in range(4):
			var p := frame.y * (MOON_RADIUS / PERIODS[band])
			mat.set_shader_parameter("origin%d" % band, p - p.floor())
