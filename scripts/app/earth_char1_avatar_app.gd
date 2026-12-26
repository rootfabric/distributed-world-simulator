extends "res://scripts/app/earth_p3_resource_mining_app.gd"

const EarthLocalAvatarPresenterScript = preload(
	"res://scripts/characters/runtime/earth_local_avatar_presenter.gd"
)
const EarthNetworkAvatarPresenterScript = preload(
	"res://scripts/characters/runtime/earth_network_avatar_presenter.gd"
)

const Grove = preload("res://scripts/world/earth/earth_grove.gd")
const RangeView = preload("res://scripts/world/earth/earth_mvp_range.gd")
const FreeCamera = preload("res://scripts/world/earth/earth_mvp_free_camera.gd")
const RangeHud = preload("res://scripts/world/earth/earth_mvp_hud.gd")
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Pickaxe = preload("res://scripts/world/earth/earth_pickaxe.gd")
var _buildings: Buildings
const DigView = preload("res://scripts/world/earth/earth_dig_view.gd")
const Excavation = preload("res://scripts/world/earth/earth_excavation.gd")
var _dig_view: DigView
var _dig_action := false
var _dig_feedback := ""
var _dig_feedback_ms := 0
const Probe = preload("res://scripts/world/earth/earth_probe.gd")
const Pistol = preload("res://scripts/world/earth/earth_probe_pistol.gd")
const Rounds = preload("res://scripts/world/earth/earth_probe_view.gd")
var _first_probe: Pistol
var _rounds: Rounds
var _probe_setting := 2
var _probe_next := 0
var _probe_notice := ""
var _probe_until := 0
var _first_pick: Pickaxe
var _pick_time := -1000
var _pick_due := 0
var _last_swing := {}
var _swing_at := 0
const MoonView = preload("res://scripts/world/moon_range/view.gd")
var _moon_view: MoonView
var _environment_tick := -1
const SkyClock = preload("res://scripts/world/earth/earth_sky_clock.gd")
var _sky_anchor := {}
var _server_sky_scale := 1.0
var _environment_at_ms := 0
var _clock_sync_in_progress := false
var _lighting_manual_time_override := false
var _clock_signal_connected := false
var _camera_moon := false
var _orbit := preload("res://scripts/world/earth/orbital_flight.gd").new()
var _solar_arrival := Vector3.ZERO
var _terrain_mask := 0
var _cruising := false
var _cruise_speed := 0.
var _base_fov := 70.
var _zoom := 1.
const MOON_ARRIVAL := MoonSite.PAD + Vector3.UP*2.5
var _frame_start := 0
var _peak_interval := 0
var _peak_altitude := 0.
var _rendered_altitude := 0.
var _intervals := PackedInt64Array()
var _grove: Grove
var _axe := false
var _wood_litres := 0.0
const LoggingView = preload("res://scripts/world/earth/earth_logging_view.gd")
var _logging_view: LoggingView
const RenderDistance = preload("res://scripts/world/earth/render_distance.gd")
var _render_distance: RenderDistance
const AdminView = preload("res://scripts/world/earth/admin_view.gd")
var _admin_view: AdminView
var _range: RangeView
var _range_hud: RangeHud
var _last_step_height := NAN
var _step_offset := 0.0
var _local_motion := preload("res://scripts/world/earth/earth_local_motion.gd").new()
var _flight: FreeCamera
var _flight_frame: Node3D
var char1_avatar_presentation
var _char1_setup_error := ""
var _char1_third_person_camera: Camera3D
var _char1_third_person := false
var _char1_camera_toggles := 0
var _body_pose := {"crouch": false, "lean": 0, "held": false, "light": false, "pitch": 0.0}
const Grips = preload("res://scripts/characters/grip_profiles.gd")
var _carry_items := {}
var _carriers := {}
var _pick_users := {}
var _last_grip_result := {}
var _last_pose := {}
var _last_pose_ms := -1000
var _keyboard_velocity := Vector2.ZERO
var _lamp_request := ""
var _lamp_desired := false
var _playtest_peer_layer: CanvasLayer
var _playtest_peer_hint: Label
var _playtest_hint_at := 0

# R3C.2: visual-only cache. Untracked remote slots never become canonical
# players, active presenter counts, ownership records or durable replay.
const R3C2_MAX_RETAINED_REMOTE_VISUALS := 2
var _r3c2_visual_prewarm_enabled := false
var _r3c2_prewarmed_remote_presenter
var _r3c2_retained_remote_presenters: Dictionary = {}
var _r3c2_prewarm_ms := 0.0
var _r3c2_visual_reuses := 0


var _kart_view = null
var _workshop = null


func _ready() -> void:
	super._ready()
	if not initialized or not presentation_enabled:
		return
	if runtime_role == "game-client" and OS.get_environment("DWS_EARTH_DAY_CYCLE") == "1":
		_server_sky_scale = 600.0
		simulation_clock.set_time_scale(_server_sky_scale)
	char1_avatar_presentation = EarthLocalAvatarPresenterScript.new()
	char1_avatar_presentation.name = "CHAR1LocalAvatar"
	# The range projects the body and camera together every render frame.
	# Interpolating only the mesh replays the previous floating origin.
	_mvp_free_camera = runtime_role == "game-client" and OS.get_environment("DWS_EARTH_MVP") == "1"
	if _mvp_free_camera:
		char1_avatar_presentation.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(char1_avatar_presentation)
	var options: Dictionary = runtime_world_definition.get("options", {})
	var setup_result: Dictionary = char1_avatar_presentation.setup(
		earth_world,
		earth_explorer,
		String(options.get("avatar_character_id", ""))
	)
	if not bool(setup_result.get("success", false)):
		_char1_setup_error = String(
			setup_result.get("error_code", "CHAR1_SETUP_FAILED")
		)
		char1_avatar_presentation.queue_free()
		char1_avatar_presentation = null
	# Presentation camera is a child of the same Earth observer frame, not an
	# alternative gameplay body. Its origin/orientation inherit the existing
	# floating-origin and player mouse-look without altering authority.
	if earth_explorer != null and earth_explorer.get_camera() != null:
		_char1_third_person_camera = Camera3D.new()
		_char1_third_person_camera.name = "CHAR1ThirdPersonCamera"
		_char1_third_person_camera.position = Vector3(0.45, 0.40, 3.65)
		_char1_third_person_camera.rotation.x = -0.28
		_char1_third_person_camera.fov = 72.0
		_char1_third_person_camera.near = 0.18
		_char1_third_person_camera.far = earth_explorer.get_camera().far
		earth_explorer.add_child(_char1_third_person_camera)
		set_char1_camera_third_person(false)
	if not _mvp_free_camera and OS.get_environment("DWS_PLAYTEST_PROFILE") == "PLAYTEST_R1_SAFE60":
		_playtest_peer_layer = CanvasLayer.new()
		_playtest_peer_layer.layer = 92
		add_child(_playtest_peer_layer)
		_playtest_peer_hint = Label.new()
		_playtest_peer_hint.position = Vector2(320, 90)
		_playtest_peer_hint.add_theme_color_override("font_color", Color(1.0, 0.92, 0.35))
		_playtest_peer_hint.add_theme_color_override("font_outline_color", Color.BLACK)
		_playtest_peer_hint.add_theme_constant_override("outline_size", 4)
		_playtest_peer_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_playtest_peer_layer.add_child(_playtest_peer_hint)
	# Heavy GLTF/PackedScene instantiation is a loading responsibility.
	# Do it before the client can reach CONNECTING->CONNECTED. A later
	# session_ready only rebinds the same read-only visual to a new NX5
	# interpolator; nothing here changes the M3 replica or transport owner.
	_r3c2_visual_prewarm_enabled = (
		runtime_role == "game-client"
		and OS.get_environment("DWS_NET_R3C2_AVATAR_PREWARM") == "1"
	)
	if _r3c2_visual_prewarm_enabled:
		var started_us := Time.get_ticks_usec()
		var candidate = _create_m3_remote_player_presenter()
		candidate.name = "R3C2PrewarmedRemoteAvatar"
		candidate.visible = false
		add_child(candidate)
		var warmed: Dictionary = candidate.prewarm_visual()
		_r3c2_prewarm_ms = float(Time.get_ticks_usec() - started_us) / 1000.0
		if bool(warmed.get("success", false)):
			# A hidden prewarmed visual must not continue idle animation or
			# interpolation until a canonical peer actually joins.
			candidate.process_mode = Node.PROCESS_MODE_DISABLED
			_r3c2_prewarmed_remote_presenter = candidate
		else:
			_char1_setup_error = String(warmed.get("error_code", "R3C2_REMOTE_VISUAL_PREWARM_FAILED"))
			candidate.queue_free()


func attach_m3_multiplayer_client(runtime) -> Dictionary:
	if _flight != null and _mvp_spectator_enabled:
		_set_mvp_spectator_enabled(false)
	var result := super.attach_m3_multiplayer_client(runtime)
	# Both regions share the clock of the primary connection, even outside the range.
	if result.success and not runtime.replica_updated.is_connected(_on_primary_sky_tick):
		runtime.replica_updated.connect(_on_primary_sky_tick)
		_on_primary_sky_tick(runtime.get_snapshot())
	if not result.success or not _mvp_free_camera:
		return result
	if _range == null:
		# Earth Flight already draws the spherical cloud shell in air.gdshaderinc.
		# The legacy flat patch follows the player's origin even in orbit.
		if atmosphere_initialized and atmosphere_manager.atmospheres.has("earth"):
			for plugin in atmosphere_manager.atmospheres["earth"].plugins:
				if plugin.get_plugin_id() == "earth_low_clouds":
					plugin.enabled = false
					plugin.set_layer_active(false)
		_range = RangeView.new()
		_range.name = "EarthRange"
		add_child(_range)
		_range.setup(earth_world, _mvp_surface_anchor_direction, _map_m3_position_to_earth_direction)
		_flight = FreeCamera.new()
		_flight.name = "SpectatorCamera"
		_flight_frame = Node3D.new()
		_range.add_child(_flight_frame)
		_flight_frame.add_child(_flight)
		_buildings = Buildings.new()
		_range.add_child(_buildings)
		_buildings.setup(false)
		_grove = Grove.new()
		_range.add_child(_grove)
		_logging_view = LoggingView.new()
		_range.add_child(_logging_view)
		_dig_view = DigView.new()
		_range.add_child(_dig_view)
		_dig_view.setup(earth_world, _range.anchor)
		_first_pick = Pickaxe.new()
		earth_explorer.get_camera().add_child(_first_pick)
		_first_pick.setup(true, char1_avatar_presentation)
		_first_probe = Pistol.new()
		_first_probe.hide()
		earth_explorer.get_camera().add_child(_first_probe)
		_first_probe.setup(true,char1_avatar_presentation)
		_rounds = Rounds.new()
		_range.add_child(_rounds)
		_body_pose["steady_view"] = true
		if DisplayServer.get_name() != "headless":
			var warmup := preload("res://scripts/world/earth/earth_range_warmup.gd").new()
			_range.add_child(warmup)
			warmup.start(earth_explorer.get_camera(), _buildings.towers)
		_range_hud = RangeHud.new()
		_range_hud.name = "EarthRangeHUD"
		add_child(_range_hud)
		if planetary_overlay != null:
			planetary_overlay.hide()
			planetary_overlay.set_process_input(false)  # Hidden debug HUD otherwise captures F1.
		_ux0_identity_label.hide()
		_ux0_state_label.hide()
		_ux0_hint_label.hide()
		_live2_action_label.offset_top = -224
		_live2_action_label.offset_bottom = -184
		_i2s_prompt_label.add_theme_color_override("font_outline_color", Color.BLACK)
		_i2s_prompt_label.add_theme_constant_override("outline_size", 4)
	_grove.bind(runtime.earth_soil)
	if not runtime.earth_soil.surface_changed.is_connected(_surface_changed):
		runtime.earth_soil.surface_changed.connect(_surface_changed)
	_surface_changed(runtime.earth_soil.map.relief)
	_sync_chests(runtime.get_item_graph_snapshot())
	if OS.get_environment("DWS_EARTH_WORKSHOP")=="1":
		if _workshop==null:
			_workshop = preload("res://scripts/construction/workshop/client.gd").new()
			_range.add_child(_workshop)
			_workshop.editor_changed.connect(_workshop_focus)
		_workshop.model.surfaces.bind(_buildings)
		_workshop.bind(runtime)
	Buildings.Movement.earth_floor = runtime.earth_soil
	if char1_avatar_presentation != null:
		char1_avatar_presentation.range_clearance = _range_eye
	Buildings.Movement.moon_floor = runtime.moon_soil
	# Allocate clipmap, textures and the static hill during attachment, never
	# in the middle of a flight or on the first frame of a teleport.
	if _moon_view == null:
		_moon_view = MoonView.new()
		_moon_view.hide()
		add_child(_moon_view)
		_moon_view.setup(runtime)
		_moon_view.celestial_lighting_env = celestial_lighting_env
		_moon_view.celestial_system = celestial_system
		_render_distance = RenderDistance.new()
		add_child(_render_distance)
		_render_distance.distance_changed.connect(_grove.set_distance)
		_render_distance.bind(self, [earth_world, celestial_system, atmosphere_manager,
			_grove, _dig_view, _moon_view.surface, _moon_view.mesh])
	runtime.hill.root = _range
	runtime.hill._sync()
	if not runtime.earth_soil.rebuilt.is_connected(_dig_view.update_tiles):
		runtime.earth_soil.rebuilt.connect(_dig_view.update_tiles)
		runtime.earth_dig_event.connect(_on_dig_event)
		_dig_view.update_tiles(runtime.earth_soil.tiles)
	if OS.get_environment("DWS_EARTH_KART")=="1":
		if _kart_view==null:
			if OS.get_environment("DWS_DUEL")=="1":
				_kart_view = preload("res://scripts/research/vehicles/earth_fleet_view.gd").new()
			else:
				_kart_view = preload("res://scripts/research/vehicles/earth_kart_client.gd").new()
			_range.add_child(_kart_view)
			_kart_view.start(self,runtime)
		else:
			_kart_view.bind(runtime)
	if not runtime.earth_house_frame.is_connected(_buildings.receive):
		var loose := preload("res://scripts/world/earth/earth_loose_view.gd").new()
		_range.add_child(loose)
		_range_hud.cube_view = loose
		runtime.loose_frame.connect(loose.receive)
		runtime.load_result.connect(_on_load_result)
		runtime.fragment_frame.connect(loose.fragments)
		runtime.earth_house_frame.connect(_buildings.receive)
		runtime.earth_swing.connect(_on_earth_swing)
		for change in runtime.pending_timber:
			_receive_wood(change)
		runtime.pending_timber.clear()
		runtime.earth_probe_event.connect(_on_probe)
		runtime.earth_reset_result.connect(_on_reset)
		runtime.earth_teleport_result.connect(_on_teleport)
	for packet in runtime.earth_frames.values():
		_buildings.receive(packet)
	if _user1_journey_overlay != null:
		_user1_journey_overlay.hide()
	_refresh_ux0_product_hud()
	return result


func _create_m3_remote_player_presenter():
	# CHAR2 only changes which visual gets created by Earth. The wrapper retains
	# the exact accepted NX5 interpolation, snapshot and floating-origin logic.
	var presenter = EarthNetworkAvatarPresenterScript.new()
	presenter.set_visual_character_id(
		String(runtime_world_definition.get("options", {}).get(
			"avatar_character_id", "character/quaternius/regular"
		))
	)
	return presenter


func _create_m3_remote_player_presenter_for(logical_id: String):
	if _r3c2_visual_prewarm_enabled:
		var retained = _r3c2_retained_remote_presenters.get(logical_id)
		if retained != null and is_instance_valid(retained):
			_r3c2_retained_remote_presenters.erase(logical_id)
			retained.process_mode = Node.PROCESS_MODE_INHERIT
			retained.set_process(true)
			retained.visible = true
			_r3c2_visual_reuses += 1
			return retained
		if _r3c2_prewarmed_remote_presenter != null and is_instance_valid(_r3c2_prewarmed_remote_presenter):
			var warmed = _r3c2_prewarmed_remote_presenter
			_r3c2_prewarmed_remote_presenter = null
			warmed.process_mode = Node.PROCESS_MODE_INHERIT
			warmed.set_process(true)
			warmed.visible = true
			_r3c2_visual_reuses += 1
			return warmed
	return _create_m3_remote_player_presenter()


func _retire_m3_remote_player_presenter(logical_id: String, presenter) -> void:
	if not _r3c2_visual_prewarm_enabled:
		super._retire_m3_remote_player_presenter(logical_id, presenter)
		return
	if _r3c2_retained_remote_presenters.has(logical_id):
		var old = _r3c2_retained_remote_presenters[logical_id]
		if old != null and old != presenter and is_instance_valid(old):
			old.queue_free()
	if _r3c2_retained_remote_presenters.size() >= R3C2_MAX_RETAINED_REMOTE_VISUALS:
		var ids: Array = _r3c2_retained_remote_presenters.keys()
		ids.sort()
		var victim_id := String(ids[0])
		var victim = _r3c2_retained_remote_presenters[victim_id]
		if victim != null and is_instance_valid(victim):
			victim.queue_free()
		_r3c2_retained_remote_presenters.erase(victim_id)
	# Hide a derived render subtree instead of unloading Quaternius rig and
	# reloading its GLTF at the next network reconnect (the 3s baseline stall).
	presenter.visible = false
	presenter.set_process(false)
	presenter.process_mode = Node.PROCESS_MODE_DISABLED
	_r3c2_retained_remote_presenters[logical_id] = presenter


func set_char1_camera_third_person(enabled: bool) -> Dictionary:
	if earth_explorer == null or earth_explorer.get_camera() == null:
		return {"success": false, "error_code": "CHAR2_CAMERA_NOT_READY"}
	_char1_third_person = enabled
	if _char1_third_person_camera != null:
		_char1_third_person_camera.current = enabled
	earth_explorer.get_camera().current = not enabled
	if char1_avatar_presentation != null:
		char1_avatar_presentation.set_first_person_mode(not enabled)
	_char1_camera_toggles += 1
	return {"success": true, "view": "THIRD_PERSON" if enabled else "FIRST_PERSON"}


func _workshop_focus(opened: bool) -> void:
	if opened:
		_submit_mvp_neutral_input()
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		_sync_mvp_input_ownership()


func _apply_m3_network_input(delta: float) -> void:
	if _workshop!=null and _workshop.board.visible:
		return
	super._apply_m3_network_input(delta)


func _input(event: InputEvent) -> void:
	if _workshop!=null and _m3_attached and local_input_enabled and not _mvp_spectator_enabled and not _mvp_inventory_visible:
		if (get("developer_console")==null or not get("developer_console").is_open()) and _workshop.input(event):
			get_viewport().set_input_as_handled()
			return
	if _buildings != null and _m3_attached and local_input_enabled and not _mvp_spectator_enabled and not _mvp_inventory_visible and not _live2_build_mode:
		if _kart_view!=null and _kart_view.mine and (event is InputEventMouseButton or event is InputEventMouseMotion):
			get_viewport().set_input_as_handled()
			return
		if _kart_view!=null and (get("developer_console")==null or not get("developer_console").is_open()) and _kart_view.key(event):
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey and event.pressed and not event.echo and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not _on_moon():
			var actions := {KEY_H:"gather",KEY_U:"wall"}
			if (event.keycode == KEY_E or event.physical_keycode == KEY_E) and _resolve_i2s_focus_target() == null:
				actions[KEY_E] = "gather"
			if _axe:
				actions[KEY_N] = "saw"
			var action: String = actions.get(event.physical_keycode,actions.get(event.keycode,""))
			if not action.is_empty():
				m3_multiplayer_client_runtime.earth_strike(_body_pose.pitch,action,_sight_mm())
				get_viewport().set_input_as_handled()
				return
		if _probe_input(event):
			get_viewport().set_input_as_handled()
			return
	if _flight == null or not local_input_enabled or not _mvp_spectator_enabled:
		return
	if event is InputEventKey and event.pressed and not event.echo and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event.keycode == KEY_F4 and not _orbit.space and not _seeing_moon() and _is_operator():
			_command_surface(["next"])
			get_viewport().set_input_as_handled()
			return
		if event.physical_keycode in [KEY_W,KEY_A,KEY_S,KEY_D,KEY_Q,KEY_E,KEY_SPACE,KEY_CTRL]:
			_cruising = false
	if event is InputEventMouseButton and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			if event.pressed:
				var amount := absf(event.factor) if event.factor != 0.0 else 1.0
				_cruising = false
				_flight.adjust_speed(amount if event.button_index == MOUSE_BUTTON_WHEEL_UP else -amount)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if not _cruising:
			_flight.turn(event.relative/_zoom)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("level_horizon"):
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if _flight != null and _mvp_spectator_enabled:
		if event is InputEventKey and event.keycode not in [KEY_ESCAPE, KEY_F1, KEY_F2, KEY_F3, KEY_F6]:
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			get_viewport().set_input_as_handled()
		return
	if (runtime_role == "game-client" and local_input_enabled and not _mvp_inventory_visible
			and not _mvp_spectator_enabled and event is InputEventKey and event.pressed and not event.echo):
		var actions := {KEY_C: "crouch", KEY_Z: "left", KEY_X: "right", KEY_L: "draw"}
		var key: int = event.physical_keycode if event.physical_keycode else event.keycode
		if _m3_attached and key in [KEY_J,KEY_K] and not _live2_build_mode and (_on_moon() or _carry_for(m3_multiplayer_client_runtime.get_local_player_id()).grip == "shovel"):
			m3_multiplayer_client_runtime.earth_strike(_body_pose.pitch,"fill" if key == KEY_J else "ram")
			get_viewport().set_input_as_handled()
			return
		if not _carry_items.is_empty() and key in [KEY_T, KEY_Y]:
			_command_grip(["throw" if key == KEY_T else "give"])
			get_viewport().set_input_as_handled()
			return
		if actions.has(key):
			_command_pose([actions[key]])
			get_viewport().set_input_as_handled()
			return
	# V/F7 are presentation-only camera toggles. All gameplay inputs continue
	# through the existing client prediction -> server movement path.
	if (
		runtime_role == "game-client"
		and event is InputEventKey
		and event.pressed
		and not event.echo
		and event.keycode in [KEY_V, KEY_F7]
	):
		set_char1_camera_third_person(not _char1_third_person)
		get_viewport().set_input_as_handled()


func _on_moon() -> bool:
	return MoonSite.contains(_m3_local_planar_position.x)


func _seeing_moon() -> bool:
	return _camera_moon if _mvp_spectator_enabled else _on_moon()


func _moon_datum() -> float:
	return m3_multiplayer_client_runtime.moon_soil.map.datum


func _set_zoom(factor: float) -> void:
	_zoom = factor
	_flight.fov = rad_to_deg(2.*atan(tan(deg_to_rad(_base_fov)*.5)/factor))


func _refresh_orbit() -> void:
	if celestial_lighting_env != null and _range != null and _moon_view != null:
		_orbit.update(celestial_lighting_env, _range.anchor, _moon_datum())


func _flight_frame_root() -> Transform3D:
	return _orbit.frame(_camera_moon, _lunar_anchor())


func _flight_target() -> Vector3:
	if _orbit.destination == "sun":
		return _solar_arrival
	return _orbit.moon_chart * MOON_ARRIVAL


func _aim_body(id: String, launch: bool) -> void:
	_refresh_orbit()
	_orbit.destination = id
	_solar_arrival = _orbit.solar_target(_flight_frame_root() * _flight.position)
	var target := _flight_frame_root().affine_inverse() * _flight_target()
	_face_course(target - _flight.position)
	_cruising = launch
	_cruise_speed = 0.
	if launch:
		_set_zoom(1.)


func _face_course(offset: Vector3) -> void:
	if offset.length_squared() < .000001:
		return
	var dir := offset.normalized()
	var up := _flight.basis.y
	if absf(up.dot(dir)) > .995:
		up = _flight.basis.x
	_flight.basis = Basis.looking_at(dir, up)


func _advance_cruise(delta: float) -> void:
	var frame := _flight_frame_root()
	var eye := frame * _flight.position
	var target := _flight_target()
	var solar := _orbit.destination == "sun"
	var dt := minf(delta, .1)
	var remaining := target - eye
	var distance := remaining.length()
	var course := remaining
	if _camera_moon and not solar:
		# On approach from the far side, round the limb before descending.
		var local := _orbit.moon_chart.affine_inverse() * eye
		var radial := local + Vector3.UP * _moon_datum()
		if (local.y < 100000. and Vector2(local.x, local.z).length() > 100000.) or local.y < -100000.:
			var tangent := Vector3.UP.slide(radial.normalized())
			if tangent.length_squared() < .0001:
				tangent = Vector3.RIGHT
			course = _orbit.moon_chart.basis * (tangent.normalized() + radial.normalized()*.2).normalized() * minf(distance, 500000.)
	# Climb clear of the departure globe before turning towards an occulted target.
	if not _orbit.space and (not _camera_moon or solar):
		var center: Vector3 = _orbit.frames.moon.origin if _camera_moon else _orbit.frames.earth.origin
		var up := center.direction_to(eye)
		if up.dot(course.normalized()) < .3:
			course = (course.normalized().slide(up) + up).normalized() * distance
	elif _orbit.space and eye.distance_to(_orbit.frames.earth.origin) < 24000000.:
		var offset: Vector3 = eye - _orbit.frames.earth.origin
		var direction := course.normalized()
		if offset.dot(direction) < 0. and offset.cross(direction).length() < 8500000.:
			var side := direction.slide(offset.normalized())
			if side.length_squared() < .0001:
				side = offset.normalized().cross(Vector3.UP if absf(offset.normalized().y) < .9 else Vector3.RIGHT)
			course = side.normalized() * distance
	if not solar and _orbit.space and _orbit.clip_sun(eye, target) != target:
		var outward: Vector3 = _orbit.frames.sun.origin.direction_to(eye)
		var tangent := remaining.normalized().slide(outward)
		if tangent.length_squared() < .0001:
			tangent = outward.cross(Vector3.RIGHT if absf(outward.x) < .9 else Vector3.UP)
		course = tangent.normalized() * distance
	var limit := FreeCamera.CRUISE_LIMIT
	if solar or distance > 1.e9 or (_orbit.solar_frame and _orbit.space):
		limit = FreeCamera.MAX_SPEED * .12 if _orbit.space else FreeCamera.CRUISE_LIMIT
	elif _orbit.space and simulation_clock != null:
		# At high time scales the orbital target can outrun normal cruise.
		limit = minf(FreeCamera.MAX_SPEED, maxf(limit, simulation_clock.time_scale * 1800.))
	var accel := 3.e9 if limit > FreeCamera.CRUISE_LIMIT else 2.e6
	_cruise_speed = minf(minf(_cruise_speed + dt * accel, limit), maxf(2., distance * (1.8 if solar else 1.2)))
	if _orbit.space and not solar and distance < 1.e9 and simulation_clock != null:
		_cruise_speed = maxf(_cruise_speed, minf(limit, simulation_clock.time_scale * 1500.))
	var stride := course.limit_length(_cruise_speed * dt)
	# Small course changes track a moving destination without touching the player.
	var local_course := frame.basis.transposed() * course
	_face_course(local_course)
	var next := eye + stride
	var clipped := _orbit.clip_sun(eye, next)
	if clipped != next:
		_cruising = false
		_cruise_speed = 0.
	_flight.position += frame.basis.transposed() * (clipped - eye)
	_cross_space()
	if _camera_moon and not solar and distance < 85.:
		var pitch := lerpf(-.22, -PI*.5, smoothstep(3.,85.,distance))
		_flight.basis = _lunar_anchor().basis.transposed() * Basis(Vector3.RIGHT,pitch)
	if distance <= _cruise_speed * dt:
		_cruising = false
		_cruise_speed = 0.
		if solar:
			_face_course(_orbit.frames.sun.origin - target)


func _moon_vector(camera: Camera3D) -> Vector3:
	if _seeing_moon():
		return _moon_view.to_global(m3_multiplayer_client_runtime.moon_soil.map.center)-camera.global_position
	var frame := _flight_frame_root() if camera == _flight else _orbit.earth_chart
	var eye := _flight.position if camera == _flight else _range.to_local(camera.global_position)
	return frame.affine_inverse() * _orbit.frames.moon.origin - eye


func _moon_distance(camera: Camera3D) -> float:
	var chart = m3_multiplayer_client_runtime.moon_soil.map
	if _seeing_moon():
		return chart.distance(_lunar_anchor()*_flight.position if camera == _flight else _moon_view.to_local(camera.global_position))
	var frame := _flight_frame_root() if camera == _flight else _orbit.earth_chart
	var eye := _flight.position if camera == _flight else _range.to_local(camera.global_position)
	return chart.distance(_orbit.moon_chart.affine_inverse() * (frame * eye))


func _cross_space() -> void:
	if not _mvp_spectator_enabled or _flight == null or _orbit.frames.is_empty():
		return
	_camera_moon = _orbit.transfer(_flight, _camera_moon, _lunar_anchor(), _cruising and _orbit.destination == "sun")
	if not _orbit.space and not _camera_moon:
		_flight._update_clearance()


func _manual_flight(delta: float, move := Vector3.ZERO) -> void:
	var frame := _flight_frame_root()
	var start := frame * _flight.position
	if delta > 0.:
		_flight.fly(delta)
	else:
		_flight.travel(move)
	var end := frame * _flight.position
	var clipped := _orbit.clip_sun(start, end)
	if clipped != end:
		_flight.position = frame.affine_inverse() * clipped
	_cross_space()


func _update_i2s_projection() -> void:
	var lunar := _mvp_free_camera and _seeing_moon()
	if lunar and _moon_view != null:
		# Wait for this frame's lunar floating origin in _project_body.
		return
	if _i2s_spatial_projector != null:
		_i2s_spatial_projector.lunar = lunar
	super._update_i2s_projection()


func _resolve_i2s_focus_target():
	# The aim-cone fallback can select a target even without a physics hit.
	if _mvp_free_camera and _mvp_spectator_enabled:
		return null
	return super._resolve_i2s_focus_target()


var _remote_earth_view := false


func _view_render_origin(player_origin: Vector3) -> Vector3:
	_remote_earth_view = false
	if _mvp_spectator_enabled and _flight != null and not _camera_moon and not _orbit.space:
		var eye: Vector3 = _range.anchor * _flight.position
		if player_origin.distance_squared_to(eye) > 512. * 512.:
			# Move the entire range and the item projector together. Keep the
			# logical body in player coordinates for the HUD and teleport.
			_remote_earth_view = true
			return eye
	return player_origin


func _project_body(delta: float) -> void:
	var lunar := _seeing_moon()
	if _orbit.space and _mvp_spectator_enabled:
		if _terrain_mask == 0:
			_terrain_mask = _flight.cull_mask
		_flight.cull_mask = 0
		_flight_frame.position = -_flight.position
		earth_world.set_process(false)
		_orbit.render(_flight, delta)
		var eye := _orbit.space_frame() * _flight.position
		_flight.clearance_m = minf(_orbit.solar.altitude_m, minf(
			eye.distance_to(_orbit.frames.earth.origin) - float(_orbit.radii.earth),
			eye.distance_to(_orbit.frames.moon.origin) - float(_orbit.radii.moon)))
		return
	if _terrain_mask != 0:
		_flight.cull_mask = _terrain_mask
		_terrain_mask = 0
		_flight.environment = null
	_range.visible = not lunar
	earth_world._surface.visible = not lunar
	if atmosphere_manager != null:
		for layer in atmosphere_manager.atmospheres.values():
			layer.visible = not lunar
	earth_world.set_process(not lunar)
	if _moon_view != null:
		_moon_view.visible = lunar
		if is_instance_valid(_admin_view) and _admin_view.lunar != lunar:
			_admin_view.switch_body(_moon_view if lunar else _range,lunar)
	# Keep the spectator camera and the nearby terrain close to the same
	# render origin. Logical flight coordinates and teleport targets remain
	# body-fixed doubles. This also preserves sub-metre precision in GLES.
	# On a vertical approach the landing site is already at the origin.
	# Do not toggle the avatar and all its shadow casters mid-descent.
	var range_origin := _range.to_local(Vector3.ZERO)
	var remote_lunar := _mvp_spectator_enabled and lunar and _flight.position.distance_squared_to(range_origin) > 512. * 512.
	var remote_flight := remote_lunar or _remote_earth_view
	# The parent range can itself be millions of metres from the eye.
	_flight_frame.position = range_origin - _flight.position if remote_lunar else Vector3.ZERO
	for peer in _m3_remote_presenters.values():
		if is_instance_valid(peer):
			peer.visible = not remote_lunar and MoonSite.contains(peer._presented_planar_position.x) == lunar
	if _mvp_spectator_enabled:
		char1_avatar_presentation.visible = not remote_flight and _on_moon() == lunar
	var camera := get_viewport().get_camera_3d()
	if lunar and camera != null:
		_moon_view.global_transform = _flight_frame.global_transform * _lunar_anchor().affine_inverse()
		if _i2s_spatial_projector != null and is_instance_valid(_i2s_world_runtime):
			_i2s_spatial_projector.lunar = true
			_i2s_spatial_projector.moon_transform = _moon_view.global_transform
			super._update_i2s_projection()
		var altitude := _moon_view.render(camera,delta)
		if camera == _flight:
			_flight.clearance_m = altitude
			_flight.near = clampf(.1 + altitude*.008,.1,24000.)


func _process(delta: float) -> void:
	if _frame_start and _intervals.size() < 36000:
		var now := Time.get_ticks_usec()
		if now-_frame_start > _peak_interval:
			_peak_interval = now-_frame_start
			_peak_altitude = _rendered_altitude
		_intervals.append(now-_frame_start)
		_frame_start = now
	if _mvp_spectator_enabled:
		_refresh_orbit()
	if _cruising and _mvp_spectator_enabled:
		_advance_cruise(delta)
	elif _flight != null and _mvp_spectator_enabled and local_input_enabled and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_manual_flight(delta)
	super._process(delta)
	if simulation_clock != null and not _clock_signal_connected:
		if not simulation_clock.time_changed.is_connected(_on_celestial_clock_edited):
			simulation_clock.time_changed.connect(_on_celestial_clock_edited)
		_clock_signal_connected = true
	if _range != null:
		# environment_seconds is a derived readout of SimulationClock (elapsed
		# simulated seconds since clock start), never an independent wall clock.
		if earth_world != null and simulation_clock != null:
			var elapsed_s: float = simulation_clock.get_time_seconds() - _celestial_clock_start_s()
			earth_world.environment_seconds = elapsed_s
			if _moon_view != null:
				_moon_view.environment_seconds = elapsed_s
		_range.project(earth_world)
		_project_body(delta)
		# Sample the interval against the previous rendered view, never the
		# provisional Earth height written between frames by a camera command.
		if _flight != null:
			_rendered_altitude = _flight.clearance_m
		if is_instance_valid(_mvp_inventory_shell):
			_mvp_inventory_shell.visible = not _mvp_spectator_enabled
		_range_hud.visible = not _mvp_inventory_visible
		if _workshop!=null:
			_workshop.refresh(get_viewport().get_camera_3d(),_m3_attached and not _mvp_spectator_enabled and not _mvp_inventory_visible)
			if _workshop.overlay.visible:
				_range_hud.hide()
				if is_instance_valid(_mvp_inventory_shell):
					_mvp_inventory_shell.hide()
		if _m3_attached:
			if not _mvp_spectator_enabled and not _on_moon() and (_kart_view==null or not _kart_view.mine):
				var eye := _range.to_local(earth_explorer.global_position)
				var velocity: Dictionary = _mvp_latest_local_record.get("velocity",{})
				_range_hud.walk.sample(Time.get_ticks_msec(),delta,Vector2(eye.x,eye.z),
					_m3_local_planar_position,Vector2(velocity.get("x",0.),velocity.get("z",0.)))
			else:
				_range_hud.walk.reset()
			_range_hud.sample_performance(m3_multiplayer_client_runtime)
			if m3_multiplayer_client_runtime.earth_soil != null:
				_range.station.apply_damage(m3_multiplayer_client_runtime.earth_soil.fixture_damage)
	_refresh_playtest_peer_hint()
	if (
		char1_avatar_presentation == null
		or not is_instance_valid(char1_avatar_presentation)
	):
		return
	if not _m3_attached:
		char1_avatar_presentation.apply_explorer_motion()
	_update_body_pose()
	if _range != null:
		_update_step_view(_mvp_local_vertical_offset_m, delta)
	char1_avatar_presentation.refresh_projection()
	if _buildings != null and _m3_attached:
		_update_picks()


func _external_pick(presenter: Node3D) -> Pickaxe:
	var pick: Pickaxe = presenter.get_node_or_null("EarthPickaxe")
	if pick == null:
		pick = Pickaxe.new()
		pick.name = "EarthPickaxe"
		presenter.add_child(pick)
		pick.setup(false)
	return pick


const Reset = preload("res://scripts/world/earth/earth_reset.gd")


func _valid_coordinates(args: Array[String]) -> bool:
	for i in range(1,args.size()):
		if not args[i].is_valid_float() or not is_finite(args[i].to_float()):
			return false
	return absf(args[1].to_float()) <= 90. and absf(args[2].to_float()) <= 180.


func _command_teleport(args: Array[String]) -> Dictionary:
	var body := "moon" if _seeing_moon() else "earth"
	var feet: Vector3
	if args.is_empty():
		if _orbit.space:
			return {"success":false, "output":"Перенос персонажа доступен только у поверхности Земли или Луны."}
		if not _mvp_spectator_enabled or _flight == null or get_viewport().get_camera_3d() != _flight:
			return {"success":false,"error_code":"TP_SPECTATOR_REQUIRED","output":"Включите F3 или введите tp moon / tp earth."}
		feet = _lunar_anchor()*_flight.position if _camera_moon else _flight.position
	elif args == ["forest"]:
		body = "earth"
		var trees := {}
		_logging_view.builder._cluster(Vector2i(4,-12),Grove.SIMPLE,trees)
		feet = trees[Grove.STAND][0].pose.origin + Vector3(0,0.12,2.65)
	elif args == ["earth"]:
		body = "earth"
		feet = MoonView.Hill.SPAWN
	elif args == ["moon"]:
		body = "moon"
		feet = MoonSite.PAD
	elif args.size() == 3 and args[0] == "moon" and _valid_coordinates(args) and _m3_attached:
		body = "moon"
		feet = m3_multiplayer_client_runtime.moon_soil.map.geographic(args[1].to_float(),args[2].to_float(),1.25).origin
	elif args.size() == 2 and args[0] == "moon" and args[1] in ["1","2","3","4","5","6"]:
		body = "moon"
		feet = Vector3(MoonView.Hill.CENTERS[int(args[1])-1],.04,-13.5)
	else:
		return {"success":false,"error_code":"TP_USAGE","output":"tp | tp moon [1–6] | tp moon <lat> <lon> | tp earth"}
	if not _m3_attached or not m3_multiplayer_client_runtime.request_earth_teleport(feet,body):
		return {"success":false, "error_code":"TP_UNAVAILABLE", "output":"Ожидайте ответа или проверьте подключение к серверу."}
	return {"success":true, "output":"Точка телепортации отправлена на сервер."}


func _on_teleport(packet: Dictionary) -> void:
	if packet.has("position") and not packet.has("error"):
		_pick_due = 0
		_set_mvp_spectator_enabled(false)
	elif _range_hud != null:
		_dig_feedback = "Перенос отклонён · " + str(packet.get("error",""))
		_dig_feedback_ms = Time.get_ticks_msec()
		_range_hud.teleport_refused(packet.get("error", ""))


func _command_load(args: Array[String]) -> Dictionary:
	if args.size()!=1 or args[0] not in ["drop","throw","clear"]:
		return {"success":false,"output":"cassette drop | throw | clear"}
	if not _m3_attached or _on_moon() or not _is_operator() or not m3_multiplayer_client_runtime.request_load(args[0],_body_pose.pitch):
		return {"success":false,"error_code":"CASSETTE_DENIED","output":"Нужен игрок A в региональном режиме на Земле."}
	return {"success":true,"output":"Запрос отправлен. Счётчики блоков на панели FPS."}


func _on_load_result(packet: Dictionary) -> void:
	print("[earth-load] ",JSON.stringify(packet))
	match packet.error:
		"BUSY": _probe_notice = "Подождите 0,7 с между партиями."
		"OUT_OF_RANGE": _probe_notice = "Вернитесь на испытательную площадку для запуска блоков."
		"LIMIT": _probe_notice = "Лимит блоков. Alt+3 для очистки."
		"":
			var action := "Очистка принята" if packet.scope=="clear" else "Принят бросок 192 блоков"
			if packet.scope=="drop":
				action = "Принят сброс 192 блоков с высоты 10 м"
			_probe_notice = "Сервер %s · %s" % [packet.region,action]
		_: _probe_notice = "Сервер ещё не готов. Повторите запуск."
	_probe_until = Time.get_ticks_msec()+2100


func _command_fps(args: Array[String]) -> Dictionary:
	if _range_hud==null or not _m3_attached:
		return {"success":false,"error_code":"EARTH_HUD_NOT_READY","output":"Нет подключения к серверу."}
	var mode := "toggle" if args.is_empty() else args[0].to_lower()
	var result := _range_hud.meter_command(mode if args.size()<=1 else "",m3_multiplayer_client_runtime)
	if mode=="status" and result.success and is_instance_valid(_i2s_world_runtime):
		# Measure station anchors in range metres, independent of camera travel.
		var chests := {}
		for id in _i2s_world_runtime.get_presentation_item_ids():
			var target = _i2s_world_runtime.get_presentation(id)
			if target.canonical_definition_id==RangeStation.DEFINITION:
				var at: Vector3 = _range.to_local(target.global_position)
				chests[id] = {"at":[at.x,at.y,at.z],"interpolated":target.is_physics_interpolated()}
		result.details.client["chests"] = chests
		result.output = JSON.stringify(result.details)
	return result


const Relief = preload("res://scripts/world/earth/earth_relief.gd")


func _surface_changed(profile: Relief) -> void:
	earth_world.set_relief(profile)
	_logging_view.builder._map.relief = profile
	if _mvp_spectator_enabled and not _camera_moon:
		_flight._update_clearance()
		if _flight.clearance_m < 2.:
			_flight.position += (_flight.position - EarthChart.CENTER).normalized() * (2. - _flight.clearance_m)
			_flight._update_clearance()


func _command_surface(args: Array[String]) -> Dictionary:
	if not _m3_attached or _seeing_moon() or _on_moon():
		return {"success":false, "error_code":"EARTH_REQUIRED", "output":"Вернитесь на Землю."}
	var client = m3_multiplayer_client_runtime
	var profile: Relief = client.earth_soil.map.relief
	if args.is_empty():
		var info: Dictionary = earth_world.surface_info
		return {"success":true, "details":info, "output":info.get("label","") + "\n" + Relief.HELP}
	if not _is_operator():
		return {"success":false, "error_code":"SURFACE_DENIED", "output":"Смена доступна игроку A."}
	var name: String = args[1] if args.size() == 2 else Relief.MODES[profile.mode]
	var value := args[0]
	if args == ["next"]:
		value = str((profile.number + 1) % 2147483648)
		if profile.mode == 0:
			name = "drain"
	var key := name + " " + value
	if args.size() > 2 or not Relief.valid(key):
		return {"success":false, "error_code":"SURFACE_USAGE", "output":Relief.HELP}
	if not client.request_earth_reset("surface " + key):
		return {"success":false, "error_code":"SURFACE_SEND_FAILED", "output":"Нет связи с сервером."}
	return {"success":true, "output":"Запрошен профиль " + key}


func _command_reset(args: Array[String]) -> Dictionary:
	if args.is_empty() or args == ["help"]:
		return {"success":true,"output":Reset.HELP}
	var scope := " ".join(args).to_lower()
	if scope not in Reset.SCOPES:
		return {"success":false,"error_code":"RESET_BAD_SCOPE","output":Reset.HELP}
	if not _m3_attached:
		return {"success":false,"error_code":"NOT_ATTACHED","output":"Нет подключения к серверу."}
	if _seeing_moon() != _on_moon():
		return _spectator_blocked()
	if not _is_operator():
		return {"success":false,"error_code":"RESET_DENIED","output":"Сброс доступен только игроку A."}
	if not m3_multiplayer_client_runtime.request_earth_reset(scope):
		return {"success":false,"error_code":"RESET_SEND_FAILED","output":"Не удалось отправить запрос."}
	return {"success":true,"output":"Запрос отправлен на сервер."}


func _on_reset(packet: Dictionary) -> void:
	if Reset.is_surface(packet.get("scope","")) or packet.get("error","") in ["SURFACE_BUSY","PAD_EDITED"]:
		_probe_notice = Reset.describe(packet)
		_probe_until = Time.get_ticks_msec()+3500
		if _mvp_spectator_enabled:
			_range_hud.surface_notice(_probe_notice)
		return
	if not packet.has("error") and not String(packet.scope).begins_with("hill"):
		if packet.scope != "buildings":
			_dig_feedback = ""
		_last_swing.clear()
		for shot in _rounds.flying.values():
			shot.ball.queue_free()
		_rounds.flying.clear()
	_probe_notice = Reset.describe(packet)
	_probe_until = Time.get_ticks_msec()+3500


func _is_operator() -> bool:
	return m3_multiplayer_client_runtime.get_local_player_id() == Probe.ADMIN and OS.get_environment(Probe.KEY).length() == 64


func _probe_input(event: InputEvent) -> bool:
	if _on_moon():
		return false
	var client = m3_multiplayer_client_runtime
	if event is InputEventKey and event.pressed and not event.echo and event.alt_pressed and event.keycode in [KEY_1,KEY_2,KEY_3]:
		var mode: String = ["drop","throw","clear"][event.keycode-KEY_1]
		var args: Array[String] = [mode]
		_probe_notice = _command_load(args).output
		_probe_until = Time.get_ticks_msec()+1800
		return true
	if event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_F4 or event.physical_keycode == KEY_F4):
		if not _is_operator():
			_probe_notice = "Проверочный пистолет доступен администратору"
			_probe_until = Time.get_ticks_msec()+1800
			return true
		if not _carry_for(Probe.ADMIN).grip.is_empty():
			_probe_notice = "Сначала освободите руки"
			_probe_until = Time.get_ticks_msec()+1800
			return true
		_pick_due = 0
		client.earth_probe(0.0,-1 if client.probe_mode >= 0 else _probe_setting,false)
		return true
	if not _is_operator() or client.probe_mode < 0:
		return false
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		if event.pressed:
			_probe_setting = posmod(_probe_setting+(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1),Probe.TestRange.WEIGHT.size())
			client.earth_probe(0.0,_probe_setting,false)
		return true
	if event is InputEventKey and event.pressed and event.keycode >= KEY_0 and event.keycode <= KEY_9:
		client.earth_probe(0.0,-1,false)
	return false


func _external_probe(presenter: Node3D) -> Pistol:
	var gun: Pistol = presenter.get_node_or_null("EarthProbe")
	if gun == null:
		gun = Pistol.new()
		gun.name = "EarthProbe"
		gun.hide()
		presenter.add_child(gun)
		gun.setup(false)
	return gun


func _on_probe(packet: Dictionary) -> void:
	if packet.kind == "mode":
		return
	var gun = _first_probe
	if _is_operator():
		if _char1_third_person:
			gun = _external_probe(char1_avatar_presentation)
		if packet.kind == "impact":
			var labels := {"rock":"Глыба","chest":"Сундук","table":"Стол","sign":"Табличка","post":"Столбик","tape":"Лента",
				"item":"Предмет","soil":"Грунт","miss":"Мимо","debris":"Обломок"}
			var target := str(labels.get(packet.target,""))
			if packet.target == "house":
				target = Buildings.TITLES[int(packet.site)]
			if packet.target == "item" and str(packet.get("object_id","")).begins_with("item/grip/"):
				target = Grips.PROFILES.get(packet.object_id.get_slice("/",2),{}).get("title",target)
			_probe_notice = "%s    ·    %d Дж" % [target,packet.joules]
			_probe_until = Time.get_ticks_msec()+1400
	elif is_instance_valid(_m3_remote_presenters.get(Probe.ADMIN)):
		gun = _external_probe(_m3_remote_presenters[Probe.ADMIN])
	_rounds.receive(packet,gun)


# Absorb short changes of support at the eye only. Keep the body and
# collision at the simulated position and the reported sight within bounds.
func _update_step_view(height: float, delta: float) -> void:
	var rise := height - _last_step_height
	_last_step_height = height
	var vy := float(_mvp_latest_local_record.get("velocity", {}).get("y", 0.0))
	if not is_finite(rise) or absf(rise) > 0.55 or _mvp_spectator_enabled:
		_step_offset = 0
	elif is_zero_approx(vy):
		_step_offset -= rise
	_step_offset = clampf(_step_offset * exp(-16.0 * delta), -0.48, 0.05)


# Render batches (brickwork, tower fragments and voxel surfaces) need
# not own a PhysicsBody on the client. Sweep against their shared data too.
func _range_eye(origin: Vector3, desired: Vector3, radius: float) -> Vector3:
	var soil = Buildings.Movement.earth_floor
	if _on_moon() or soil == null or not is_instance_valid(_range):
		return desired
	var start := _range.to_local(origin)
	var end := _range.to_local(desired)
	var up: Vector3 = (start - soil.map.CENTER).normalized()
	end += up * maxf(_step_offset, -0.64 - (end - start).dot(up))
	var solids := Buildings.Movement.nearby_solids(AABB(start, Vector3.ZERO).expand(end).grow(radius))
	solids.append_array(soil.item_obstacles)
	for box in solids:
		var padding := Vector3.ONE * (radius + 0.004) - Vector3(0.25, 0, 0.25)
		var wall := AABB(box.position - padding, box.size + 2 * padding)
		if wall.has_point(start):
			return origin
		var hit = wall.intersects_segment(start, end)
		if hit != null:
			end = hit
	if soil.near(start):
		var length := start.distance_to(end)
		var axis := start.direction_to(end)
		var travel := 0.0
		while travel < length:
			var clearance: float = soil.distance(start + axis * travel) - radius
			if clearance < 0.002:
				end = start + axis * travel
				break
			travel += minf(0.04, clearance * 0.5)
	return _range.to_global(end)


func _sight_mm() -> Array:
	if _char1_third_person or char1_avatar_presentation == null:
		return []
	var up: Vector3 = char1_avatar_presentation.global_basis.y
	var right: Vector3 = earth_explorer.global_basis.x
	var frame := Basis(right,up,right.cross(up)).orthonormalized()
	var offset: Vector3 = earth_explorer.get_camera().global_position - char1_avatar_presentation.global_position
	var mm := (frame.transposed() * offset * 1000).round()
	return [int(mm.x),int(mm.y),int(mm.z)]


func _update_picks() -> void:
	var client = m3_multiplayer_client_runtime
	var driving: bool = _kart_view!=null and _kart_view.mine
	var drawn: bool = not driving and not _on_moon() and client.probe_mode >= 0 and _is_operator()
	var free: bool = not driving and not drawn and _pick_users.has(client.get_local_player_id())
	_first_probe.visible = drawn and not (_mvp_spectator_enabled or _char1_third_person or _mvp_inventory_visible or _live2_build_mode)
	var external := _external_probe(char1_avatar_presentation)
	external.aim_pitch = _body_pose.pitch
	external.visible = drawn and (_mvp_spectator_enabled or _char1_third_person)
	_axe = _pick_users.get(client.get_local_player_id(),"") == "item/tool/axe"
	_first_pick.set_axe(_axe)
	_external_pick(char1_avatar_presentation).set_axe(_axe)
	_first_pick.visible = free and not (_mvp_spectator_enabled or _char1_third_person or _mvp_inventory_visible or _live2_build_mode)
	if _workshop!=null and _workshop.overlay.visible:
		_first_pick.hide()
		_first_probe.hide()
	_external_pick(char1_avatar_presentation).visible = free and (_mvp_spectator_enabled or _char1_third_person)
	for id in _m3_remote_presenters:
		var remote = _m3_remote_presenters[id]
		if is_instance_valid(remote):
			var seated: bool = _kart_view!=null and _kart_view.has_driver(id)
			var remote_drawn: bool = not seated and id == Probe.ADMIN and client.probe_mode >= 0
			_external_pick(remote).set_axe(_pick_users.get(id,"") == "item/tool/axe")
			_external_pick(remote).visible = not seated and not remote_drawn and _pick_users.has(id)
			if id == Probe.ADMIN:
				_external_probe(remote).visible = remote_drawn
	if _pick_due and Time.get_ticks_msec() >= _pick_due:
		_pick_due = 0
		if _mvp_spectator_enabled or _mvp_inventory_visible or _live2_build_mode:
			return
		if _dig_action and (_on_moon() or _carry_for(client.get_local_player_id()).grip == "shovel"):
			client.earth_strike(float(_body_pose.pitch), "shovel")
		elif free and not _dig_action:
			client.earth_strike(float(_body_pose.pitch),"axe" if _axe and not _on_moon() else "pickaxe",_sight_mm())


func _command_live2_primary(args: Array[String]) -> Dictionary:
	if _buildings == null or _live2_build_mode or _mvp_inventory_visible:
		return super._command_live2_primary(args)
	if _mvp_spectator_enabled:
		return _spectator_blocked()
	if not _m3_attached:
		return {"success":false, "error_code":"NOT_ATTACHED"}
	if not _on_moon() and _is_operator() and m3_multiplayer_client_runtime.probe_mode >= 0:
		var ms := Time.get_ticks_msec()
		if ms >= _probe_next:
			_probe_next = ms+roundi(Probe.TestRange.INTERVAL*1000)
			m3_multiplayer_client_runtime.earth_probe(_body_pose.pitch,m3_multiplayer_client_runtime.probe_mode,true,_sight_mm())
		return {"success":true,"output":""}
	var held := _carry_for(m3_multiplayer_client_runtime.get_local_player_id())
	if not _on_moon() and held.grip != "shovel" and not _pick_users.has(m3_multiplayer_client_runtime.get_local_player_id()):
		return {"success":false, "error_code":"PICK_HANDS_BUSY", "output":"Выберите кирку или лопату на панели"}
	var now := Time.get_ticks_msec()
	if now - _pick_time < (Excavation.INTERVAL if _dig_action else Buildings.INTERVAL_MS):
		return {"success":true, "output":""}
	_pick_time = now
	_dig_action = held.grip == "shovel" or (_on_moon() and not _pick_users.has(m3_multiplayer_client_runtime.get_local_player_id()))
	if _dig_action:
		_pick_due = now + 240
		char1_avatar_presentation.swing_shovel()
	else:
		_pick_due = now + 150
		_first_pick.swing()
		_external_pick(char1_avatar_presentation).swing()
	return {"success":true, "output":""}


func _on_dig_event(event: Dictionary) -> void:
	if event.has("body") and (event.body == "moon") != _on_moon():
		return
	if event.has("notice"):
		_dig_feedback = event.notice
	elif event.has("reject"):
		_dig_feedback = {"AIM_DOWN":"Направьте лопату вниз",
			"TOO_FAR":"Подойдите ближе", "SAVE_FAILED":"Ошибка сохранения грунта"}.get(event.reject, "Не удалось выкопать")
	elif event.actor == m3_multiplayer_client_runtime.get_local_player_id():
		_dig_feedback = "Глубина %.2f м   ·   Пробел + WASD   Выбраться" % event.depth_m
	else:
		var remote = _m3_remote_presenters.get(event.actor)
		if is_instance_valid(remote):
			remote.swing_shovel()
		return
	_dig_feedback_ms = Time.get_ticks_msec()


func _hill_status(args: Array[String]) -> Dictionary:
	if not _m3_attached:
		return {"success":false,"error_code":"NOT_ATTACHED"}
	var runtime = m3_multiplayer_client_runtime
	var state = runtime.moon_hill if _seeing_moon() else runtime.hill
	var soil = runtime.moon_soil if _seeing_moon() else runtime.earth_soil
	var h = state.h
	var mass := 0.0
	for b in h.blocks.values():
		mass += b.mass
	var report := {"revision":h.revision,"bodies":h.blocks.size(),"mass":mass,"cracks":h.cracks.size(),
		"packed":h.packing.size(),"geometry":soil.hill_hash,"body":"moon" if h.lunar else "earth",
		"last":h.receipt,"accounts":h.accounts,"gravity":h.gravity}
	var mode := args[0] if args.size() else "info"
	var output := "Холм · g %.3f м/с² · глыб %d (%.1f кг) · трещин %d · уплотнено ячеек %d" % [
		h.gravity,h.blocks.size(),mass,h.cracks.size(),h.packing.size()]
	match mode:
		"gravity":
			if args.size() != 2 or not Reset.GRAVITY.has("hill "+args[1]):
				return {"success":false,"output":"hill gravity earth | moon | asteroid | zero"}
			var selection: Array[String] = ["hill",args[1]]
			return _command_reset(selection)
		"fill","ram","dig","pick":
			if _mvp_spectator_enabled or _mvp_inventory_visible or _live2_build_mode:
				return _spectator_blocked()
			m3_multiplayer_client_runtime.earth_strike(_body_pose.pitch,{"dig":"shovel","pick":"pickaxe"}.get(mode,mode))
		"stress":
			var peak := 0.0
			for mm in h.flex.values():
				peak = maxf(peak,absf(mm)*1000.0)
			report["deflection_mm"] = peak
			output = "Максимальный прогиб %.2f мм" % peak
		"cracks":
			report["peak"] = h.cracks.values().max() if not h.cracks.is_empty() else 0
			output = "Повреждено ячеек %d · максимум %.1f %%" % [h.cracks.size(),100.0*report.peak]
		"bodies":
			var poses := {}
			for id in h.blocks:
				poses[id] = str(h.blocks[id].pose)
			report["poses"] = poses
	return {"success":true,"details":report,"output":output}


func _dig_status(_args: Array[String]) -> Dictionary:
	if _dig_view == null or not _m3_attached:
		return {"success":false, "error_code":"NOT_ATTACHED"}
	var soil: Excavation = m3_multiplayer_client_runtime.moon_soil if _on_moon() else m3_multiplayer_client_runtime.earth_soil
	var peers := {}
	for id in _m3_remote_presenters:
		var remote = _m3_remote_presenters[id]
		if is_instance_valid(remote):
			peers[id] = remote._presented_vertical_offset_m
	var pos := _m3_local_planar_position
	var report := {"revision":soil.revision,"geometry":soil.checksum,"cuts":soil.active_cuts,"pages":soil.field.pages.size(),
		"tiles":soil.field.cuts.size(), "last":soil.last, "feedback":_dig_feedback,
		"ground":soil.height(pos.x,pos.y,_mvp_local_vertical_offset_m), "local_y":_mvp_local_vertical_offset_m, "peers":peers,
		"pitch":_body_pose.pitch}
	var climate := _camera_climate()
	if not climate.is_empty():
		report["environment"] = {"temperature_c":climate.temperature_c,
			"weather":climate.weather, "snow_mask":climate.snow_mask,
			"seconds":earth_world.environment_seconds}
	if _on_moon():
		report["body"] = "moon"
		report["pages"] = ceili(float(soil.revision)/32.)
		report["stock_m3"] = soil.inventory.get(m3_multiplayer_client_runtime.get_local_player_id(),0)/64.
		var coords: Vector3 = soil.map.inverse(soil.map.point(pos.x,0.,pos.y))
		report["lat"] = -rad_to_deg(coords.z/soil.map.datum)
		report["lon"] = rad_to_deg((coords.x-MoonSite.X)/soil.map.datum)
		report["hill_revision"] = soil.hill.revision
		report["hill_geometry"] = soil.hill_hash
		report["mesh_tiles"] = _moon_view.stream.current.size() if _moon_view != null else 0
		report["mesh_ready"] = _moon_view != null and _moon_view.stream.last_revision == soil.revision and _moon_view.stream.pending.is_empty()
	return {"success":true,"details":report,"output":JSON.stringify(report)}


func _receive_wood(change: Dictionary) -> void:
	if change.has("litres"):
		_wood_litres = change.litres
		if _mvp_inventory_shell is EarthPackShell:
			_mvp_inventory_shell.board.wood_litres = _wood_litres
			_mvp_inventory_shell.board.queue_redraw()
	else:
		_logging_view.receive(_grove,change)


func _on_earth_swing(event: Dictionary) -> void:
	if event.has("wood"):
		_receive_wood(event.wood)
		return
	var id := String(event.actor)
	if id == m3_multiplayer_client_runtime.get_local_player_id():
		_last_swing = event
		_swing_at = Time.get_ticks_msec()
	elif is_instance_valid(_m3_remote_presenters.get(id)):
		_external_pick(_m3_remote_presenters[id]).set_axe(event.get("axe",false))
		_external_pick(_m3_remote_presenters[id]).swing()


func _house_status(_args: Array[String]) -> Dictionary:
	if _buildings == null:
		return {"success":false, "error_code":"EARTH_HOUSES_NOT_READY"}
	var client = m3_multiplayer_client_runtime
	var positions := {}
	for id in _logging_view.pieces:
		var loc: Vector3 = _logging_view.pieces[id].get_meta("center",_logging_view.pieces[id].position)
		positions[id] = [loc.x,loc.y,loc.z]
	var previews := 0
	for frame in _buildings.towers.frames:
		if frame.preview!=null and frame.preview.visible:
			previews += 1
	var report := {"litres":_wood_litres,"axe":_axe,"wood":positions,"previews":previews,"pending_meshes":_buildings.towers.pending_count(),"buildings":_buildings.reports, "swing":_last_swing, "pitch":_body_pose.pitch,
		"reset":client.last_reset,"probe":client.probe_mode,"impact":client.probe_result,"rounds":_rounds.flying.size(),
		"operator":_is_operator(),"first_probe":_first_probe.visible}
	return {"success":true, "details":report, "output":JSON.stringify(report)}


# Shape only the local keyboard stick. Replicated movement still comes from
# the ordinary fixed-tick service, including airborne motion and gravity.
func _shape_keyboard_intent(intent: Dictionary, delta: float) -> void:
	if _kart_view!=null and _kart_view.mine:
		intent.move_x = 0.0
		intent.move_z = 0.0
		intent.jump_pressed = false
		intent.sprint = false
		_keyboard_velocity = Vector2.ZERO
		return
	var speed := 1.5 if _body_pose.crouch else (7.0 if intent.sprint else 4.2)
	var desired := Vector2(intent.move_x, intent.move_z).limit_length() * speed
	var braking := desired.is_zero_approx() or desired.dot(_keyboard_velocity) < 0.0
	var acceleration := 76.0 if braking else 54.0
	_keyboard_velocity = _keyboard_velocity.move_toward(desired, acceleration * delta)
	intent.sprint = intent.sprint and not _body_pose.crouch
	var maximum := Buildings.Movement.PLAYGROUND_RUN_SPEED_MPS if intent.sprint else Buildings.Movement.PLAYGROUND_WALK_SPEED_MPS
	# A released sprint must fit in the walking input envelope on this very tick.
	_keyboard_velocity = _keyboard_velocity.limit_length(maximum)
	intent.move_x = _keyboard_velocity.x / maximum
	intent.move_z = _keyboard_velocity.y / maximum


func _submit_mvp_neutral_input() -> void:
	_keyboard_velocity = Vector2.ZERO
	super._submit_mvp_neutral_input()


func _update_body_pose() -> void:
	var client = m3_multiplayer_client_runtime
	if earth_explorer == null or not _m3_attached or client == null or not client.has_method("send_avatar_pose"):
		return
	if not client.avatar_pose_received.is_connected(_on_remote_pose):
		client.avatar_pose_received.connect(_on_remote_pose)
	if not _carry_items.is_empty():
		_body_pose.merge(_carry_for(client.get_local_player_id()), true)
		for id in _m3_remote_presenters:
			var remote = _m3_remote_presenters[id]
			if is_instance_valid(remote) and remote.has_method("set_carry"):
				remote.set_carry(_carry_for(id))
	var forward: Vector3 = -earth_explorer.global_basis.z
	var up: Vector3 = char1_avatar_presentation.global_basis.y
	_body_pose.pitch = asin(clampf(forward.dot(up), -1.0, 1.0))
	char1_avatar_presentation.set_body_pose(_body_pose)
	var now := Time.get_ticks_msec()
	if now - _last_pose_ms < 100:
		return
	var pose := {"crouch": _body_pose.crouch, "lean": _body_pose.lean, "held": _body_pose.held and _carry_items.is_empty(),
		"pitch_deg": clampi(roundi(rad_to_deg(_body_pose.pitch)), -85, 85)}
	if pose == _last_pose and now - _last_pose_ms < 600:
		return
	if client.send_avatar_pose(pose):
		_last_pose = pose
		_last_pose_ms = now


func _on_remote_pose(id: String, pose: Dictionary) -> void:
	var remote = _m3_remote_presenters.get(id)
	if is_instance_valid(remote) and remote.has_method("set_body_pose"):
		remote.set_body_pose(pose)
		if id == Probe.ADMIN and _buildings != null:
			_external_probe(remote).aim_pitch = deg_to_rad(float(pose.get("pitch_deg",0)))


func _command_pose(args: Array[String]) -> Dictionary:
	if _flight != null and _mvp_spectator_enabled and not args.is_empty() and args[0] != "status":
		return _spectator_blocked()
	match args[0] if not args.is_empty() else "status":
		"crouch": _body_pose.crouch = not _body_pose.crouch
		"left": _body_pose.lean = 0 if _body_pose.lean == -1 else -1
		"right": _body_pose.lean = 0 if _body_pose.lean == 1 else 1
		"draw":
			if not _carry_items.is_empty():
				if _body_pose.held:
					return _command_grip(["drop"])
				return _command_grip(["pickup", "lamp"])
			if _body_pose.light:
				return {"success": false, "error_code": "SWITCH_LAMP_OFF_FIRST"}
			_body_pose.held = not _body_pose.held
		"status": pass
		_: return {"success": false, "error_code": "UNKNOWN_POSE"}
	var pose := _body_pose.duplicate()
	if char1_avatar_presentation != null:
		var host: Dictionary = char1_avatar_presentation.create_report().get("host", {})
		pose["engine"] = _pose_report(host)
	return {"success": true, "output": JSON.stringify(pose), "details": pose}


func _pose_report(host: Dictionary) -> Dictionary:
	var engine: Dictionary = host.get("presenter", {}).get("engine", {})
	return {"animation": engine.get("current_animation", ""), "semantic": engine.get("current_semantic", ""),
		"body": engine.get("body_pose", {})}


func _command_lamp(_args: Array[String]) -> Dictionary:
	if not _m3_attached or m3_multiplayer_client_runtime == null or not m3_multiplayer_client_runtime.has_method("set_flashlight_async"):
		return {"success": false, "error_code": "LAMP_CLIENT_NOT_READY"}
	if not _carry_items.is_empty():
		return _command_grip(["toggle"])
	# A second press before the replica arrives reverses the requested state.
	# Only a server snapshot may actually switch the light.
	var desired := not _lamp_desired if not _lamp_request.is_empty() else not bool(_body_pose.light)
	var result: Dictionary = m3_multiplayer_client_runtime.set_flashlight_async(
		desired, earth_explorer.get_surface_relative_yaw())
	if result.success:
		_lamp_request = result.details.operation_id
		_lamp_desired = desired
	result["output"] = "Запрос фонаря отправлен" if result.success else result.get("error_code", "")
	return result


# A smoothed correction can otherwise put the start of the camera sweep
# inside a corner, even when both the simulation and the eye obey the wall.
func _guard_body(predicted: Dictionary, shown: Dictionary) -> Dictionary:
	var soil = Buildings.Movement.earth_floor
	if soil == null or not predicted.has("position") or not shown.has("position"):
		return shown
	var p: Dictionary = shown.position
	var q: Dictionary = predicted.position
	if MoonSite.contains(q.x) or MoonSite.contains(p.x):
		return shown
	var from := Vector3(q.x,q.y,q.z)
	var to := Vector3(p.x,p.y,p.z)
	if from.is_equal_approx(to):
		return shown
	var head := to + Vector3.UP * 1.60
	var boxes := Buildings.Movement.nearby_solids(AABB(head, Vector3.ZERO).grow(0.16))
	boxes.append_array(soil.item_obstacles)
	for box in boxes:
		if AABB(box.position - Vector3.UP * 0.16, box.size + Vector3.UP * 0.32).has_point(head):
			return predicted
	var point: Vector3 = soil.map.point(to.x, head.y, to.z)
	if soil.near(point) and soil.distance(point) < 0.16:
		return predicted
	return shown


func _on_mvp_prediction_updated(
	predicted_state: Dictionary,
	presentation_state: Dictionary,
	report: Dictionary
) -> void:
	# Detached input has no local steps to predict. The active regional
	# replica supplies the parked body, including falling after teleport.
	if _mvp_free_camera and _mvp_spectator_enabled:
		return
	if _range!=null and _m3_attached and not _mvp_spectator_enabled:
		var p: Dictionary = presentation_state.get("position",{})
		var scale := 1.0
		if p.has("x") and p.has("z"):
			if MoonSite.contains(p.x):
				scale = cos(p.z/_moon_datum())
			else:
				scale = cos(EarthChart.LAT-p.z/EarthChart.SEA_R)/cos(EarthChart.LAT)
		presentation_state = _local_motion.present(
			presentation_state,report,Engine.get_process_frames(),get_process_delta_time(),scale)
		presentation_state = _guard_body(predicted_state, presentation_state)
	super._on_mvp_prediction_updated(predicted_state, presentation_state, report)
	if char1_avatar_presentation != null and not presentation_state.is_empty():
		char1_avatar_presentation.apply_player_record(presentation_state)


func _submit_i2s_command_async(kind: String, payload: Dictionary, operation_id: String = "") -> Dictionary:
	if _mvp_free_camera and kind == "container.open" and _on_moon():
		return _grip_error("MOON_WORLD_ITEM_UNAVAILABLE", "Этот предмет находится на Земле")
	if kind == "item.pickup" and _carry_items.has(payload.get("item_id", "")) and _i2s_world_runtime != null:
		var target = _i2s_world_runtime.get_presentation(payload.item_id)
		if is_instance_valid(target) and target.flight_fraction() < 1.0:
			return _grip_error("GRIP_IN_FLIGHT", "Предмет ещё в полёте")
	return super._submit_i2s_command_async(kind, payload, operation_id)


# P5 equip bypasses I2S but shares the same periodic-save admission fence.
func _submit_live2_item_action_async(kind: String, payload: Dictionary, context: Dictionary) -> Dictionary:
	var result := super._submit_live2_item_action_async(kind, payload, context)
	var backpack_action := _mvp_free_camera and kind in [
		"inventory.move_slot", "inventory.select_hotbar", "item.drop", "item.equip",
		"container.open", "container.close"]
	if result.success and (backpack_action or _carry_items.has(payload.get("item_id", ""))):
		var pending: Dictionary = _live2_pending_actions[result.operation_id]
		pending["grip_command"] = kind
		pending["payload"] = payload.duplicate()
		pending["session"] = m3_multiplayer_client_runtime.get_local_player_record().get("transport_session_id")
		_last_grip_result = {"operation_id": result.operation_id, "status": "PENDING"}
	return result


func _on_live2_async_command_result(result: Dictionary) -> void:
	var op: String = result.get("operation_id", "")
	var pending: Dictionary = _live2_pending_actions.get(op, {})
	# A periodic save can reject admission before mutation. Retry that exact
	# operation only, within this transport session, never errors after commit.
	if (pending.has("grip_command") and result.get("status") == "REJECTED"
			and result.get("error_code") == "P1A_WAIT_PRIOR_PERIODIC" and pending.get("attempt", 0) < 3):
		pending["attempt"] = pending.get("attempt", 0) + 1
		await get_tree().create_timer(0.16).timeout
		if (_m3_attached and m3_multiplayer_client_runtime != null and pending.session != null
				and m3_multiplayer_client_runtime.get_local_player_record().get("transport_session_id") == pending.session
				and m4_execute_item_command_async(pending.grip_command, pending.payload, op).success):
			return
	super._on_live2_async_command_result(result)
	if result.get("error_code") == "MOON_WORLD_ITEM_UNAVAILABLE":
		_show_live2_action_feedback("Это действие доступно только на Земле",false)
	if _mvp_inventory_shell is EarthPackShell:
		_mvp_inventory_shell.completed(result)
	if result.get("operation_id", "") == _last_grip_result.get("operation_id", "pending"):
		_last_grip_result = {"operation_id": result.operation_id, "status": result.get("status"),
			"error_code": result.get("error_code", "")}
	if result.get("operation_id") == _lamp_request and result.get("status") != "SUCCEEDED":
		_lamp_request = ""


func register_runtime_commands(registry, owner_id: String) -> void:
	super.register_runtime_commands(registry, owner_id)
	_register_command(registry, owner_id, {
		"id": "lighting.time.sync",
		"description": "Вернуть освещение к авторитетному времени сервера M3.",
		"usage": "lighting.time.sync",
		"category": "lighting",
	}, Callable(self, "_command_lighting_time_sync"))
	if OS.get_environment("DWS_EARTH_WORKSHOP")=="1":
		_register_command(registry,owner_id,{"id":"workshop","category":"construction",
			"description":"Мастерская и конструктор секций","usage":"workshop status|editor|save|use|group|room|select|place|put|remove|take|copy|undo"},_workshop_command)
	if _mvp_free_camera and OS.get_environment("DWS_EARTH_KART")=="1":
		_register_command(registry,owner_id,{"id":"earth.kart","category":"earth",
			"description":"Состояние сетевого багги","usage":"earth.kart"},_kart_status)
	if _mvp_free_camera:
		for op in ["time", "speed"]:
			_register_command(registry, owner_id, {
				"id": "admin." + op, "category": "lighting",
				"description": "Общее солнечное время Земли у администратора" if op == "time" else "Общая скорость небесных часов, 0 — стоп",
				"usage": "admin.time HH:MM" if op == "time" else "admin.speed 0..18000",
			}, _command_admin_sky.bind(op))
		if OS.get_environment(Probe.KEY).length() == 64:
			for layer in ["world.zones","world.colliders"]:
				_register_command(registry, owner_id, {
					"id":layer, "category":"earth",
					"description":"Границы серверов" if layer == "world.zones" else "Коллайдеры вокруг камеры",
					"usage":layer+" [on|off]"
				}, _command_admin_view.bind(layer))
		_register_command(registry, owner_id, {
			"id":"player.teleport.spectator", "aliases":["tp","teleport"], "category":"earth",
			"description":"Перенести своего персонажа в точку камеры спектатора и вернуться в тело.",
			"usage":"tp | tp moon [1–6] | tp moon <lat> <lon> | tp earth"
		}, _command_teleport)
		_register_command(registry, owner_id, {
			"id":"cassette", "category":"earth", "description":"Alt+1 добавить 192 блока, Alt+2 бросить по взгляду, Alt+3 убрать все. Только игрок A.",
			"usage":"cassette drop | throw | clear"
		}, _command_load)
		_register_command(registry, owner_id, {
			"id":"fps", "aliases":["earth.fps"], "category":"earth",
			"description":"Панель FPS клиента и сервера, активных тел и обломков.",
			"usage":"fps [on|off|status]"
		}, _command_fps)
		_register_command(registry, owner_id, {
			"id":"surface", "category":"earth", "description":"Профиль поверхности Земли. Смена у игрока A.",
			"usage":Relief.HELP
		}, _command_surface)
		_register_command(registry, owner_id, {
			"id":"reset", "category":"earth", "description":"Восстановить строения, рельеф или оба слоя. Только игрок A.",
			"usage":"reset buildings | reset voxels | reset all | reset hill [1–6]"
		}, _command_reset)
		_register_command(registry, owner_id, {
			"id":"hill", "category":"earth","description":"Испытательный холм",
			"usage":"hill info | stress | cracks | bodies | dig | pick | fill | ram | gravity earth/moon/asteroid/zero"
		}, _hill_status)
		_register_command(registry, owner_id, {
			"id": "earth.dig", "category": "character", "description": "Состояние воксельной поверхности",
			"usage": "earth.dig"
		}, _dig_status)
		_register_command(registry, owner_id, {
			"id": "earth.houses", "category": "character", "description": "Состояние зданий полигона",
			"usage": "earth.houses"
		}, _house_status)
		_register_command(registry, owner_id, {
			"id": "render.distance", "aliases":["viewdistance"], "category":"graphics",
			"description":"Дальность прорисовки объектов и леса в метрах", "usage":RenderDistance.USAGE
		}, _command_render_distance)
		_register_command(registry, owner_id, {
			"id": "earth.spectator", "aliases":["spec"], "category": "character", "description": "Перелёты между Землёй, Луной и Солнцем",
			"usage": "earth.spectator [status|forest|on|off|aim moon/sun|fly moon/sun|speed mps|stop|zoom 1/12|moon|earth [lat lon height]|move <right> <up> <forward>]"
		}, _command_free_camera)
		_register_command(registry, owner_id, {
			"id": "inventory.pack", "category": "inventory", "description": "Рюкзак и быстрый доступ",
			"usage": "inventory.pack [status|move <player|hotbar|external> N <player|hotbar|external> N|drop <player|hotbar|external> N]"
		}, Callable(self, "_command_pack"))
	_register_command(registry, owner_id, {
		"id": "character.grip", "category": "character", "description": "Предмет в руках",
		"usage": "character.grip [status|pickup <lamp|shovel|crate>|throw|give [player]|drop|toggle]"
	}, Callable(self, "_command_grip"))
	_register_command(registry, owner_id, {
		"id": "character.pose", "category": "character", "description": "Поза тела и фонарь",
		"usage": "character.pose [status|crouch|left|right|draw]"
	}, Callable(self, "_command_pose"))
	_register_command(registry, owner_id, {
		"id": "player.flashlight.toggle", "category": "character", "description": "Переключить фонарь",
		"usage": "player.flashlight.toggle"
	}, Callable(self, "_command_lamp"))
	_register_command(registry, owner_id, {
		"id": "character.camera.toggle",
		"description": "Переключить локальную камеру первого/третьего лица.",
		"usage": "character.camera.toggle",
		"category": "character",
	}, Callable(self, "_command_char1_camera_toggle"))
	_register_command(registry, owner_id, {
		"id": "character.camera.status",
		"description": "Показать read-only состояние камеры и локального тела.",
		"usage": "character.camera.status",
		"category": "character",
	}, Callable(self, "_command_char1_camera_status"))
	_register_command(registry, owner_id, {
		"id": "character.remote.status",
		"description": "Read-only remote Quaternius avatars from canonical NX5 snapshots.",
		"usage": "character.remote.status",
		"category": "character",
	}, Callable(self, "_command_char2_remote_avatar_status"))
	_register_command(registry, owner_id, {
		"id": "character.remote.visual",
		"description": "Read-only viewport anchors and target skeleton animation samples.",
		"usage": "character.remote.visual",
		"category": "character",
	}, Callable(self, "_command_char2_remote_visual"))
	_register_command(registry, owner_id, {
		"id": "character.avatar.list",
		"description": "Показать доступные сменные CHAR1 avatar definitions.",
		"usage": "character.avatar.list",
		"category": "character",
	}, Callable(self, "_command_char1_avatar_list"))
	_register_command(registry, owner_id, {
		"id": "character.avatar.set",
		"description": "Сменить локальный production avatar через provider interface.",
		"usage": "character.avatar.set <character-id>",
		"category": "character",
	}, Callable(self, "_command_char1_avatar_set"))
	_register_command(registry, owner_id, {
		"id": "character.avatar.status",
		"description": "Показать состояние CHAR1 avatar host/provider.",
		"usage": "character.avatar.status",
		"category": "character",
	}, Callable(self, "_command_char1_avatar_status"))

func register_runtime_tests(registry, owner_id: String) -> void:
	super.register_runtime_tests(registry, owner_id)
	registry.register_test({
		"id": "character.char1.production_avatar",
		"description": "CHAR1 local avatar host configured through provider interfaces.",
		"category": "character",
	}, Callable(self, "_test_char1_avatar_ready"), owner_id)

func _command_char1_camera_toggle(_arguments: Array[String]) -> Dictionary:
	var result: Dictionary = set_char1_camera_third_person(not _char1_third_person)
	if bool(result.get("success", false)):
		result["output"] = "CHAR1 view: %s" % String(result.get("view", "UNKNOWN"))
	return result


func _command_char1_camera_status(_arguments: Array[String]) -> Dictionary:
	var data := {
		"view": "SPECTATOR" if _flight != null and _mvp_spectator_enabled else ("THIRD_PERSON" if _char1_third_person else "FIRST_PERSON"),
		"local_body_visible": (
			bool(char1_avatar_presentation.create_report().get("local_body_visible", false))
			if char1_avatar_presentation != null else false
		),
		"remote_presenter_count": _m3_remote_presenters.size(),
	}
	return {"success": true, "output": JSON.stringify(data), "details": data}


func _command_char2_remote_avatar_status(_arguments: Array[String]) -> Dictionary:
	var players: Dictionary = {}
	for player_id_value in _m3_remote_presenters.keys():
		var player_id := String(player_id_value)
		var presenter = _m3_remote_presenters.get(player_id)
		if presenter == null or not is_instance_valid(presenter):
			continue
		var full: Dictionary = presenter.get_report()
		var avatar: Dictionary = full.get("char2_remote_avatar", {})
		players[player_id] = {
			"engine": _pose_report(avatar.get("provider_state", {})),
			"ready": bool(avatar.get("ready", false)),
			"character_id": String(avatar.get("character_id", "")),
			"provider_id": String(avatar.get("provider_id", "")),
			"asset_mode": String(avatar.get("asset_mode", "")),
			"motion_updates": int(avatar.get("motion_updates", 0)),
			"legacy_capsule_visible": bool(avatar.get("legacy_capsule_visible", true)),
			"interpolation_mode": String(full.get("interpolation_mode", "")),
			"input_authority": false,
		}
	var result := {
		"remote_count": players.size(),
		"remote_players": players,
		"protocol_changed": true,
	}
	return {"success": true, "output": JSON.stringify(result, "  "), "details": result}


func _command_char2_remote_visual(_arguments: Array[String]) -> Dictionary:
	var players: Dictionary = {}
	var camera: Camera3D = get_viewport().get_camera_3d()
	for player_id in _m3_remote_presenters:
		var presenter = _m3_remote_presenters[player_id]
		if presenter != null and is_instance_valid(presenter) and presenter.has_method("create_visual_observation"):
			players[player_id] = presenter.create_visual_observation(camera)
	return {"success": true, "details": {"players": players}, "output": JSON.stringify(players)}


func _celestial_clock_start_s() -> float:
	if celestial_system != null and celestial_system.get("config") is Dictionary:
		var cfg: Dictionary = celestial_system.get("config")
		var clock_cfg: Dictionary = cfg.get("clock", {})
		if not clock_cfg.is_empty():
			return float(clock_cfg.get("initial_time_s", clock_cfg.get("epoch_seconds", 0.0)))
	if simulation_clock != null:
		return float(simulation_clock.epoch_seconds)
	return 0.0


func _command_admin_sky(args: Array[String], op: String) -> Dictionary:
	if m3_multiplayer_client_runtime == null or not _is_operator():
		return {"success": false, "output": "Только администратор (игрок A)."}
	var usage := "admin.time HH:MM (00:00–23:59)" if op == "time" else "admin.speed 0..18000"
	if args.size() != 1 or simulation_clock == null:
		return {"success": false, "output": usage}
	var value: int
	if op == "time":
		var parts := args[0].split(":")
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return {"success": false, "output": usage}
		var h := int(parts[0])
		var m := int(parts[1])
		if h < 0 or h > 23 or m < 0 or m > 59 or args[0] != "%02d:%02d" % [h, m]:
			return {"success": false, "output": usage}
		var obs := _lighting_observer_state()
		if celestial_lighting_env == null or obs.get("body_id") != "earth":
			return {"success": false, "output": "Установите местное солнечное время с Земли."}
		var noon: float = celestial_lighting_env.seek_sun_preset_time(
			"earth", obs.position_fixed, obs.local_up_fixed, "noon", simulation_clock.get_time_seconds())
		value = roundi((noon - _celestial_clock_start_s() + (h - 12) * 3600 + m * 60) * 1000.0)
	else:
		var speed := args[0].to_float()
		if not args[0].is_valid_float() or not is_finite(speed) or speed < 0 or speed > 18000 or (speed > 0 and speed < 0.001):
			return {"success": false, "output": usage}
		value = roundi(speed * 1000.0)
	var sent: bool = m3_multiplayer_client_runtime.request_sky_edit(op, value)
	return {"success": sent, "output": "Отправлено на сервер: admin.%s %s" % [op, args[0]] if sent else "Нет подключения к серверу."}


func _server_sky_time() -> float:
	if not _sky_anchor.is_empty():
		return _celestial_clock_start_s() + SkyClock.elapsed(_sky_anchor, _environment_tick)
	return _celestial_clock_start_s() + float(_environment_tick) / 60.0 * _server_sky_scale


func _sync_celestial_clock_to_server_tick() -> void:
	if _environment_tick < 0 or simulation_clock == null:
		return
	if _lighting_manual_time_override or bool(simulation_clock.paused):
		return
	if not is_equal_approx(float(simulation_clock.time_scale), _server_sky_scale):
		return
	var target_clock_s: float = _server_sky_time()
	var cur_clock_s: float = simulation_clock.get_time_seconds()
	var err_s: float = target_clock_s - cur_clock_s
	if absf(err_s) <= 0.05 * _server_sky_scale:
		return
	_clock_sync_in_progress = true
	if absf(err_s) > _server_sky_scale:
		simulation_clock.set_time(target_clock_s)
	else:
		simulation_clock.set_time(cur_clock_s + err_s * 0.1)
	_clock_sync_in_progress = false


func _on_celestial_clock_edited(_snapshot: Dictionary) -> void:
	if _clock_sync_in_progress:
		return
	_lighting_manual_time_override = true


func apply_lighting_sun_preset(preset: String) -> Dictionary:
	var result: Dictionary = super.apply_lighting_sun_preset(preset)
	# Mark override explicitly even if time_changed connection is not attached
	# yet (first _process not run) or first M3 snapshot has not arrived yet.
	_lighting_manual_time_override = true
	return result


func apply_lighting_moon_phase(phase_name: String) -> Dictionary:
	var result: Dictionary = super.apply_lighting_moon_phase(phase_name)
	_lighting_manual_time_override = true
	return result


func sync_lighting_to_server_time() -> Dictionary:
	_lighting_manual_time_override = false
	_clock_sync_in_progress = true
	if simulation_clock != null:
		simulation_clock.set_time_scale(_server_sky_scale)
		simulation_clock.set_paused(false)
	if _environment_tick >= 0 and simulation_clock != null:
		simulation_clock.set_time(_server_sky_time())
	_clock_sync_in_progress = false
	var st: Dictionary = get_lighting_status()
	return {"success": true, "output": JSON.stringify(st, "  "), "details": st, "lighting": st}


func _lighting_observer_state() -> Dictionary:
	if (_seeing_moon() or _on_moon()) and _moon_view != null:
		var t: float = simulation_clock.get_time_seconds() if simulation_clock != null else 0.0
		var pos_moon: Vector3 = _moon_view.origin
		var up_moon: Vector3 = Vector3.RIGHT
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			var local_eye: Vector3 = _moon_view.to_local(cam.global_position)
			pos_moon = _moon_view.origin + _moon_view.SITE * local_eye
		if pos_moon.length_squared() > 1.0:
			up_moon = pos_moon.normalized()
		return {
			"body_id": "moon",
			"position_fixed": pos_moon,
			"local_up_fixed": up_moon,
			"time_s": t,
		}
	return super._lighting_observer_state()


func get_lighting_status() -> Dictionary:
	var status: Dictionary = super.get_lighting_status()
	status["manual_time_override"] = _lighting_manual_time_override
	status["environment_tick"] = _environment_tick
	status["sky_revision"] = _sky_anchor.get("revision", 0)
	return status


func _command_lighting_time_sync(_arguments: Array[String]) -> Dictionary:
	return sync_lighting_to_server_time()


func _on_primary_sky_tick(snapshot: Dictionary) -> void:
	var server_tick_now: int = int(snapshot.get("server_tick", -1))
	if server_tick_now < 0:
		return
	if _mvp_free_camera and m3_multiplayer_client_runtime != null:
		var state: Dictionary = m3_multiplayer_client_runtime.sky_clock_state
		if not state.is_empty() and not is_same(state, _sky_anchor):
			var initial_preview := _sky_anchor.is_empty() and int(state.revision) == 0 and _lighting_manual_time_override
			_sky_anchor = state
			_server_sky_scale = float(state.scale)
			_environment_tick = server_tick_now
			if not initial_preview:
				sync_lighting_to_server_time()
	if server_tick_now > _environment_tick:
		_environment_tick = server_tick_now
		_environment_at_ms = Time.get_ticks_msec()
		_sync_celestial_clock_to_server_tick()


func _on_m3_replica_updated(snapshot: Dictionary) -> void:
	super._on_m3_replica_updated(snapshot)
	if (
		char1_avatar_presentation == null
		or m3_multiplayer_client_runtime == null
	):
		return
	var local_id: String = (
		m3_multiplayer_client_runtime.get_local_player_id()
	)
	for player_value in snapshot.get("players", []):
		if not player_value is Dictionary:
			continue
		var record: Dictionary = player_value
		if (
			String(record.get("logical_player_id", "")) == local_id
			and bool(record.get("connected", false))
		):
			if not _carry_items.is_empty():
				char1_avatar_presentation.apply_player_record(record)
				break
			_body_pose.light = bool(record.get("flashlight_enabled", false))
			if _body_pose.light == _lamp_desired:
				_lamp_request = ""
			if _body_pose.light:
				_body_pose.held = true
			char1_avatar_presentation.apply_player_record(record)
			break

func create_m3_graphical_client_report() -> Dictionary:
	var report: Dictionary = super.create_m3_graphical_client_report()
	if _flight != null and _mvp_spectator_enabled:
		report["spectator_body_visible"] = is_instance_valid(char1_avatar_presentation) and char1_avatar_presentation.is_visible_in_tree()
	report["char2_network_avatar"] = {
		"schema": "dws.char2.network_avatar_product.v1",
		"view_mode": "SPECTATOR" if _flight != null and _mvp_spectator_enabled else ("THIRD_PERSON" if _char1_third_person else "FIRST_PERSON"),
		"camera_toggles": _char1_camera_toggles,
		"remote_avatar_count": _m3_remote_presenters.size(),
		"canonical_owner_created": false,
		"protocol_changed": true,
		"r3c2_visual_prewarm": {
			"enabled": _r3c2_visual_prewarm_enabled,
			"prewarm_ms": _r3c2_prewarm_ms,
			"reuses": _r3c2_visual_reuses,
			"retained_count": _r3c2_retained_remote_presenters.size(),
			"prewarmed_available": _r3c2_prewarmed_remote_presenter != null,
		},
	}
	report["char1_avatar"] = (
		char1_avatar_presentation.create_report()
		if (
			char1_avatar_presentation != null
			and is_instance_valid(char1_avatar_presentation)
		)
		else {
			"schema": "planet_simulator.earth_local_avatar_presenter.v1",
			"ready": false,
			"last_error_code": _char1_setup_error,
		}
	)
	return report

func prepare_for_unload() -> void:
	if _r3c2_prewarmed_remote_presenter != null and is_instance_valid(_r3c2_prewarmed_remote_presenter):
		_r3c2_prewarmed_remote_presenter.queue_free()
	_r3c2_prewarmed_remote_presenter = null
	for retained in _r3c2_retained_remote_presenters.values():
		if retained != null and is_instance_valid(retained):
			retained.queue_free()
	_r3c2_retained_remote_presenters.clear()
	if _char1_third_person_camera != null and is_instance_valid(_char1_third_person_camera):
		_char1_third_person_camera.queue_free()
	_char1_third_person_camera = null
	if (
		char1_avatar_presentation != null
		and is_instance_valid(char1_avatar_presentation)
	):
		char1_avatar_presentation.shutdown()
	super.prepare_for_unload()

func _command_char1_avatar_list(
	_arguments: Array[String]
) -> Dictionary:
	if char1_avatar_presentation == null:
		return {
			"success": false,
			"output": "CHAR1 avatar host не готов",
		}
	var ids: Array[String] = (
		char1_avatar_presentation.get_character_ids()
	)
	return {
		"success": true,
		"output": "\n".join(ids),
		"character_ids": ids,
	}

func _command_char1_avatar_set(
	arguments: Array[String]
) -> Dictionary:
	if char1_avatar_presentation == null:
		return {
			"success": false,
			"output": "CHAR1 avatar host не готов",
		}
	if arguments.is_empty():
		return {
			"success": false,
			"output": "Использование: character.avatar.set <character-id>",
		}
	var result: Dictionary = (
		char1_avatar_presentation.switch_avatar(arguments[0])
	)
	return {
		"success": bool(result.get("success", false)),
		"output": (
			"Avatar: %s"
			% char1_avatar_presentation.get_active_character_id()
			if bool(result.get("success", false))
			else "Avatar switch failed: %s"
			% String(result.get("error_code", "UNKNOWN"))
		),
		"details": result.get("details", {}),
	}

func _command_char1_avatar_status(
	_arguments: Array[String]
) -> Dictionary:
	var report: Dictionary = (
		char1_avatar_presentation.create_report()
		if (
			char1_avatar_presentation != null
			and is_instance_valid(char1_avatar_presentation)
		)
		else {
			"ready": false,
			"last_error_code": _char1_setup_error,
		}
	)
	return {
		"success": true,
		"output": JSON.stringify(report, "  "),
		"char1_avatar": report,
	}

func _test_char1_avatar_ready() -> Dictionary:
	var report: Dictionary = (
		char1_avatar_presentation.create_report()
		if (
			char1_avatar_presentation != null
			and is_instance_valid(char1_avatar_presentation)
		)
		else {}
	)
	var host: Dictionary = report.get("host", {})
	var presenter: Dictionary = host.get("presenter", {})
	var passed := (
		not report.is_empty()
		and not String(
			report.get("active_character_id", "")
		).is_empty()
		and bool(presenter.get("configured", false))
		and int(
			host.get("catalog", {}).get("character_count", 0)
		) >= 2
		and int(
			host.get("providers", {}).get("provider_count", 0)
		) >= 2
	)
	return {
		"success": passed,
		"passed": passed,
		"output": (
			"PASS: CHAR1 production avatar"
			if passed
			else "FAIL: CHAR1 production avatar"
		),
		"char1_avatar": report,
	}


func _refresh_playtest_peer_hint() -> void:
	if _playtest_peer_hint == null or Time.get_ticks_msec() < _playtest_hint_at:
		return
	_playtest_hint_at = Time.get_ticks_msec() + 250
	var camera := get_viewport().get_camera_3d()
	if camera == null: return
	var rows: Array[String] = []
	for player_id in _m3_remote_presenters:
		var presenter = _m3_remote_presenters[player_id]
		if not is_instance_valid(presenter): continue
		var offset: Vector3 = presenter.global_position - camera.global_position
		var local: Vector3 = camera.global_transform.basis.inverse() * offset
		var bearing := rad_to_deg(atan2(local.x, -local.z))
		var where := "впереди" if absf(bearing) < 25.0 else ("справа" if bearing > 0 else "слева")
		if absf(bearing) > 135.0: where = "сзади · поверните камеру"
		rows.append("%s · %.1f м · %s" % [str(player_id), offset.length(), where])
	_playtest_peer_hint.text = "DWS Playtest R1 · " + ("ожидание второго игрока" if rows.is_empty() else " | ".join(rows))


const RangeStation = preload("res://scripts/world/earth/earth_station.gd")


func _sync_chests(snapshot: Dictionary) -> void:
	if _range == null or _i2s_world_runtime == null or snapshot.is_empty():
		return
	var mask := 0
	for box in snapshot.containers:
		if not box.container_id.begins_with(RangeStation.PREFIX):
			continue
		var index := int(box.container_id.get_file()) - 1
		mask |= 1 << index
		var target = _i2s_world_runtime.get_presentation(box.owner_item_id)
		if is_instance_valid(target):
			var chest := _live2_item_by_id(box.owner_item_id)
			target.show_chest(box.slots.size(), box.container_id in snapshot.open_containers.values(), chest.hits_left)
	_range.station.sync(mask)


func _on_m4_item_graph_updated(snapshot: Dictionary) -> void:
	super._on_m4_item_graph_updated(snapshot)
	if snapshot.is_empty():
		return
	_sync_chests(snapshot)
	_carry_items.clear()
	_carriers.clear()
	_pick_users.clear()
	var active := {}
	if _mvp_free_camera:
		for actor in snapshot.inventories:
			var inv: Dictionary = snapshot.inventories[actor]
			var keys: Array = inv.get("hotbar", [])
			var index := int(inv.get("selected_hotbar_index", -1))
			if index >= 0 and index < keys.size():
				active[actor] = keys[index]
	for item in snapshot.get("items", []):
		var owner: String = item.location.get("player_id", "")
		if item.definition_id in ["item/tool/mining","item/tool/axe"] and active.get(owner) == item.item_id:
			_pick_users[owner] = item.definition_id
		var key := Grips.kind(item)
		if key.is_empty():
			continue
		_carry_items[item.item_id] = item
		if item.location.kind == "INVENTORY":
			if _mvp_free_camera and active.get(owner) != item.item_id:
				continue
			_carriers[item.location.player_id] = {"grip": key, "held": true,
				"light": item.get("lit", false), "carry_id": item.item_id}


func _carry_for(id: String) -> Dictionary:
	return _carriers.get(id, {"grip": "", "held": false, "light": false, "carry_id": ""})


func _command_pack(args: Array[String]) -> Dictionary:
	if not _mvp_inventory_shell is EarthPackShell:
		return {"success": false, "error_code": "BACKPACK_NOT_READY"}
	return _mvp_inventory_shell.command(args)


func _command_mvp_inventory_hotbar_select(args: Array[String]) -> Dictionary:
	if not _mvp_inventory_shell is EarthPackShell:
		return super._command_mvp_inventory_hotbar_select(args)
	if args.size() != 1 or not args[0].is_valid_int() or int(args[0]) < 1 or int(args[0]) > 10:
		return {"success": false, "error_code": "INVALID_HOTBAR_INDEX"}
	return _mvp_inventory_shell.select_hotbar(int(args[0]) - 1)


func _command_mvp_inventory_drop(args: Array[String]) -> Dictionary:
	if not _carry_items.is_empty() and _body_pose.held and not _mvp_inventory_visible:
		return _command_grip(["drop"])
	return super._command_mvp_inventory_drop(args)


func _grip_error(code: String, message: String) -> Dictionary:
	_show_live2_action_feedback(message, false)
	return {"success": false, "output": message, "error_code": code}


func _facing_recipient() -> String:
	var best := 0.5
	var recipient := ""
	for id in _m3_remote_presenters:
		var peer = _m3_remote_presenters[id]
		if not is_instance_valid(peer):
			continue
		if not peer.visible:
			continue
		var delta: Vector3 = peer.global_position - earth_explorer.global_position
		var cosine := delta.normalized().dot(-earth_explorer.global_basis.z)
		if cosine > best and delta.length() <= Grips.PASS_RANGE + 0.15:
			best = cosine
			recipient = id
	return recipient


func _command_grip(args: Array[String]) -> Dictionary:
	var action := args[0] if not args.is_empty() else "status"
	if action == "status":
		var items := {}
		for id in _carry_items:
			var record: Dictionary = _carry_items[id]
			var target = _i2s_world_runtime.get_presentation(id) if _i2s_world_runtime != null else null
			# Physical strike counters restart on drop. Damage follows the item.
			items[id] = {"owner": record.location.get("player_id", ""), "lit": record.get("lit", false),
				"damage_hits": record.get("damage_hits", 0),
				"world": is_instance_valid(target) and target.is_visible_in_tree(),
				"flight_frames": target.flight_frames if is_instance_valid(target) else 0,
				"flight": target.flight_fraction() if is_instance_valid(target) else 1.0, "transform": record.get("transform", {})}
			if is_instance_valid(target):
				items[id].merge(target.terrain_status())
		var details := {"items": items, "last": _last_grip_result, "carriers": _carriers,
			"revision": _m4_item_graph_snapshot.get("revision", -1)}
		return {"success": true, "details": details, "output": JSON.stringify(details)}
	if _carry_items.is_empty() or not _m3_attached or _mvp_spectator_enabled:
		return _grip_error("GRIP_NOT_READY", "Предметы недоступны")
	var held := _carry_for(m3_multiplayer_client_runtime.get_local_player_id())
	var payload := {"item_id": held.carry_id}
	var command := "grip." + action
	match action:
		"pickup":
			command = "item.pickup"
			var requested := args[1] if args.size() > 1 else ""
			payload.item_id = ""
			for id in _carry_items:
				if id == requested or (_carry_items[id].location.kind == "WORLD" and Grips.kind(_carry_items[id]) == requested):
					payload.item_id = id
					break
			if payload.item_id.is_empty():
				return _grip_error("GRIP_UNKNOWN", "Неизвестный предмет")
		"drop": command = "item.drop"
		"give":
			payload["recipient"] = args[1] if args.size() > 1 else _facing_recipient()
			if payload.recipient.is_empty():
				return _grip_error("GRIP_NO_RECIPIENT", "Посмотрите на игрока рядом")
		"throw", "toggle": pass
		_: return _grip_error("GRIP_UNKNOWN_ACTION", "Неизвестное действие")
	if payload.item_id.is_empty():
		return _grip_error("GRIP_EMPTY", "Сначала подберите предмет")
	return _submit_i2s_command_async(command, payload)


func _display_name_for_definition(definition_id: String) -> String:
	if definition_id == RangeStation.DEFINITION:
		if m3_multiplayer_client_runtime != null and _is_operator() and m3_multiplayer_client_runtime.probe_mode >= 0:
			return "Сундук    ·    ЛКМ  Выстрел"
		return "Сундук    ·    ЛКМ  Удар киркой"
	var key := Grips.kind({"definition_id": definition_id})
	return Grips.PROFILES[key].title if not key.is_empty() else super._display_name_for_definition(definition_id)


func _update_i2s_prompt(target) -> void:
	super._update_i2s_prompt(target)
	if _i2s_prompt_label != null and not _carry_items.is_empty():
		_i2s_prompt_label.offset_top = -184 if _range_hud != null else -209
		_i2s_prompt_label.offset_bottom = -139 if _range_hud != null else -161
		if not _mvp_free_camera and _body_pose.held and is_instance_valid(target) and target.has_method("get_canonical_item_id") and _carry_items.has(target.get_canonical_item_id()):
			_i2s_prompt_label.visible = false


func _refresh_ux0_product_hud() -> void:
	if _range_hud != null:
		_refresh_range_hud()
		return
	super._refresh_ux0_product_hud()
	if _ux0_hint_label == null or _mvp_inventory_visible or _live2_build_mode or _carry_items.is_empty():
		return
	var key: String = _body_pose.get("grip", "")
	if Grips.PROFILES.has(key):
		_ux0_hint_label.text = Grips.PROFILES[key].title + "    [T] Бросить    [Y] Передать    [G] Положить"
		if key == "lamp":
			_ux0_hint_label.text += "    [F] Свет"


# Logical positions are independent of the camera-relative render origin.
func _observer_positions(camera: Camera3D) -> PackedVector3Array:
	var eye := _flight.position if camera == _flight else _range.to_local(camera.global_position)
	var body := _range.to_local(char1_avatar_presentation.global_position)
	if _seeing_moon():
		eye = _lunar_anchor()*eye
	if _on_moon():
		body = _lunar_anchor()*body
	var target := body
	if _orbit.space or _seeing_moon() != _on_moon():
		_refresh_orbit()
		if not _orbit.frames.is_empty():
			var source := _orbit.moon_chart if _on_moon() else _orbit.earth_chart
			var dest := _orbit.moon_chart if _seeing_moon() else _orbit.earth_chart
			if _orbit.space:
				dest = _orbit.space_frame()
			target = dest.affine_inverse() * (source * body)
	return PackedVector3Array([eye,body,target])


func _observer_distance(camera: Camera3D) -> float:
	var points := _observer_positions(camera)
	return points[0].distance_to(points[2])


func _camera_climate() -> Dictionary:
	if _seeing_moon():
		return _moon_view.conditions if _moon_view != null else {}
	return earth_world.conditions


func _refresh_range_hud() -> void:
	var client = m3_multiplayer_client_runtime
	if client == null:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var peer_text := "Ожидание второго игрока"
	for id in _m3_remote_presenters:
		var remote = _m3_remote_presenters[id]
		if not is_instance_valid(remote):
			continue
		if not remote.visible:
			peer_text = "Второй игрок на Луне" if MoonSite.contains(remote._presented_planar_position.x) else "Второй игрок на Земле"
			continue
		var offset: Vector3 = camera.to_local(remote.global_position)
		var angle := rad_to_deg(atan2(offset.x, -offset.z))
		var bearing := "впереди" if absf(angle) < 25 else ("справа" if angle > 0 else "слева")
		if absf(angle) > 135:
			bearing = "позади"
		peer_text = "Игрок %s    ·    %.1f м    ·    %s" % [str(id).to_upper(), offset.length(), bearing]
		break
	var key := String(_carry_for(client.get_local_player_id()).grip)
	var item := String(Grips.PROFILES.get(key, {}).get("title", ""))
	if _pick_users.has(client.get_local_player_id()):
		item = "Топор   %.1f л" % _wood_litres if _axe else "Кирка"
	elif key == "lamp":
		item += "     F  Свет"
	_live2_connection_label.visible = _live2_connection_state != "CONNECTED"
	var seam: Dictionary = client.get_product_seam_state() if client.has_method("get_product_seam_state") else {}
	if not _last_swing.is_empty() and Time.get_ticks_msec() - _swing_at < 1450:
		var site := int(_last_swing.site)
		if _last_swing.has("notice"):
			peer_text = _last_swing.notice
		elif _last_swing.has("item"):
			var hit_key: String = _last_swing.item
			var names := {"rock":"Глыба","table":"Стол","sign":"Табличка","tape":"Лента","post":"Столбик","container":"Сундук"}
			var title: String = names.get(hit_key.get_slice("/",0),"Предмет")
			var broken: bool = _range.station.fixtures.has(hit_key) and not _range.station.fixtures[hit_key].node.visible
			if hit_key.begins_with("item/grip/"):
				title = Grips.PROFILES.get(hit_key.get_slice("/",2),{}).get("title",title)
				broken = not _carry_items.has(hit_key)
			elif hit_key.begins_with(RangeStation.PREFIX):
				broken = _live2_item_by_id(RangeStation.DEFINITION+"/"+hit_key.get_file()).is_empty()
			peer_text = title + ("   ·   Разрушено" if broken else "   ·   Попадание")
		elif site >= 0:
			var stats: Dictionary = _buildings.reports[site]
			peer_text = "%s   ·   Обломков %d   ·   Разбито %d" % [Buildings.TITLES[site],stats.removed,stats.get("crushed_parts",0)]
		else:
			peer_text = "Вне досягаемости   ·   Подойдите ближе"
	if _dig_feedback != "" and Time.get_ticks_msec() - _dig_feedback_ms < 2400:
		peer_text = _dig_feedback
	if not _on_moon() and _is_operator() and client.probe_mode >= 0:
		var n: int = client.probe_mode
		item = "Проба    %d кг   ·   %d м/с   ·   %d Дж" % [Probe.TestRange.WEIGHT[n],Probe.TestRange.SPEED[n],Probe.energy(n)]
	if Time.get_ticks_msec() < _probe_until:
		peer_text = _probe_notice
	_range_hud.in_space = _orbit.space
	_range_hud.probe_temperature = _orbit.probe.temperature_k
	_range_hud.overheated = _orbit.probe.get("overheated", false)
	_range_hud.sun_route = _orbit.destination == "sun"
	_range_hud.cruising = _cruising
	_range_hud.cruise_speed = _cruise_speed
	_range_hud.magnification = _zoom
	_range_hud.lunar = _seeing_moon()
	_range_hud.player_moon = _on_moon()
	_range_hud.show_climate(_orbit.solar if _orbit.space else _camera_climate())
	_range_hud.operator = _is_operator()
	if _mvp_spectator_enabled and not _orbit.space and not _camera_moon and absf(_flight.clearance_m) < 512.:
		client.observe_surface(_flight.position)
	_range_hud.show_surface(earth_world.surface_info, _mvp_spectator_enabled)
	_range_hud.refresh(client.get_local_player_id(), seam, peer_text, item,
		_mvp_spectator_enabled, _observer_distance(camera) if _mvp_spectator_enabled else 0.,
		_char1_third_person, _flight.speed_mps(), _flight.clearance_m)
	if _kart_view!=null:
		_range_hud.set_driver(_kart_view.mine, _kart_view._near())


func _set_mvp_spectator_enabled(enabled: bool) -> void:
	if not _mvp_free_camera:
		super._set_mvp_spectator_enabled(enabled)
		return
	if _flight == null or enabled == _mvp_spectator_enabled or char1_avatar_presentation == null:
		return
	if enabled:
		_set_mvp_inventory_visible(false)
		_automation_movement_enabled = false
		_automation_movement_intent.clear()
		_automation_jump_pending = false
		_submit_mvp_neutral_input()
		_clear_i2s_focus()
		char1_avatar_presentation.set_first_person_mode(false)
		_pick_due = 0
		_orbit.space = false
		_camera_moon = _on_moon()
		_flight_frame.position = Vector3.ZERO
		_flight.enter(char1_avatar_presentation, earth_explorer.get_camera(), _range.anchor, earth_world)
		_base_fov = _flight.fov
		_zoom = 1.
	else:
		_cruising = false
		_orbit.space = false
		_flight_frame.position = Vector3.ZERO
		char1_avatar_presentation.visible = true
		set_char1_camera_third_person(_char1_third_person)
	_mvp_spectator_enabled = enabled
	_sync_mvp_input_ownership()
	_refresh_range_hud()


func _time_frames(args: Array[String]) -> Dictionary:
	if args.size() != 2 or args[1] not in ["start","stop"]:
		return {"success":false,"error_code":"TIMING_USAGE"}
	if args[1] == "start":
		_intervals.clear()
		_peak_interval = 0
		_frame_start = Time.get_ticks_usec()
		return {"success":true,"output":"Начат замер времени кадров"}
	_frame_start = 0
	_intervals.sort()
	var n := _intervals.size()
	if n < 2:
		return {"success":false,"error_code":"INSUFFICIENT_FRAMES"}
	var report := {"frames":n,"median_ms":_intervals[n/2]*.001,
		"p95_ms":_intervals[int(n*.95)]*.001,"p99_ms":_intervals[int(n*.99)]*.001,
		"peak_altitude_m":_peak_altitude,"max_ms":_intervals[n-1]*.001,"over_50_ms":n-_intervals.bsearch(50001)}
	return {"success":true,"output":JSON.stringify(report),"details":report}


func _command_render_distance(args: Array[String]) -> Dictionary:
	if _render_distance == null:
		return {"success":false, "error_code":"RENDER_NOT_READY"}
	return _render_distance.command(args)


func _command_free_camera(args: Array[String]) -> Dictionary:
	if _flight == null or char1_avatar_presentation == null or not _m3_attached:
		return {"success": false, "error_code": "SPECTATOR_NOT_READY"}
	_refresh_orbit()
	if _orbit.frames.is_empty():
		return {"success":false,"output":"Орбитальная модель ещё не готова."}
	var op := "status" if args.is_empty() else args[0]
	match op:
		"timing": return _time_frames(args)
		"forest":
			var report := _grove.stream_status()
			return {"success":true, "details":report, "output":JSON.stringify(report)}
		"aim","fly":
			if args.size() != 2 or args[1] not in ["moon", "sun"]:
				return {"success":false,"output":"spec aim moon|sun или spec fly moon|sun"}
			_set_mvp_spectator_enabled(true)
			_aim_body(args[1], op == "fly")
		"zoom":
			if not _mvp_spectator_enabled or args.size() != 2 or args[1] not in ["1","12"]:
				return {"success":false,"output":"spec zoom 1 | spec zoom 12"}
			_set_zoom(args[1].to_float())
		"stop":
			_cruising = false
		"moon","earth":
			if args.size() > 1 and (args.size() not in [3,4] or not _valid_coordinates(args)
					or (args.size() == 4 and absf(args[3].to_float()) > 150000000.)):
				return {"success":false,"error_code":"SPECTATOR_BAD_DESTINATION","output":"spec earth|moon <lat> <lon> [height]"}
			_set_mvp_spectator_enabled(true)
			_cruising = false
			_set_zoom(1.)
			_orbit.space = false
			_flight_frame.position = Vector3.ZERO
			_camera_moon = op == "moon"
			_flight.position = Vector3(-30,8,6) if _camera_moon else Vector3(-5,7,5)
			_flight.basis = Basis(Vector3.RIGHT,-.33)
			if _camera_moon:
				if args.size() >= 3:
					var altitude := args[3].to_float() if args.size() == 4 else 6.
					var site: Transform3D = m3_multiplayer_client_runtime.moon_soil.map.geographic(
						args[1].to_float(),args[2].to_float(),altitude)
					_flight.transform = site * Transform3D(Basis(Vector3.RIGHT,-1.2),Vector3.ZERO)
				_flight.transform = _lunar_anchor().affine_inverse()*_flight.transform
			elif args.size() >= 3:
				var xy := EarthChart.geographic(args[1].to_float(),args[2].to_float())
				var map = m3_multiplayer_client_runtime.earth_soil.map
				var height := args[3].to_float() if args.size() == 4 else 300.
				_flight.transform = Transform3D(map.basis(xy.x,xy.y)*Basis(Vector3.RIGHT,-.52),
					map.point(xy.x,height,xy.y))
			if _camera_moon:
				_flight.clearance_m = m3_multiplayer_client_runtime.moon_soil.map.distance(_lunar_anchor()*_flight.position)
			else:
				_flight._update_clearance()
			_cross_space()
		"speed":
			if args.size() != 2 or not args[1].is_valid_float() or not is_finite(args[1].to_float()) or args[1].to_float() < FreeCamera.MIN_SPEED or args[1].to_float() > FreeCamera.MAX_SPEED:
				return {"success":false,"output":"spec speed <м/с>   0.28125 … 149597870700"}
			_set_mvp_spectator_enabled(true)
			_cruising = false
			_flight.set_speed_mps(args[1].to_float())
		"on", "off":
			_set_mvp_spectator_enabled(op == "on")
		"move":
			if not _mvp_spectator_enabled or args.size() != 4:
				return {"success": false, "error_code": "SPECTATOR_MOVE_REQUIRES_ACTIVE_CAMERA_AND_XYZ"}
			for axis in args.slice(1):
				if not axis.is_valid_float() or not is_finite(axis.to_float()) or absf(axis.to_float()) > FreeCamera.MAX_SPEED:
					return {"success": false, "error_code": "SPECTATOR_BAD_DISTANCE"}
			_cruising = false
			_manual_flight(0., Vector3(args[1].to_float(), args[2].to_float(), args[3].to_float()))
			# travel() computes Earth clearance. Report the actual lunar height
			# even before the next frame updates the floating render origin.
			if _camera_moon:
				_flight.clearance_m = m3_multiplayer_client_runtime.moon_soil.map.distance(_lunar_anchor()*_flight.position)
		"status": pass
		_: return {"success": false, "error_code": "SPECTATOR_UNKNOWN_ACTION"}
	var active := get_viewport().get_camera_3d()
	# Report the same coordinates as tp. A render-origin shift during a terrain
	# reset can perturb a world-to-local round trip even for a parked camera.
	var points := _observer_positions(active)
	var camera := points[0]
	var body := points[1]
	var body_chart := _orbit.moon_chart if _on_moon() else _orbit.earth_chart
	var body_root := body_chart * body
	var details := {"active": _mvp_spectator_enabled and active == _flight,
		"body_root_m":_vector_to_array(body_root),
		"moon_root_m":_vector_to_array(_orbit.frames.moon.origin),
		"body_from_earth_m":_vector_to_array(body_root - _orbit.frames.earth.origin),
		"cruising":_cruising,"zoom":_zoom,"fov":_flight.fov,
		"moon_distance_m":_moon_distance(active),"moon_center_m":_moon_vector(active).length(),
		"view_world":"space" if _orbit.space else ("moon" if _seeing_moon() else "earth"),
		"solar":_orbit.solar if _orbit.space else {}, "thermal_probe":_orbit.probe if _orbit.space else {},
		"moon_orbit_m":_orbit.frames.moon.origin.distance_to(_orbit.frames.earth.origin),
		"player_world":"moon" if _on_moon() else "earth",
		"teleport": m3_multiplayer_client_runtime.last_teleport,
		"forward": _vector_to_array(-_flight.basis.z), "up": _vector_to_array(_flight.basis.y),
		"body": _vector_to_array(body), "camera": _vector_to_array(camera),
		"third_person": _char1_third_person, "posts": _range.post_count, "fixture_damage": _range.station.damage,
		"body_visible": char1_avatar_presentation.is_visible_in_tree(),
		"speed_mps": _cruise_speed if _cruising else _flight.speed_mps(), "clearance_m": _flight.clearance_m,
		"distance_m": camera.distance_to(points[2])}
	return {"success": true, "details": details, "output": JSON.stringify(details)}


# Pointer capture alone cannot protect the body. Block command palette and
# automation actions too, while retaining read-only avatar and network reports.
func _register_command(registry, owner_id: String, definition: Dictionary, callback: Callable) -> void:
	if _mvp_free_camera and (definition.get("category") in ["inventory", "construction", "gameplay"]
			or definition.id in ["player.interact", "player.flashlight.toggle", "character.avatar.set",
				"character.camera.toggle", "earth.teleport.biome", "space.teleport.body", "space.frame.set"]):
		super._register_command(registry, owner_id, definition, _command_body_action.bind(callback))
	else:
		super._register_command(registry, owner_id, definition, callback)


func _kart_status(_args: Array[String]) -> Dictionary:
	if _kart_view==null:
		return {"success":false,"error_code":"KART_NOT_READY"}
	return _kart_view.report()


func _workshop_command(args: Array[String]) -> Dictionary:
	if _workshop==null or _mvp_spectator_enabled:
		return {"success":false,"error_code":"WORKSHOP_NOT_READY"}
	return _workshop.command(args)


func _command_body_action(args: Array[String], callback: Callable) -> Dictionary:
	if _kart_view!=null and _kart_view.mine:
		return {"success":false,"error_code":"KART_DRIVING"}
	if _mvp_spectator_enabled:
		return _spectator_blocked()
	return callback.call(args)


func _spectator_blocked() -> Dictionary:
	return {"success": false, "error_code": "SPECTATOR_ACTIVE", "output": "F3 — вернуться в тело"}


func _can_view_world() -> bool:
	return _m3_attached and m3_multiplayer_client_runtime != null and _is_operator()


func _command_admin_view(args: Array[String], layer: String) -> Dictionary:
	if not _can_view_world() or not is_instance_valid(_range):
		return {"success":false,"error_code":"FORBIDDEN","output":"Только для администратора Earth"}
	if not is_instance_valid(_admin_view):
		_admin_view = AdminView.new()
		_admin_view.allowed = _can_view_world
		_admin_view.append_gameplay = _append_gameplay_shapes
		if _moon_view != null:
			_admin_view.moon_mesh = _moon_view.mesh
		_admin_view.lunar = _seeing_moon()
		var frame = _moon_view if _admin_view.lunar else _range
		frame.add_child(_admin_view)
	return _admin_view.command(args,layer)


func _append_gameplay_shapes(points: PackedVector3Array, bounds: AABB, boxes: Array[AABB]) -> void:
	const Motion = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
	if not _admin_view.lunar and _kart_view != null:
		_kart_view.append_debug(points,bounds)
	var players := _m3_remote_presenters.values()
	if _on_moon() == _admin_view.lunar:
		players.append(char1_avatar_presentation)
	for body in players:
		if not is_instance_valid(body) or not body.is_inside_tree():
			continue
		if body != char1_avatar_presentation and MoonSite.contains(body._presented_planar_position.x) != _admin_view.lunar:
			continue
		var feet: Vector3 = _admin_view.to_local(body.global_position)
		var radius := Motion.BODY_RADIUS_M
		var box := AABB(feet-Vector3(radius,0,radius),Vector3(radius*2,Motion.HEAD_M,radius*2))
		if bounds.intersects(box):
			boxes.append(box)
