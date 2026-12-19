extends Node3D

const Earth = preload("res://scripts/world/earth/procedural_earth_world.gd")
const Bootstrap = preload("res://scripts/characters/runtime/production_avatar_bootstrap.gd")
const Avatar = preload("res://scripts/characters/avatar/player_avatar_host.gd")
const Contract = preload("res://scripts/characters/avatar/avatar_contract.gd")
const COLORS := {"P1": Color("71e5ff"), "P2": Color("ffca69")}

var earth := Earth.new()
var camera := Camera3D.new()
var avatars := {}
var shown := {}
var yaw := {}
var tags := {}
var hud := Label.new()
var me: String
var frame: Basis
var origin: Vector3


func setup(player: String) -> bool:
	me = player
	get_window().title = "Earth   /   " + me
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	add_child(earth)
	if not earth.setup():
		return false
	# Spend the local mesh resolution on the playable patch.
	earth.local_radius_m = 850.0
	earth.prepare_surface_region(earth.find_biome_direction("grassland"))
	origin = earth.get_surface_anchor()
	print("BIOME ", earth.get_biome_name_at(origin.normalized()), " ", origin)
	frame = Basis(earth.surface_east, origin.normalized(), earth.surface_north).orthonormalized()
	earth.update_for_view(origin + frame.y * 3, origin, false)
	# Rotate the floating-origin terrain into the local tangent frame.
	earth.basis = frame.inverse()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("86bde1")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d4e3fc")
	env.ambient_light_energy = 0.55
	env.fog_enabled = true
	env.fog_density = 0.003
	env.fog_light_color = Color("a9cfea")
	camera.environment = env
	camera.far = 1200
	camera.fov = 52
	add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -32, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 45
	add_child(sun)
	var runtime: Dictionary = Bootstrap.create_runtime()
	if not runtime.success:
		return false
	for id in COLORS:
		var actor := Avatar.new()
		add_child(actor)
		if not actor.setup(runtime.details.catalog, runtime.details.providers, "character/quaternius/regular", id == me).success:
			return false
		actor.set_first_person_mode(false)
		print("MODEL ", id, " ", actor.create_report().presenter.engine.asset_mode)
		avatars[id] = actor
		yaw[id] = 0.0
		var tag := Label3D.new()
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.modulate = COLORS[id]
		tag.font_size = 36
		tag.outline_size = 12
		tag.no_depth_test = true
		tag.pixel_size = 0.007
		add_child(tag)
		tags[id] = tag
	for x in [0, 100]:
		for z in range(-40, 41, 2):
			var marker := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(0.10, 0.10, 1.4)
			var mat := StandardMaterial3D.new()
			mat.albedo_color = Color("ffb13a")
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			box.material = mat
			marker.mesh = box
			marker.position = ground(Vector2(x, z))
			add_child(marker)
	var panel := PanelContainer.new()
	panel.position = Vector2(14, 14)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("081423df")
	style.set_corner_radius_all(8)
	style.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", style)
	panel.add_child(hud)
	add_child(panel)
	hud.add_theme_font_size_override("font_size", 16)
	hud.modulate = COLORS[me]
	return true


func ground(pos: Vector2) -> Vector3:
	var dir := (origin + frame.x * pos.x + frame.z * pos.y).normalized()
	return frame.inverse() * (earth.get_surface_point(dir) - origin)


func read_axis() -> Vector2:
	return Vector2(
		int(Input.is_physical_key_pressed(KEY_D)) - int(Input.is_physical_key_pressed(KEY_A)),
		int(Input.is_physical_key_pressed(KEY_S)) - int(Input.is_physical_key_pressed(KEY_W))
	).limit_length()


func present(states: Dictionary, delta: float, auto_run: bool) -> void:
	for id in COLORS:
		var s: Dictionary = states[id]
		var prev: Vector2 = shown.get(id, s.pos)
		var pos := prev.lerp(s.pos, 1.0 - exp(-18.0 * delta))
		shown[id] = pos
		var v := (pos - prev) / maxf(delta, 0.0001)
		if v.length() > 0.1:
			yaw[id] = atan2(v.x, v.y)
		var actor = avatars[id]
		actor.position = ground(pos)
		var applied: Dictionary = actor.apply_motion_state({
			"schema": Contract.MOTION_SCHEMA, "grounded": true,
			"velocity": {"x": v.x, "y": 0.0, "z": v.y},
			"facing_yaw": yaw[id], "state_revision": s.seq})
		if not applied.success:
			push_error(applied.error_code)
		tags[id].position = actor.position + Vector3.UP * 2.25
		tags[id].text = "%s   /   %s" % [id, s.owner]
	var focus: Vector3 = avatars[me].position
	var other: Vector3 = avatars["P2" if me == "P1" else "P1"].position
	focus += (other - focus).limit_length(12.0) * 0.4
	camera.position = focus + Vector3(-4.8, 5.4, 9.5)
	camera.look_at(focus + Vector3.UP)
	var mine: Dictionary = states[me]
	hud.text = "ЗЕМЛЯ    /    %s    /    Сервер %s    /    Переходы %d\n" % [me, mine.owner, mine.epoch - 1]
	hud.text += "X %+.1f м     Z %+.1f м     •     %s\n" % [mine.pos.x, mine.pos.y, "Авто" if auto_run else "Вручную"]
	hud.text += "WASD  движение     Пробел  стоп     F  авто"


func capture_frame() -> void:
	await RenderingServer.frame_post_draw
	var path := OS.get_environment("DWS_DUO_OUT") + "/" + me + ".png"
	if get_viewport().get_texture().get_image().save_png(path) != OK:
		push_error("capture failed")
