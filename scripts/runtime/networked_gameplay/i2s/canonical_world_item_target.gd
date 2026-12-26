extends Area3D

const Materials = preload("res://scripts/world/earth/earth_item_materials.gd")
const Grips = preload("res://scripts/characters/grip_profiles.gd")
const Visual = preload("res://scripts/characters/providers/grip_visual.gd")
const Support = preload("res://scripts/world/earth/earth_grip_support.gd")
const Station = preload("res://scripts/world/earth/earth_station.gd")
var _chest: Node3D
var _tag: Label3D
var _soil
var _anchor := Transform3D.IDENTITY
var _height := 0.0
var _settled := 0.0
var _speed := 0.0
var _carry_visual: Node3D
var _launch_ms := 0
var _flight_time := 1.0
var flight_frames := 0
var _profile := ""
const INTERACTABLE_GROUP: StringName = &"world_interactable"
const INTERACTION_COLLISION_LAYER := 1 << 19
const RESULT_SCHEMA := "planet_simulator.i2s_world_item_target_result.v1"

var canonical_item_id: String = ""
var canonical_definition_id: String = ""
var canonical_quantity: int = 0
var external_container_id: String = ""
var _runtime
var _mesh_instance: MeshInstance3D
var _collision_shape: CollisionShape3D


func setup(runtime_reference, item_record: Dictionary, container_id: String = "") -> Dictionary:
	if runtime_reference == null or not runtime_reference.has_method("interact_world_item"):
		return _failure("I2S_INTERACTION_RUNTIME_REQUIRED")
	_runtime = runtime_reference
	# Presentation hit testing must never become gameplay collision. An Area3D
	# on a dedicated high layer lets the client ray-query it without blocking the
	# CharacterBody or changing any canonical physics/authority surface.
	collision_layer = INTERACTION_COLLISION_LAYER
	collision_mask = 0
	monitoring = false
	if not is_in_group(INTERACTABLE_GROUP):
		add_to_group(INTERACTABLE_GROUP)
	_ensure_nodes()
	return apply_canonical_record(item_record, container_id)


func apply_canonical_record(item_record: Dictionary, container_id: String = "") -> Dictionary:
	var next_item_id := String(item_record.get("item_id", "")).strip_edges().to_lower()
	var definition_id := String(item_record.get("definition_id", "")).strip_edges()
	var quantity := int(item_record.get("quantity", 0))
	if next_item_id.is_empty() or definition_id.is_empty() or quantity < 1:
		return _failure("I2S_INVALID_CANONICAL_ITEM_RECORD")
	if not canonical_item_id.is_empty() and canonical_item_id != next_item_id:
		return _failure("I2S_PRESENTATION_IDENTITY_MISMATCH")
	canonical_item_id = next_item_id
	canonical_definition_id = definition_id
	canonical_quantity = quantity
	external_container_id = container_id.strip_edges().to_lower()
	name = "CanonicalWorldItem_%s" % canonical_item_id.replace("/", "_")
	var key := Grips.kind(item_record)
	if definition_id == Station.DEFINITION:
		if _chest == null:
			_chest = preload("res://assets/earth/station/chest.glb").instantiate()
			var large := Station.industrial(external_container_id)
			var dimensions := Station.INDUSTRIAL_SIZE if large else Station.SIZE
			if large:
				var steel := StandardMaterial3D.new()
				steel.albedo_color = Color("476579")
				steel.metallic = 0.58
				steel.roughness = 0.42
				for mesh in _chest.find_children("*", "MeshInstance3D"):
					mesh.material_override = steel
			_chest.scale = dimensions / Vector3(0.2604, 0.2572, 0.272)
			_chest.position.y = -Station.SIZE.y * 0.5
			add_child(_chest)
			var hull := BoxShape3D.new()
			hull.size = dimensions
			_collision_shape.shape = hull
			_tag = Label3D.new()
			_tag.position = Vector3(0, 0.63, 0)
			_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			_tag.pixel_size = 0.0018
			_tag.font_size = 44
			_tag.outline_size = 12
			_tag.visibility_range_end = 10
			add_child(_tag)
	elif key.is_empty():
		if OS.get_environment("DWS_EARTH_MVP") == "1" and Materials.SIMPLE.has(definition_id):
			_apply_solid_shape(definition_id)
		else:
			_apply_primitive_shape()
	else:
		_apply_carry_item(key, item_record)
	return _success({
		"item_id": canonical_item_id,
		"container_id": external_container_id,
	})


func show_chest(count: int, opened: bool, hits: int) -> void:
	if _chest == null:
		return
	_chest.get_node("chest/lid").rotation.x = -1.65 if opened else 0.0
	_tag.position.y = 0.82 if opened else 0.61
	var caption := "%d / %d" % [count, Station.capacity_for(external_container_id)]
	_tag.text = "%s   ·   %s" % ["Промышленный ящик" if Station.industrial(external_container_id) else "Сундук " + external_container_id.get_file(), caption]
	_tag.modulate = Color("97f2cc") if count else Color("fff0bf")
	if hits < Station.HITS:
		_tag.text += "   ·   Трещина"
		_tag.modulate = Color("ff9965")


func _apply_carry_item(key: String, record: Dictionary) -> void:
	if _carry_visual == null:
		_profile = key
		_carry_visual = Visual.build(key)
		add_child(_carry_visual)
		var shape := BoxShape3D.new()
		shape.size = Grips.PROFILES[key].bounds.max(Vector3.ONE * 0.15)
		_collision_shape.shape = shape
	if key == "lamp":
		_carry_visual.call("set_lit", record.get("lit", false))
	var launch := int(record.get("launch_ms", 0))
	if launch != _launch_ms:
		_launch_ms = launch
		# Durable publication can take longer than the ballistic interval.
		# Render a newly observed release once, independent of clock skew.
		if launch > 0 and _runtime.was_carried(canonical_item_id):
			_flight_time = 0.0
	_process(0.0)


# Reproject the Area3D itself (including the pickup shape) when the
# floating origin moves. The release transform remains an immutable M4 DTO.
func supported_transform(pose: Transform3D) -> Transform3D:
	if Support.Moon.contains(pose.origin.x) and Support.Movement.moon_floor != null:
		_soil = Support.Movement.moon_floor
		if _carry_visual != null:
			_carry_visual.transform = Transform3D.IDENTITY
		_flight_time = 1.0
		set_process(false)
		return _soil.item_poses.get(canonical_item_id,pose)
	if _profile.is_empty() and Support.Movement.earth_floor != null and Materials.SIMPLE.has(canonical_definition_id):
		return Support.Movement.earth_floor.item_poses.get(canonical_item_id,pose)
	if _profile.is_empty() or Support.Movement.earth_floor == null:
		return pose
	var terrain = Support.Movement.earth_floor
	if terrain.rigid_items:
		# Both the visual and the interaction Area use the same server pose.
		# Avoid adding the legacy cosmetic flight on top of rigid motion.
		_soil = terrain
		_carry_visual.transform = Transform3D.IDENTITY
		_flight_time = 1.0
		set_process(false)
		return terrain.item_poses.get(canonical_item_id,pose)
	if _soil != Support.Movement.earth_floor or _anchor != pose:
		if _soil != null:
			_soil.rebuilt.disconnect(_update_support)
		_soil = Support.Movement.earth_floor
		_soil.rebuilt.connect(_update_support)
		_anchor = pose
		_settled = Support.center_y(_anchor, Grips.PROFILES[_profile].bounds)
		_height = _settled
		_speed = 0.0
	pose.origin.y = _height
	return pose


func _update_support(_tiles: Dictionary) -> void:
	_settled = Support.center_y(_anchor, Grips.PROFILES[_profile].bounds)
	if _height > _settled:
		set_process(true)
	else:
		_height = _settled
		_speed = 0.0


func terrain_status() -> Dictionary:
	if _soil == null:
		return {}
	if _soil.rigid_items:
		var report: Dictionary = _soil.item_status.get(canonical_item_id,{}).duplicate()
		if report.is_empty():
			return {}
		report["height_m"] = report.mm[1]*0.001
		report["falling"] = not report.rest
		return report
	return {"height_m": _height, "support_m": _settled - Grips.PROFILES[_profile].bounds.y * 0.5,
		"falling": _height > _settled}


func flight_fraction() -> float:
	return clampf(_flight_time * 1000.0 / Grips.FLIGHT_MS, 0, 1)


func _process(delta: float) -> void:
	if _carry_visual == null or (_soil != null and _soil.rigid_items):
		set_process(false)
		return
	# A slow first render after loading a mesh must not skip the entire arc.
	_flight_time += minf(delta, 0.08)
	var t := flight_fraction()
	var distance: float = Grips.PROFILES[_profile].range
	var duration := Grips.FLIGHT_MS / 1000.0
	# This node follows the projected landing point. Local +Z points back
	# along the server yaw, so the arc survives floating-origin rebases.
	if delta > 0 and t > 0 and t < 1:
		flight_frames += 1
	_carry_visual.position = Vector3(0, (1.0 - t) * (1.2 + 4.905 * duration * duration * t),
		(distance - 0.42) * (1.0 - t))
	_carry_visual.rotation.x = 0.0 if t >= 1.0 else -TAU * t
	if _height > _settled:
		_height = maxf(_settled, _height - (_speed + 4.905 * delta) * delta)
		_speed = _speed + 9.81 * delta if _height > _settled else 0.0
	set_process(t < 1.0 or _height > _settled)


func get_canonical_item_id() -> String:
	return canonical_item_id


func get_external_container_id() -> String:
	return external_container_id


func get_interaction_descriptor(_actor = null) -> Dictionary:
	var is_container := not external_container_id.is_empty()
	return {
		"id": "i2s/%s" % canonical_item_id,
		"type": "external_container" if is_container else "world_item",
		"canonical_item_id": canonical_item_id,
		"container_id": external_container_id,
		"definition_id": canonical_definition_id,
		"quantity": canonical_quantity,
		"prompt": "Открыть контейнер" if is_container else "Подобрать",
	}


func interact(_actor = null, context: Dictionary = {}) -> Dictionary:
	if _runtime == null or not is_instance_valid(_runtime):
		return _failure("I2S_INTERACTION_RUNTIME_UNAVAILABLE")
	if canonical_item_id.is_empty():
		return _failure("I2S_PRESENTATION_IDENTITY_MISSING")
	return _runtime.interact_world_item(canonical_item_id, context)


func set_interaction_focus(focused: bool) -> void:
	if _mesh_instance != null:
		_mesh_instance.scale = Vector3.ONE * (1.08 if focused else 1.0)


func _ensure_nodes() -> void:
	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "Presentation"
		add_child(_mesh_instance)
	if _collision_shape == null:
		_collision_shape = CollisionShape3D.new()
		_collision_shape.name = "InteractionCollision"
		add_child(_collision_shape)


func _apply_solid_shape(key: String) -> void:
	if has_meta("earth_shape"):
		return
	set_meta("earth_shape",true)
	var recipe: Dictionary = Materials.SIMPLE[key]
	if key.begins_with("item/harvest/"):
		_apply_batch_shape(recipe)
	elif key in ["item/beacon","item/ore"]:
		_apply_primitive_shape()
	elif key in ["item/tool/mining","item/tool/axe"]:
		var pick := preload("res://scripts/world/earth/earth_pickaxe.gd").new()
		add_child(pick)
		pick.setup_loose()
		pick.set_axe(key == "item/tool/axe")
	else:
		var mesh := BoxMesh.new()
		mesh.size = recipe.size
		_mesh_instance.mesh = mesh
		_apply_material(recipe.color,false)
	_collision_shape.shape = Materials.shape(key)


# One mesh per representative batch. The interaction shape follows FABRIC.
func _apply_batch_shape(recipe: Dictionary) -> void:
	var size: Vector3 = recipe.size
	var tint: Color = recipe.color
	tint.a = 1.0
	match recipe.shape:
		"cylinder":
			var log_mesh := CylinderMesh.new()
			log_mesh.top_radius = size.x * 0.5
			log_mesh.bottom_radius = size.x * 0.5
			log_mesh.height = size.y
			log_mesh.radial_segments = 12
			_mesh_instance.mesh = log_mesh
		"sphere":
			var rock := SphereMesh.new()
			rock.radius = size.x * 0.5
			rock.height = size.x
			rock.radial_segments = 8
			rock.rings = 4
			_mesh_instance.mesh = rock
		_:
			var box := BoxMesh.new()
			box.size = size
			_mesh_instance.mesh = box
	_apply_material(tint, false)
	if recipe.material == "wood":
		# Binding bands make a batch distinguishable from a harvestable log.
		var band_material := StandardMaterial3D.new()
		band_material.albedo_color = Color("dfc695")
		for side in [-1,1]:
			var strap := MeshInstance3D.new()
			if recipe.shape == "cylinder":
				var hoop := CylinderMesh.new()
				hoop.top_radius = size.x * 0.505
				hoop.bottom_radius = hoop.top_radius
				hoop.height = size.y * 0.07
				hoop.radial_segments = 12
				strap.mesh = hoop
				strap.position.y = side * size.y * 0.28
			else:
				var band := BoxMesh.new()
				band.size = size * Vector3(0.07,1.01,1.01)
				strap.mesh = band
				strap.position.x = side * size.x * 0.28
			strap.material_override = band_material
			_mesh_instance.add_child(strap)


func _apply_primitive_shape() -> void:
	_ensure_nodes()
	if canonical_definition_id == "item/crate":
		var crate_mesh := BoxMesh.new()
		crate_mesh.size = Vector3(0.9, 0.7, 0.9)
		_mesh_instance.mesh = crate_mesh
		var crate_shape := BoxShape3D.new()
		crate_shape.size = crate_mesh.size
		_collision_shape.shape = crate_shape
		_apply_material(Color(0.52, 0.31, 0.13), false)
		return
	if canonical_definition_id == "item/beacon":
		var beacon_mesh := CylinderMesh.new()
		beacon_mesh.top_radius = 0.12
		beacon_mesh.bottom_radius = 0.18
		beacon_mesh.height = 0.42
		_mesh_instance.mesh = beacon_mesh
		var beacon_shape := CylinderShape3D.new()
		beacon_shape.radius = 0.18
		beacon_shape.height = 0.42
		_collision_shape.shape = beacon_shape
		_apply_material(Color(0.15, 0.78, 0.95), true)
		return
	if canonical_definition_id == "item/ore":
		var ore_mesh := SphereMesh.new()
		ore_mesh.radius = 0.25
		ore_mesh.height = 0.5
		_mesh_instance.mesh = ore_mesh
		var ore_shape := SphereShape3D.new()
		ore_shape.radius = 0.25
		_collision_shape.shape = ore_shape
		_apply_material(Color(0.55, 0.43, 0.28), false)
		return
	var item_mesh := SphereMesh.new()
	item_mesh.radius = 0.22
	item_mesh.height = 0.44
	_mesh_instance.mesh = item_mesh
	var item_shape := SphereShape3D.new()
	item_shape.radius = 0.22
	_collision_shape.shape = item_shape
	_apply_material(Color(0.58, 0.72, 0.58), false)


func _apply_material(color: Color, emissive: bool) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = 0.15
	material.roughness = 0.55
	material.emission_enabled = emissive
	material.emission = color
	_mesh_instance.material_override = material


func _success(details: Dictionary = {}) -> Dictionary:
	return {
		"schema": RESULT_SCHEMA,
		"success": true,
		"error_code": "",
		"details": details.duplicate(true),
	}


func _failure(error_code: String, details: Dictionary = {}) -> Dictionary:
	return {
		"schema": RESULT_SCHEMA,
		"success": false,
		"error_code": error_code,
		"details": details.duplicate(true),
	}
