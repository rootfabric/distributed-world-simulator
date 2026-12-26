extends RefCounted

const Solar = preload("res://scripts/simulation/celestial/solar_environment.gd")
const Site = preload("res://scripts/world/moon_range/site.gd")
const EARTH_EXIT := 9000000.
const MOON_EXIT := 18000000.
var frames := {}
var radii := {}
var earth_chart := Transform3D.IDENTITY
var moon_chart := Transform3D.IDENTITY
var space := false
var solar_frame := false
var destination := "moon"
var environment: Environment
var material: ShaderMaterial
var solar := {}
var time_s := 0.
var probe := {"projected_m2":1., "radiating_m2":4., "absorptivity":.6, "emissivity":.85,
	"capacity_j_k":50000., "temperature_k":295., "limit_k":1200., "damage_j":0.}


func update(model, anchor: Transform3D, datum: float) -> void:
	var now: float = model.current_time_s()
	if frames.is_empty() or time_s != now:
		time_s = now
		frames = model.flight_frames(now)
	if frames.is_empty():
		return
	if radii.is_empty():
		for id in frames:
			radii[id] = model.celestial_system.get_body_radius(id)
	earth_chart = frames.earth * anchor
	moon_chart = frames.moon * Transform3D(Site.Chart.SITE, Site.Chart.SITE.y * datum)


func space_frame() -> Transform3D:
	# Preserve orbital translation near Earth, but never its daily rotation.
	return Transform3D(Basis.IDENTITY, frames.sun.origin if solar_frame else frames.earth.origin)


func frame(lunar: bool, local_anchor: Transform3D) -> Transform3D:
	if space:
		return space_frame()
	return moon_chart * local_anchor if lunar else earth_chart


func transfer(camera: Camera3D, lunar: bool, local_anchor: Transform3D, solar_route: bool) -> bool:
	var current := frame(lunar, local_anchor)
	var pose := current * camera.transform
	var de := pose.origin.distance_to(frames.earth.origin)
	var dm := pose.origin.distance_to(frames.moon.origin)
	var near_moon := dm < MOON_EXIT * (1. if lunar else .9)
	var near_earth := de < EARTH_EXIT * (1. if not space and not lunar else .9)
	var was_space := space
	var was_solar := solar_frame
	space = not near_moon and not near_earth
	solar_frame = space and (solar_route or de > (2.e9 if was_solar else 2.5e9))
	if was_space != space or lunar != near_moon or was_solar != solar_frame:
		camera.transform = frame(near_moon, local_anchor).affine_inverse() * pose
	return near_moon


func solar_target(eye: Vector3) -> Vector3:
	# Approach the facing hemisphere, stopping in the chromosphere.
	return frames.sun.origin + frames.sun.origin.direction_to(eye) * (float(radii.sun) + 1500000.)


func render(camera: Camera3D, dt: float) -> void:
	if environment == null:
		environment = Environment.new()
		environment.background_mode = Environment.BG_SKY
		environment.sky = Sky.new()
		material = ShaderMaterial.new()
		material.shader = load("res://scripts/simulation/celestial/flight_sky.gdshader")
		environment.sky.sky_material = material
		environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		material.set_shader_parameter("earth_map", load("res://assets/lunar_flight/2k_earth_daymap.jpg"))
		material.set_shader_parameter("moon_map", load("res://assets/lunar_flight/moon.jpg"))
	camera.environment = environment
	var eye := space_frame() * camera.position
	var to_root := camera.basis * camera.global_basis.inverse()
	material.set_shader_parameter("to_root", to_root)
	material.set_shader_parameter("solar_phase", fmod(time_s / 500., 10000.))
	material.set_shader_parameter("pixel_angle", 2.*tan(deg_to_rad(camera.fov)*.5)/maxf(1.,camera.get_viewport().get_visible_rect().size.y))
	for id in frames:
		var offset: Vector3 = frames[id].origin - eye
		var dir := offset.normalized()
		material.set_shader_parameter(id, Vector4(dir.x,dir.y,dir.z,float(radii[id])/maxf(1.,offset.length())))
		material.set_shader_parameter(id+"_fixed", frames[id].basis.transposed())
		if id != "sun":
			material.set_shader_parameter(id+"_light", frames[id].origin.direction_to(frames.sun.origin))
	solar = Solar.sample(eye.distance_to(frames.sun.origin), radii.sun)
	var exposure := 1.
	var sunward := eye.direction_to(frames.sun.origin)
	for id in ["earth", "moon"]:
		var offset: Vector3 = frames[id].origin - eye
		var along := offset.dot(sunward)
		if along > 0. and along < solar.distance_m and offset.cross(sunward).length() < radii[id]:
			exposure = 0.
	solar.exposure = exposure
	Solar.heat_step(probe, solar, dt, exposure)


## Clip a full displacement, not just the endpoint, at the photosphere.
func clip_sun(start: Vector3, finish: Vector3) -> Vector3:
	var delta := finish-start
	var dir := delta.normalized()
	var offset: Vector3 = frames.sun.origin-start
	var along := offset.dot(dir)
	var radius := float(radii.sun) + 1.
	var chord := radius*radius - (offset-dir*along).length_squared()
	if along > 0. and chord >= 0.:
		var hit := along - sqrt(chord)
		if hit <= delta.length():
			return start + dir * maxf(0.,hit)
	return finish
