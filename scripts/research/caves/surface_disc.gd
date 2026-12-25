extends Node3D
## Continuous Earth surface LOD disc using the simulation's ground.gdshader and
## DEM/relief uniforms, aligned to local Field coordinates. Hides cut openings
## through dig_mask (surface-near cut spheres) so cave mouths open on the surface.

const Elev = preload("res://scripts/research/earth_flight/elevation.gd")

const RINGS := 336
const SECTORS := 448
const REC_WIDTH := 256

var terrain := MeshInstance3D.new()
var material := ShaderMaterial.new()
var _dig_tex: ImageTexture
var _dem_owner = null


func _init() -> void:
	terrain.name = "ContinuousEarthDisc"
	terrain.mesh = _disc()
	terrain.custom_aabb = AABB(Vector3.ONE * -95000000, Vector3.ONE * 190000000)
	terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	terrain.material_override = material
	add_child(terrain)
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func setup_surface(dem_owner) -> void:
	_dem_owner = dem_owner
	dem_owner.setup_fields()
	material.shader = preload("res://scripts/research/earth_flight/ground.gdshader")
	material.set_shader_parameter("rock", load("res://assets/earth_flight/rock_face_03.jpg"))
	material.set_shader_parameter("earth_day", load("res://assets/earth_flight/8k_earth_daymap.jpg"))
	material.set_shader_parameter("earth_night", load("res://assets/earth_flight/8k_earth_nightmap.jpg"))
	material.set_shader_parameter("meadow", load("res://assets/earth_flight/grass_path_2.jpg"))
	material.set_shader_parameter("fields_tex", load("res://assets/earth_flight/aerial_grass_rock.jpg"))
	material.set_shader_parameter("gravel", load("res://assets/earth_flight/rocky_terrain_02.jpg"))
	material.set_shader_parameter("weather", load("res://assets/earth_flight/8k_earth_clouds.jpg"))

	material.set_shader_parameter("dem", _rf_texture(dem_owner.fields["earth"]))
	material.set_shader_parameter("alps", _rf_texture(dem_owner.fields["alps"]))
	material.set_shader_parameter("detail_map", _rf_texture(dem_owner.fields["detail"]))
	material.set_shader_parameter("joint_map", _rf_texture(dem_owner.fields["joints"]))
	material.set_shader_parameter("patch_frame", dem_owner.alpine.transposed())
	material.set_shader_parameter("periods", Elev.PERIODS)
	material.set_shader_parameter("joint_period", dem_owner.Relief.JOINT_PERIOD)
	material.set_shader_parameter("joint_rise", dem_owner.Relief.JOINT_RISE)
	material.set_shader_parameter("relief_period", dem_owner.Relief.PERIOD)
	material.set_shader_parameter("pad_radii", dem_owner.pad_radii)
	material.set_shader_parameter("pad_height", dem_owner.pad_height)
	# No collapse-hill patch in this research stand.
	material.set_shader_parameter("hill_min", Vector3(1e12, 1e12, 1e12))
	material.set_shader_parameter("hill_max", Vector3(1e12 + 1.0, 1e12 + 1.0, 1e12 + 1.0))
	material.set_shader_parameter("dig_tile", false)
	material.set_shader_parameter("dig_active", false)
	material.set_shader_parameter("climate_snow", 0.0)
	material.set_shader_parameter("relief_mode", dem_owner.relief.mode if dem_owner.relief != null else 2)
	_dig_tex = ImageTexture.create_from_image(Image.create(REC_WIDTH, 2, false, Image.FORMAT_RGBAF))
	material.set_shader_parameter("dig_mask", _dig_tex)


func _rf_texture(src: Image) -> ImageTexture:
	var copy := src.duplicate() as Image
	copy.convert(Image.FORMAT_RF)
	copy.generate_mipmaps()
	return ImageTexture.create_from_image(copy)


func update_for_camera(cam_field: Vector3, map, solar_planet: Vector3) -> Basis:
	# Local orthonormal view basis with +Y = radial up at camera in Field coords.
	var up_field := (cam_field - Vector3(0.0, -6371969.0, 0.0)).normalized()
	var x_axis := (Vector3.RIGHT - up_field * up_field.x)
	if x_axis.length_squared() < 1e-6:
		x_axis = Vector3.FORWARD - up_field * up_field.z
	x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(up_field).normalized()
	var L := Basis(x_axis, up_field, z_axis).orthonormalized()
	transform = Transform3D(L, cam_field)

	var R := Elev.RADIUS
	var cam_elev := (cam_field - Vector3(0.0, -6371969.0, 0.0)).length() - R
	var base_h: float = map.surface(L.y)
	var eye := cam_elev - base_h
	var frame_planet: Basis = map.anchor * L
	var relief = _dem_owner.relief

	material.set_shader_parameter("frame", frame_planet)
	material.set_shader_parameter("eye", eye)
	material.set_shader_parameter("base", base_h)
	material.set_shader_parameter("sunward", frame_planet.transposed() * solar_planet)
	material.set_shader_parameter("relief_mode", relief.mode)
	material.set_shader_parameter("relief_center", Basis(relief.center(frame_planet.y, 0), relief.center(frame_planet.y, 1), relief.center(frame_planet.y, 2)))
	material.set_shader_parameter("joint_center", Basis(relief.center(frame_planet.y, 0, true), relief.center(frame_planet.y, 1, true), relief.center(frame_planet.y, 2, true)))
	material.set_shader_parameter("pad_delta", (frame_planet.y - _dem_owner.pad_center) * R)
	material.set_shader_parameter("pad_radii", _dem_owner.pad_radii)
	material.set_shader_parameter("pad_height", _dem_owner.pad_height)

	var uv := Vector2(0.5 + atan2(-frame_planet.y.z, frame_planet.y.x) / TAU, clampf(acos(clampf(frame_planet.y.y, -1.0, 1.0)) / PI, 0.5 / 4096.0, 1.0 - 0.5 / 4096.0))
	var texel := uv * Vector2(8192.0, 4096.0) - Vector2.ONE * 0.5
	material.set_shader_parameter("center_uv", uv)
	material.set_shader_parameter("cell", texel.floor())
	material.set_shader_parameter("fraction", texel - texel.floor())
	material.set_shader_parameter("patch_origin", _dem_owner.alpine.transposed() * frame_planet.y * R)
	for i in range(3):
		var p := frame_planet.y * (R / Elev.PERIODS[i])
		material.set_shader_parameter("center%d" % i, p - p.floor())
	material.set_shader_parameter("phase", Vector2(cam_field.x, cam_field.z))
	# Align ground.gdshader's chart_position with Field positions for in_cut():
	# chart_position = chart_eye + chart_frame * ground, and P_field = cam_field + L * ground.
	material.set_shader_parameter("chart_tile", Vector3i(0, 0, 0))
	material.set_shader_parameter("chart_eye", cam_field)
	material.set_shader_parameter("chart_frame", L)
	return L


# Upload only surface-near cut spheres to dig_mask (ground disc only needs
# in_cut() near natural ground level). Format matches EarthDigView._upload_cuts.
func update_dig_mask(field, max_tiles := 16000) -> void:
	var filtered := {}
	for key: Vector3i in field.cuts:
		var keep := PackedVector4Array()
		for c: Vector4 in field.cuts[key]:
			var sy: float = field.surface_y(c.x, c.z)
			if absf(c.y - sy) < c.w + 1.6:
				keep.append(c)
		if not keep.is_empty():
			filtered[key] = keep
			if filtered.size() >= max_tiles:
				break
	material.set_shader_parameter("dig_active", not filtered.is_empty())
	if filtered.is_empty():
		return

	var slots := maxi(4, nearest_po2(filtered.size() * 4))
	var count := slots + 1
	for list: PackedVector4Array in filtered.values():
		count += list.size()
	var image := Image.create(REC_WIDTH, maxi(2, ceili(float(count) / float(REC_WIDTH))), false, Image.FORMAT_RGBAF)
	var occupied := PackedByteArray()
	occupied.resize(slots)
	var next := slots + 1
	var longest := 0
	for key: Vector3i in filtered:
		var cuts: PackedVector4Array = filtered[key]
		var bucket := ((key.x * 73856093) ^ (key.y * 19349663) ^ (key.z * 83492791)) & (slots - 1)
		var probes := 1
		while occupied[bucket] != 0:
			bucket = (bucket + 1) & (slots - 1)
			probes += 1
		occupied[bucket] = 1
		longest = maxi(longest, probes)
		var address := bucket + 1
		image.set_pixel(address % REC_WIDTH, address / REC_WIDTH, Color(key.x, key.y, key.z, next))
		var origin := Vector3(key) * 2.0
		for i in cuts.size():
			var c := cuts[i]
			var p := Vector3(c.x, c.y, c.z) - origin
			var radius := -absf(c.w) if i == cuts.size() - 1 else absf(c.w)
			image.set_pixel(next % REC_WIDTH, next / REC_WIDTH, Color(p.x, p.y, p.z, radius))
			next += 1
	image.set_pixel(0, 0, Color(slots - 1, longest, 0.0, 0.0))
	if _dig_tex == null:
		_dig_tex = ImageTexture.create_from_image(image)
	else:
		_dig_tex.set_image(image)
	material.set_shader_parameter("dig_mask", _dig_tex)


static func _disc() -> ArrayMesh:
	var points := PackedVector3Array([Vector3.ZERO])
	var faces := PackedInt32Array()
	for i in range(RINGS):
		for j in range(SECTORS):
			var angle := TAU * j / SECTORS
			points.append(Vector3(cos(angle), float(i + 1) / RINGS, sin(angle)))
			var a := 1 + i * SECTORS + j
			var b := 1 + i * SECTORS + (j + 1) % SECTORS
			if i == 0:
				faces.append_array(PackedInt32Array([0, a, b]))
			else:
				faces.append_array(PackedInt32Array([a - SECTORS, a, b, a - SECTORS, b, b - SECTORS]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = faces
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result
