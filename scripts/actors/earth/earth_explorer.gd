extends Node3D

const SpatialRefScript = preload(
	"res://scripts/simulation/spatial/spatial_ref.gd"
)

const MOUSE_SENSITIVITY: float = 0.00110
const ROLL_SPEED: float = 1.35
const MIN_SPEED: float = 1.0
const MAX_SPEED: float = 250_000_000.0
const SPACE_CAMERA_FAR_M: float = 900_000_000.0
const NETWORK_SURFACE_PITCH_LIMIT_RAD: float = 1.48352986419518 # 85 degrees

var earth_world
var celestial_system
var moon_world
var camera: Camera3D
var active: bool = false
var movement_speed: float = 900.0
# Canonical state is expressed in reference_frame_id. The Node itself always
# stays at the local render origin and only carries observer-frame orientation.
var reference_frame_id: String = "sol.barycentric"
var frame_position: Vector3 = Vector3.ZERO
var orientation := Basis.IDENTITY
var linear_velocity_mps: Vector3 = Vector3.ZERO
var angular_velocity_rps: Vector3 = Vector3.ZERO
var network_replica_mode: bool = false
var _network_surface_yaw: float = 0.0
var _network_surface_pitch: float = 0.0
var _network_surface_view_initialized: bool = false


func setup(
	earth_reference,
	celestial_reference = null,
	moon_reference = null
) -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	earth_world = earth_reference
	celestial_system = celestial_reference
	moon_world = moon_reference
	if celestial_system != null:
		reference_frame_id = celestial_system.get_root_frame_id()
	camera = Camera3D.new()
	camera.name = "SharedSpaceSpectatorCamera"
	camera.current = false
	camera.near = 0.20
	camera.far = SPACE_CAMERA_FAR_M
	camera.fov = 72.0
	add_child(camera)
	set_physics_process(false)
	set_process_unhandled_input(false)


func activate(direction: Vector3, altitude_m: float = 450.0) -> void:
	active = true
	teleport_to_direction(direction, altitude_m)
	camera.current = true
	set_physics_process(true)
	set_process_unhandled_input(true)
	_update_camera_clipping()


func activate_at_space_position(
	space_position: Vector3,
	basis_value: Basis = Basis.IDENTITY
) -> void:
	if celestial_system == null:
		return
	activate_at_spatial_ref(celestial_system.create_spatial_ref(
		celestial_system.get_root_frame_id(),
		space_position,
		basis_value
	))


func activate_at_spatial_ref(spatial_ref: Dictionary) -> void:
	if celestial_system == null or not SpatialRefScript.is_valid(spatial_ref):
		return
	var frame_id: String = String(spatial_ref.get("frame_id", ""))
	if not celestial_system.has_frame(frame_id):
		return
	active = true
	reference_frame_id = frame_id
	frame_position = SpatialRefScript.get_position(spatial_ref)
	orientation = SpatialRefScript.get_basis(spatial_ref).orthonormalized()
	linear_velocity_mps = SpatialRefScript.get_linear_velocity(spatial_ref)
	angular_velocity_rps = SpatialRefScript.get_angular_velocity(spatial_ref)
	global_transform = Transform3D(orientation, Vector3.ZERO)
	camera.current = true
	set_physics_process(true)
	set_process_unhandled_input(true)
	reset_physics_interpolation()
	_update_camera_clipping()


func deactivate() -> void:
	active = false
	camera.current = false
	set_physics_process(false)
	set_process_unhandled_input(false)


func set_network_replica_mode(enabled: bool) -> void:
	var was_enabled: bool = network_replica_mode
	network_replica_mode = enabled
	if enabled and not was_enabled:
		_sync_network_surface_view_from_orientation()
	elif not enabled:
		_network_surface_view_initialized = false
	# The server owns spectator translation while attached, but presentation is
	# still local. Keep mouse-look enabled so a graphical network client remains
	# an interactive observer instead of becoming a static camera.
	set_physics_process(active and not enabled)
	set_process_unhandled_input(active)


func is_network_replica_mode() -> bool:
	return network_replica_mode


func teleport_to_direction(direction_value: Vector3, altitude_m: float = 450.0) -> void:
	teleport_to_body_surface("earth", direction_value, altitude_m)


func teleport_to_body_surface(
	body_id: String,
	direction_value: Vector3,
	altitude_m: float = 450.0
) -> void:
	if celestial_system == null:
		return
	var direction: Vector3 = direction_value.normalized()
	var body_local_surface: Vector3
	if body_id == "earth" and earth_world != null:
		earth_world.prepare_surface_region(direction, false)
		body_local_surface = earth_world.get_surface_point(direction)
	elif body_id == "moon" and moon_world != null:
		moon_world.prepare_surface_region(direction, false)
		body_local_surface = moon_world.get_surface_point(direction)
	else:
		body_local_surface = direction * celestial_system.get_body_radius(body_id)
	reference_frame_id = celestial_system.get_body_fixed_frame_id(body_id)
	frame_position = body_local_surface + direction * altitude_m
	orientation = _surface_orientation(direction)
	linear_velocity_mps = Vector3.ZERO
	angular_velocity_rps = Vector3.ZERO
	global_transform = Transform3D(orientation, Vector3.ZERO)
	reset_physics_interpolation()
	_update_camera_clipping()


# At the poles a direction alone cannot recover the player's meridian.
var _replica_east := Vector3.ZERO


func apply_network_replica_pose(
	direction_value: Vector3,
	altitude_m: float,
	chart_east := Vector3.ZERO
) -> void:
	if celestial_system == null or earth_world == null:
		return
	# Replica snapshots arrive at the normal M3 cadence. Do not use the teleport
	# path here: it eagerly rebuilds a terrain region and would turn every
	# snapshot into a multi-second render stall. EarthWorld's ordinary
	# update_for_view path owns streaming and recentering.
	var direction: Vector3 = direction_value.normalized()
	var earth_frame_id: String = celestial_system.get_body_fixed_frame_id("earth")
	var local_view_orientation := Basis.IDENTITY
	var preserve_local_view: bool = (
		reference_frame_id == earth_frame_id
		and frame_position.length_squared() > 1.0
	)
	if preserve_local_view and not (network_replica_mode and _network_surface_view_initialized):
		var previous_direction: Vector3 = frame_position.normalized()
		local_view_orientation = (
			_surface_orientation(previous_direction).inverse() * orientation
		).orthonormalized()
	_replica_east = chart_east
	reference_frame_id = earth_frame_id
	frame_position = earth_world.get_surface_point(direction) + direction * altitude_m
	var target_surface_orientation: Basis = _surface_orientation(direction)
	if network_replica_mode and _network_surface_view_initialized:
		orientation = _compose_network_surface_view(
			direction,
			_network_surface_yaw,
			_network_surface_pitch
		)
	else:
		orientation = (
			(target_surface_orientation * local_view_orientation).orthonormalized()
			if preserve_local_view
			else target_surface_orientation
		)
	linear_velocity_mps = Vector3.ZERO
	angular_velocity_rps = Vector3.ZERO
	global_transform = Transform3D(orientation, Vector3.ZERO)
	reset_physics_interpolation()
	_update_camera_clipping()
	set_network_replica_mode(true)


func set_network_surface_view(yaw: float, pitch: float = 0.0) -> Dictionary:
	if not network_replica_mode:
		return {"success": false, "error_code": "NETWORK_SURFACE_VIEW_REQUIRES_REPLICA_MODE"}
	if frame_position.length_squared() < 1.0:
		return {"success": false, "error_code": "NETWORK_SURFACE_VIEW_POSITION_NOT_READY"}
	if is_nan(yaw) or is_inf(yaw) or is_nan(pitch) or is_inf(pitch):
		return {"success": false, "error_code": "NETWORK_SURFACE_VIEW_INVALID_ANGLE"}
	_network_surface_yaw = wrapf(yaw, -PI, PI)
	_network_surface_pitch = clampf(
		pitch,
		-NETWORK_SURFACE_PITCH_LIMIT_RAD,
		NETWORK_SURFACE_PITCH_LIMIT_RAD
	)
	_network_surface_view_initialized = true
	orientation = _compose_network_surface_view(
		frame_position.normalized(),
		_network_surface_yaw,
		_network_surface_pitch
	)
	return {
		"success": true,
		"error_code": "",
		"details": {
			"yaw": _network_surface_yaw,
			"pitch": _network_surface_pitch,
		},
	}


func get_surface_relative_yaw() -> float:
	if network_replica_mode and _network_surface_view_initialized:
		return _network_surface_yaw
	# M3 movement is simulated in a flat server-owned tangent plane. Convert the
	# local camera's Earth-relative heading back into that plane so WASD remains
	# aligned with what the player sees while the authoritative state stays 2D.
	if frame_position.length_squared() < 1.0:
		return 0.0
	var surface_basis: Basis = _surface_orientation(frame_position.normalized())
	var local_basis: Basis = (surface_basis.inverse() * orientation).orthonormalized()
	var local_forward: Vector3 = -local_basis.z
	local_forward.y = 0.0
	if local_forward.length_squared() < 0.000001:
		return 0.0
	local_forward = local_forward.normalized()
	return atan2(local_forward.x, -local_forward.z)


func set_reference_frame(target_frame_id: String, preserve_world_state: bool = true) -> bool:
	if celestial_system == null or not celestial_system.has_frame(target_frame_id):
		return false
	if target_frame_id == reference_frame_id:
		return true
	if preserve_world_state:
		var converted: Dictionary = celestial_system.transform_spatial_ref(
			get_spatial_ref(),
			target_frame_id
		)
		if converted.is_empty():
			return false
		frame_position = SpatialRefScript.get_position(converted)
		orientation = SpatialRefScript.get_basis(converted).orthonormalized()
		linear_velocity_mps = SpatialRefScript.get_linear_velocity(converted)
		angular_velocity_rps = SpatialRefScript.get_angular_velocity(converted)
	reference_frame_id = target_frame_id
	if network_replica_mode:
		_sync_network_surface_view_from_orientation()
	global_transform = Transform3D(orientation, Vector3.ZERO)
	reset_physics_interpolation()
	return true


func _physics_process(delta: float) -> void:
	if not active:
		return
	var input_vector := Input.get_vector(
		"move_left",
		"move_right",
		"move_forward",
		"move_back"
	)
	var vertical: float = (
		Input.get_action_strength("move_up")
		- Input.get_action_strength("move_down")
	)
	var direction := (
		orientation.x * input_vector.x
		+ (-orientation.z) * -input_vector.y
		+ orientation.y * vertical
	)
	if direction.length_squared() > 1.0:
		direction = direction.normalized()
	var actual_speed: float = movement_speed
	if Input.is_action_pressed("boost"):
		actual_speed *= 12.0
	linear_velocity_mps = direction * actual_speed
	frame_position += linear_velocity_mps * delta

	var roll_input: float = (
		Input.get_action_strength("roll_right")
		- Input.get_action_strength("roll_left")
	)
	if absf(roll_input) > 0.001:
		var forward_axis: Vector3 = (-orientation.z).normalized()
		orientation = (
			Basis(forward_axis, -roll_input * ROLL_SPEED * delta)
			* orientation
		).orthonormalized()
	if Input.is_action_just_pressed("level_horizon"):
		level_to_horizon()
	global_transform = Transform3D(orientation, Vector3.ZERO)
	_update_camera_clipping()


func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if network_replica_mode and event.is_action_pressed("level_horizon"):
		level_to_horizon()
		global_transform = Transform3D(orientation, Vector3.ZERO)
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var yaw_delta: float = -event.relative.x * MOUSE_SENSITIVITY
		var pitch_delta: float = -event.relative.y * MOUSE_SENSITIVITY
		if network_replica_mode:
			_apply_network_surface_mouse_look(yaw_delta, pitch_delta)
		else:
			orientation = Basis(orientation.y.normalized(), yaw_delta) * orientation
			orientation = Basis(orientation.x.normalized(), pitch_delta) * orientation
			orientation = orientation.orthonormalized()
		global_transform = Transform3D(orientation, Vector3.ZERO)
	if event is InputEventMouseButton and event.pressed and not network_replica_mode:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			movement_speed = clampf(movement_speed * 2.0, MIN_SPEED, MAX_SPEED)
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			movement_speed = clampf(movement_speed * 0.5, MIN_SPEED, MAX_SPEED)
			get_viewport().set_input_as_handled()


func _apply_network_surface_mouse_look(yaw_delta: float, pitch_delta: float) -> void:
	if frame_position.length_squared() < 1.0:
		return
	if not _network_surface_view_initialized:
		_sync_network_surface_view_from_orientation()
	if not _network_surface_view_initialized:
		return
	_network_surface_yaw = wrapf(_network_surface_yaw + yaw_delta, -PI, PI)
	_network_surface_pitch = clampf(
		_network_surface_pitch + pitch_delta,
		-NETWORK_SURFACE_PITCH_LIMIT_RAD,
		NETWORK_SURFACE_PITCH_LIMIT_RAD
	)
	orientation = _compose_network_surface_view(
		frame_position.normalized(),
		_network_surface_yaw,
		_network_surface_pitch
	)


func _sync_network_surface_view_from_orientation() -> void:
	if frame_position.length_squared() < 1.0:
		_network_surface_yaw = 0.0
		_network_surface_pitch = 0.0
		_network_surface_view_initialized = false
		return
	var surface_basis: Basis = _surface_orientation(frame_position.normalized())
	var local_basis: Basis = (surface_basis.inverse() * orientation).orthonormalized()
	var local_forward: Vector3 = (-local_basis.z).normalized()
	_network_surface_pitch = clampf(
		asin(clampf(local_forward.y, -1.0, 1.0)),
		-NETWORK_SURFACE_PITCH_LIMIT_RAD,
		NETWORK_SURFACE_PITCH_LIMIT_RAD
	)
	var horizontal_forward := Vector3(local_forward.x, 0.0, local_forward.z)
	if horizontal_forward.length_squared() < 0.000001:
		horizontal_forward = Vector3(0.0, 0.0, -1.0)
	horizontal_forward = horizontal_forward.normalized()
	_network_surface_yaw = atan2(horizontal_forward.x, -horizontal_forward.z)
	_network_surface_view_initialized = true


func _compose_network_surface_view(
	direction: Vector3,
	yaw: float,
	pitch: float
) -> Basis:
	var surface_up: Vector3 = direction.normalized()
	var base_forward: Vector3 = (-_surface_orientation(surface_up).z).normalized()
	var horizontal_forward: Vector3 = (Basis(surface_up, yaw) * base_forward).normalized()
	var right: Vector3 = horizontal_forward.cross(surface_up).normalized()
	var forward: Vector3 = (
		horizontal_forward * cos(pitch)
		+ surface_up * sin(pitch)
	).normalized()
	var camera_up: Vector3 = right.cross(forward).normalized()
	return Basis(right, camera_up, -forward).orthonormalized()


func level_to_horizon() -> void:
	if network_replica_mode and frame_position.length_squared() > 1.0:
		if not _network_surface_view_initialized:
			_sync_network_surface_view_from_orientation()
		if _network_surface_view_initialized:
			_network_surface_pitch = 0.0
			orientation = _compose_network_surface_view(
				frame_position.normalized(),
				_network_surface_yaw,
				0.0
			)
			return
	if celestial_system == null:
		return
	var nearest_body_id: String = get_nearest_body_id()
	if nearest_body_id.is_empty():
		return
	var body_center_in_frame: Vector3 = celestial_system.transform_point(
		Vector3.ZERO,
		celestial_system.get_body_fixed_frame_id(nearest_body_id),
		reference_frame_id
	)
	var radial: Vector3 = frame_position - body_center_in_frame
	if radial.length_squared() < 1.0:
		return
	var radial_up: Vector3 = radial.normalized()
	var forward: Vector3 = (-orientation.z).normalized()
	var right: Vector3 = forward.cross(radial_up)
	if right.length_squared() < 0.000001:
		right = orientation.x.slide(forward)
	if right.length_squared() < 0.000001:
		return
	right = right.normalized()
	var corrected_up: Vector3 = right.cross(forward).normalized()
	orientation = Basis(right, corrected_up, -forward).orthonormalized()


func look_at_body(body_id: String) -> void:
	if celestial_system == null:
		return
	var target_in_frame: Vector3 = celestial_system.transform_point(
		Vector3.ZERO,
		celestial_system.get_body_fixed_frame_id(body_id),
		reference_frame_id
	)
	var forward: Vector3 = target_in_frame - frame_position
	if forward.length_squared() < 1.0:
		return
	forward = forward.normalized()
	var up_hint: Vector3 = orientation.y.normalized()
	var right: Vector3 = forward.cross(up_hint)
	if right.length_squared() < 0.000001:
		right = forward.cross(Vector3.UP)
	if right.length_squared() < 0.000001:
		right = forward.cross(Vector3.RIGHT)
	right = right.normalized()
	var corrected_up: Vector3 = right.cross(forward).normalized()
	orientation = Basis(right, corrected_up, -forward).orthonormalized()
	if network_replica_mode:
		_sync_network_surface_view_from_orientation()
	global_transform = Transform3D(orientation, Vector3.ZERO)


func get_orientation_in_frame(target_frame_id: String) -> Basis:
	if target_frame_id == reference_frame_id or celestial_system == null:
		return orientation
	return (
		celestial_system.get_relative_basis(reference_frame_id, target_frame_id)
		* orientation
	).orthonormalized()


func _surface_orientation(direction: Vector3) -> Basis:
	var east: Vector3 = Vector3.UP.cross(direction)
	if _replica_east != Vector3.ZERO and network_replica_mode:
		east = _replica_east.slide(direction)
	if east.length_squared() < 0.000001:
		east = Vector3.RIGHT.cross(direction)
	east = east.normalized()
	var forward: Vector3 = direction.cross(east).normalized()
	return Basis(east, direction, -forward).orthonormalized()


func _update_camera_clipping() -> void:
	if camera == null:
		return
	var nearest_surface_distance: float = INF
	if celestial_system != null:
		var root_position: Vector3 = get_world_position()
		for body_id in celestial_system.get_body_ids():
			nearest_surface_distance = minf(
				nearest_surface_distance,
				absf(celestial_system.get_surface_distance(body_id, root_position))
			)
	if network_replica_mode and OS.get_environment("DWS_EARTH_MVP") == "1":
		# Surface distance can be thousands of kilometres inside a shaft.
		# Keep the near plane in front of the hands, as at the surface.
		camera.near = 0.10
	elif nearest_surface_distance < 10_000.0:
		camera.near = 0.18
	elif nearest_surface_distance < 1_000_000.0:
		camera.near = clampf(nearest_surface_distance * 0.00012, 0.5, 120.0)
	else:
		camera.near = clampf(nearest_surface_distance * 0.00002, 120.0, 20_000.0)
	camera.far = SPACE_CAMERA_FAR_M


func get_nearest_body_id() -> String:
	if celestial_system == null:
		return ""
	return celestial_system.get_nearest_body_id(get_world_position())


func get_world_position() -> Vector3:
	if celestial_system == null:
		return frame_position
	return celestial_system.transform_point(
		frame_position,
		reference_frame_id,
		celestial_system.get_root_frame_id()
	)


func get_spatial_ref() -> Dictionary:
	if celestial_system == null:
		return SpatialRefScript.create(
			reference_frame_id,
			frame_position,
			orientation,
			linear_velocity_mps,
			angular_velocity_rps
		)
	return celestial_system.create_spatial_ref(
		reference_frame_id,
		frame_position,
		orientation,
		linear_velocity_mps,
		angular_velocity_rps
	)


func get_reference_frame_id() -> String:
	return reference_frame_id


func get_frame_position() -> Vector3:
	return frame_position


func get_movement_speed() -> float:
	return movement_speed


func get_camera() -> Camera3D:
	return camera
