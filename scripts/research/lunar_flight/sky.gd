extends RefCounted

# Short-session model in the Moon-fixed frame. The sub-Earth point is at
# longitude zero. No new orbital clock or changes to the shared simulation.
const SYSTEM := preload("res://config/planets/celestial_system.json")
const DAY := preload("res://assets/lunar_flight/2k_earth_daymap.jpg")
const CLOUDS := preload("res://assets/lunar_flight/2k_earth_clouds.jpg")
const SHADER := preload("res://scripts/research/lunar_flight/sky.gdshader")
var shader := ShaderMaterial.new()
var earth_position: Vector3
var earth_size: float
var spin_period: float
var longitude := .06

func setup(env: Environment) -> void:
	var bodies := {}
	for body in SYSTEM.data.bodies:
		bodies[body.id] = body
	earth_position = Vector3.RIGHT * float(bodies.moon.orbit.semi_major_axis_m)
	earth_size = bodies.earth.radius_m
	spin_period = bodies.earth.rotation.period_s
	shader.shader = SHADER
	shader.set_shader_parameter("earth",DAY)
	shader.set_shader_parameter("clouds",CLOUDS)
	shader.set_shader_parameter("sun_radius",bodies.sun.radius_m/bodies.earth.orbit.semi_major_axis_m)
	env.sky = Sky.new()
	env.sky.radiance_size = Sky.RADIANCE_SIZE_32
	env.sky.sky_material = shader
	env.background_mode = Environment.BG_SKY

func update(frame: Basis, distance_m: float, sun: Vector3, pixel_angle: float, dt: float) -> void:
	var offset := earth_position - frame.y*distance_m
	var inv := frame.transposed()
	# This is the longitude at the disc centre, not the body's spin angle.
	# Eastward rotation brings progressively more western terrain into view.
	longitude = fposmod(longitude - dt/spin_period, 1.)
	shader.set_shader_parameter("earth_radius",earth_size/offset.length())
	shader.set_shader_parameter("earth_dir",inv*offset.normalized())
	shader.set_shader_parameter("north",inv*Vector3.UP)
	shader.set_shader_parameter("sun_dir",inv*sun)
	shader.set_shader_parameter("earth_sun_dir",inv*sun)
	shader.set_shader_parameter("pixel_angle",pixel_angle)
	shader.set_shader_parameter("longitude",longitude)


## Analytical Moon-sky update from CelestialEnvironment (no local clocks).
## All direction arguments MUST already be in the same ray space as the shader
## uniform render_to_tangent * EYEDIR. Pass render_to_tangent explicitly too.
func update_celestial(
	render_to_tangent: Basis,
	sun_in_ray: Vector3,
	earth_dir_in_ray: Vector3,
	earth_angular_radius: float,
	earth_pole_in_ray: Vector3,
	earth_sun_dir_in_ray: Vector3,
	sub_observer_u: float,
	pixel_angle: float
) -> void:
	shader.set_shader_parameter("render_to_tangent", render_to_tangent)
	shader.set_shader_parameter("earth_radius", earth_angular_radius)
	shader.set_shader_parameter("earth_dir", earth_dir_in_ray.normalized())
	shader.set_shader_parameter("north", earth_pole_in_ray.normalized())
	shader.set_shader_parameter("sun_dir", sun_in_ray.normalized())
	shader.set_shader_parameter("earth_sun_dir", earth_sun_dir_in_ray.normalized())
	shader.set_shader_parameter("pixel_angle", maxf(pixel_angle, 0.00002))
	shader.set_shader_parameter("longitude", fposmod(sub_observer_u - 0.5, 1.0))
