class_name EarthLocalAvatarPresenter
extends Node3D

const Contract = preload("res://scripts/characters/avatar/avatar_contract.gd")
const Host = preload(
	"res://scripts/characters/avatar/player_avatar_host.gd"
)
const Bootstrap = preload(
	"res://scripts/characters/runtime/production_avatar_bootstrap.gd"
)
const Projector = preload(
	"res://scripts/app/earth_surface_render_projector.gd"
)

var range_clearance: Callable
var _earth_world
var _earth_explorer
var _host
var _shovel := preload("res://scripts/characters/earth_shovel_motion.gd").new()
var _projection_updates := 0
var _motion_updates := 0
var _network_motion_updates := 0
var _last_error_code := ""
var _network_record_seen := false
var _first_person_mode := true
var _forward_m := 0.0
var _eye_height_m := 1.62
var _visual_vertical_offset_m := -1.62

func setup(
	earth_world,
	earth_explorer,
	initial_character_id: String = ""
) -> Dictionary:
	if earth_world == null or earth_explorer == null:
		return Contract.failure("CHAR1_EARTH_DEPENDENCY_MISSING")
	_earth_world = earth_world
	_earth_explorer = earth_explorer
	var runtime: Dictionary = Bootstrap.create_runtime()
	if not bool(runtime.get("success", false)):
		return runtime
	_host = Host.new()
	_host.name = "PlayerAvatarHost"
	add_child(_host)
	var details: Dictionary = runtime.get("details", {})
	var host_setup: Dictionary = _host.setup(
		details.get("catalog"),
		details.get("providers"),
		initial_character_id,
		true
	)
	if not bool(host_setup.get("success", false)):
		_host.queue_free()
		_host = null
		return host_setup
	_host.set_first_person_mode(_first_person_mode)
	_refresh_definition_projection_options()
	refresh_projection()
	return Contract.success({
		"character_id": _host.get_active_character_id(),
		"first_person_mode": true,
	})

func apply_player_record(record: Dictionary) -> Dictionary:
	if _host == null:
		return Contract.failure("CHAR1_AVATAR_HOST_NOT_READY")
	var velocity: Dictionary = Dictionary(record.get("velocity", {}))
	var state := {
		"schema": Contract.MOTION_SCHEMA,
		"velocity": {
			"x": float(velocity.get("x", 0.0)),
			"y": float(velocity.get("y", 0.0)),
			"z": float(velocity.get("z", 0.0)),
		},
		"grounded": absf(float(velocity.get("y", 0.0))) < 0.05,
		"facing_yaw": 0.0,
		"state_revision": maxi(0, int(record.get("state_revision", 0))),
	}
	var result: Dictionary = _host.apply_motion_state(state)
	if bool(result.get("success", false)):
		_motion_updates += 1
		_network_motion_updates += 1
		_network_record_seen = true
	else:
		_last_error_code = String(
			result.get("error_code", "CHAR1_MOTION_REJECTED")
		)
	return result

func apply_explorer_motion() -> Dictionary:
	if _network_record_seen or _host == null or _earth_explorer == null:
		return Contract.success({"skipped": true})
	var velocity_value = _earth_explorer.get("linear_velocity_mps")
	var velocity: Vector3 = (
		velocity_value
		if velocity_value is Vector3
		else Vector3.ZERO
	)
	var state := {
		"schema": Contract.MOTION_SCHEMA,
		"velocity": {
			"x": velocity.x,
			"y": velocity.y,
			"z": velocity.z,
		},
		"grounded": true,
		"facing_yaw": 0.0,
		"state_revision": _motion_updates,
	}
	var result: Dictionary = _host.apply_motion_state(state)
	if bool(result.get("success", false)):
		_motion_updates += 1
	else:
		_last_error_code = String(
			result.get("error_code", "CHAR1_MOTION_REJECTED")
		)
	return result

func refresh_projection() -> void:
	if (
		_earth_world == null
		or _earth_explorer == null
		or _host == null
	):
		return
	var canonical_position: Vector3 = (
		_earth_explorer.get_frame_position()
	)
	if canonical_position.length_squared() < 0.000001:
		return
	var anchor := Projector.create_surface_anchor(
		canonical_position,
		_visual_vertical_offset_m
	)
	transform = Projector.project_anchor(
		anchor,
		_earth_world.get_render_origin(),
		_earth_world.basis
	)
	# Host +Z follows the live tangent heading. Pitch never tips the feet.
	# The eye rig is visual only. Keep the surface anchor and aim orientation.
	var forward := Vector3.FORWARD.rotated(Vector3.UP, _earth_explorer.get_surface_relative_yaw())
	var camera: Camera3D
	if _earth_explorer.has_method("get_camera"):
		camera = _earth_explorer.get_camera()
		if camera != null:
			var look := global_basis.inverse() * -camera.global_basis.z
			look.y = 0.0
			if look.length_squared() > 0.000001:
				forward = look.normalized()
	_host.rotation.y = atan2(forward.x, forward.z)
	if camera != null:
		if _first_person_mode:
			var offset: Vector3 = _host.view_offset() + Vector3.BACK * _forward_m
			var desired: Vector3 = _host.to_global(Vector3.UP * _eye_height_m + offset)
			# Sweep the complete pose from inside the torso, including crouch
			# and landing. Enclose every near-plane corner at any yaw/pitch.
			var origin: Vector3 = _host.to_global(Vector3.UP * 1.60)
			var half_size := camera.get_camera_projection().get_viewport_half_extents()
			var radius := Vector3(half_size.x, half_size.y, camera.near).length()
			if range_clearance.is_valid():
				# Leave the near plane inside the 16 cm head clearance,
				# even in ultrawide windows.
				if radius > 0.145:
					camera.near *= 0.145 / radius
					radius = 0.145
				desired = range_clearance.call(origin, desired, radius)
			camera.global_position = _limit_eye(origin, desired, radius)
		else:
			camera.position = Vector3.ZERO
	_projection_updates += 1

var _eye_sphere := SphereShape3D.new()


func _limit_eye(origin: Vector3, desired: Vector3, radius: float) -> Vector3:
	if origin.is_equal_approx(desired) or not is_inside_tree():
		return origin
	_eye_sphere.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _eye_sphere
	query.transform.origin = origin
	query.motion = desired - origin
	var space := get_world_3d().direct_space_state
	var fraction := space.cast_motion(query)[0]
	return origin.lerp(desired, fraction)


func swing_shovel(elapsed_ms: int = 0) -> void:
	_shovel.swing(elapsed_ms)


func set_body_pose(pose: Dictionary) -> void:
	if _host != null:
		_host.set_body_pose(_shovel.apply(pose))


func switch_avatar(character_id: String) -> Dictionary:
	if _host == null:
		return Contract.failure("CHAR1_AVATAR_HOST_NOT_READY")
	var result: Dictionary = _host.switch_avatar(character_id)
	if bool(result.get("success", false)):
		_refresh_definition_projection_options()
		refresh_projection()
	else:
		_last_error_code = String(
			result.get("error_code", "CHAR1_AVATAR_SWAP_FAILED")
		)
	return result

func get_character_ids() -> Array[String]:
	if _host == null:
		return []
	var report: Dictionary = _host.create_report()
	var ids: Array[String] = []
	for value in report.get("catalog", {}).get("character_ids", []):
		ids.append(String(value))
	return ids

func get_active_character_id() -> String:
	return (
		_host.get_active_character_id()
		if _host != null
		else ""
	)

func set_first_person_mode(enabled: bool) -> void:
	_first_person_mode = enabled
	if _host != null:
		_host.set_first_person_mode(enabled)
	_refresh_definition_projection_options()
	refresh_projection()

static func resolve_visual_vertical_offset(
	definition: Dictionary,
	first_person_mode: bool
) -> float:
	if first_person_mode:
		return -float(definition.get("eye_height_m", 1.62))
	return float(definition.get("visual_vertical_offset_m", -0.85))

func _refresh_definition_projection_options() -> void:
	if _host == null:
		return
	var definition: Dictionary = _host.get_active_definition()
	_forward_m = float(definition.get("first_person_forward_m", 0.0))
	_eye_height_m = float(definition.get("eye_height_m", 1.62))
	_visual_vertical_offset_m = resolve_visual_vertical_offset(
		definition,
		_first_person_mode
	)

func shutdown() -> void:
	if _host != null:
		_host.shutdown()

func create_report() -> Dictionary:
	return {
		"schema": "planet_simulator.earth_local_avatar_presenter.v1",
		"active_character_id": get_active_character_id(),
		"first_person_mode": _first_person_mode,
		"local_body_visible": _host.visible if _host != null else false,
		"eye_height_m": _eye_height_m,
		"visual_vertical_offset_m": _visual_vertical_offset_m,
		"projection_updates": _projection_updates,
		"motion_updates": _motion_updates,
		"network_motion_updates": _network_motion_updates,
		"network_record_seen": _network_record_seen,
		"last_error_code": _last_error_code,
		"host": _host.create_report() if _host != null else {},
	}
