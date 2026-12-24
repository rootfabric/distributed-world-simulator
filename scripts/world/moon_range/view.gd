extends Node3D

const Surface = preload("res://scripts/research/lunar_flight/surface.gd")
const Hill = preload("res://scripts/world/earth/hill/hill_field.gd")
const SITE := Surface.Chart.SITE
var surface := Surface.new()
var sky := preload("res://scripts/research/lunar_flight/sky.gd").new()
var env := Environment.new()
var origin: Vector3
var mesh := preload("res://scripts/world/earth/earth_dig_view.gd").new()
var stream := preload("stream.gd").new()
var soil
var environment_seconds := 0.0
var conditions := {}
var previous_up := Vector3.ZERO
var previous_east := Vector3.ZERO
var travel := Vector2.ZERO


func setup(runtime) -> void:
	add_child(surface)
	soil = runtime.moon_soil
	surface.chart = soil.map
	surface.setup()
	surface.sun.shadow_bias = .09
	surface.sun.shadow_normal_bias = .85
	origin = SITE.y * (Surface.MOON_RADIUS + surface.get_surface_height(SITE.y))
	var patch := Hill.PATCH.grow(-0.25)
	surface.materials[0].set_shader_parameter("patch_min",patch.position)
	surface.materials[0].set_shader_parameter("patch_max",patch.end)
	sky.setup(env)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(.84,.87,.94)
	env.ambient_light_energy = .26
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	add_child(mesh)
	mesh.setup_moon(surface)
	runtime.moon_soil.rebuilt.connect(mesh.update_tiles)
	mesh.update_tiles(runtime.moon_soil.tiles)
	runtime.moon_hill.root = self
	runtime.moon_hill._sync()
	for i in Hill.CENTERS.size():
		var label := Label3D.new()
		label.position = Vector3(Hill.CENTERS[i],3.55,-9.8)
		label.text = "%d   %s" % [i+1,Hill.TITLES[i]]
		label.font_size = 86
		label.pixel_size = .005
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.modulate = Color("ffe1a3")
		label.visibility_range_end = 65.
		add_child(label)

	_prime_renderer()


# Hidden nodes do not compile their graphics pipelines. Draw a single tiny
# isolated frame during connection, before any player can cross the midpoint.
func _prime_renderer() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var preview := SubViewport.new()
	preview.size = Vector2i(64,64)
	preview.own_world_3d = true
	preview.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(preview)
	var camera := Camera3D.new()
	camera.environment = env
	camera.basis = Basis(Vector3.RIGHT,-1.2)
	preview.add_child(camera)
	var sun := SITE * preload("site.gd").SUN.normalized()
	var base := surface.get_surface_height(SITE.y)
	surface.update_surface(SITE,2.,base,sun,Vector2.ZERO)
	sky.update(SITE,origin.length()+2.,sun,.02,0.)
	preview.add_child(surface.sun.duplicate())
	preview.add_child(surface.terrain.duplicate())
	preview.add_child(surface.rock_layers[0].duplicate())
	# The first billboard enters at 65 m. Warm its font/outline pipeline
	# and a real excavated tile (custom vertex data and shadow pass) too.
	for child in get_children():
		if child is Label3D:
			var caption := child.duplicate() as Label3D
			caption.position = -camera.basis.z*3.
			preview.add_child(caption)
			break
	var ground := surface.materials[0]
	ground.set_shader_parameter("pad_active",true)
	mesh.project_moon(surface,Vector3(-16.,2.,-6.))
	for tile in mesh.get_children():
		if tile is MeshInstance3D and tile.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
			var chunk := tile.duplicate() as MeshInstance3D
			chunk.position = -camera.basis.z*4. - chunk.get_aabb().get_center()
			preview.add_child(chunk)
			break
	RenderingServer.frame_post_draw.connect(preview.queue_free,CONNECT_ONE_SHOT)


func render(camera: Camera3D, dt: float) -> float:
	var eye := to_local(camera.global_position)
	var radial := origin + SITE * eye
	var up := radial.normalized() if radial.length_squared() > .01 else SITE.y
	var east := Vector3.UP.cross(up)
	# Transport the texture and clipmap axes through the geographic poles.
	var arc := (up-previous_up)*Surface.MOON_RADIUS
	if arc.length_squared() <= 10000.:
		east = previous_east.slide(up)
	if east.length_squared() < 1.e-16:
		east = SITE.x
	east = east.normalized()
	var frame := Basis(east,up,east.cross(up))
	var base := surface.get_surface_height(up)
	var height := radial.length() - Surface.MOON_RADIUS - base
	var sun := Surface.Chart.sunlight(environment_seconds)
	conditions = soil.map.get_surface_state(up, environment_seconds)
	surface.transform = Transform3D(SITE.transposed()*frame,eye)
	var nearby := eye.length() < 3000.
	for i in range(1,surface.materials.size()):
		var rocks := surface.materials[i]
		rocks.set_shader_parameter("render_to_tangent",surface.global_basis.transposed())
		rocks.set_shader_parameter("pad_active",nearby)
		rocks.set_shader_parameter("pad_eye",eye)
		rocks.set_shader_parameter("pad_frame",surface.basis)
	var ground := surface.materials[0]
	ground.set_shader_parameter("pad_active",nearby)
	ground.set_shader_parameter("pad_eye",eye)
	ground.set_shader_parameter("pad_frame",surface.basis)
	# Accumulate true tangent metres. A degree of longitude shrinks towards the poles.
	previous_east = east
	if arc.length_squared() > 10000.:
		travel = Vector2(atan2(-up.z,up.x),-asin(clampf(up.y,-1.,1.)))*Surface.MOON_RADIUS
	else:
		travel += Vector2(arc.dot(east),arc.dot(frame.z))
	previous_up = up
	surface.update_surface(frame,height,base,sun,travel)
	stream.update(soil,mesh,eye)
	mesh.project_moon(surface,eye)
	sky.update(frame,radial.length(),sun,deg_to_rad(camera.fov)/get_viewport().size.y,dt)
	sky.shader.set_shader_parameter("render_to_tangent",surface.global_basis.transposed())
	camera.environment = env
	camera.far = maxf(height,0.) + Surface.MOON_RADIUS * 2.6
	return soil.map.distance(eye)


func _exit_tree() -> void:
	stream.finish()
