class_name QuaterniusAvatarPresenter
extends Node3D

const BASE_ASSET_ROOT := "res://assets/external/quaternius/base_characters"
const ANIMATION_ASSET_ROOT := "res://assets/external/quaternius/animation_library"
const IDLE_SPEED_MPS := 0.12
const DEFAULT_RUN_THRESHOLD_MPS := 5.0
const FACING_RESPONSE := 12.0

const BodyPose = preload("res://scripts/characters/providers/quaternius_body_pose.gd")
var body_pose := BodyPose.new()
var airborne := false
var crouched := false
var _locomotion := "idle"

const SEMANTIC_CANDIDATES := {
	"jump": ["jump"],
	"crouch_idle": ["crouchidle"],
	"crouch_walk": ["crouchfwd"],
	"idle": ["idle", "idle01", "idle1", "standingidle"],
	"walk": ["walk", "walkforward", "walking", "walkfwd"],
	"run": ["run", "runforward", "running", "jog", "jogforward", "sprint"],
}

const FIRST_PERSON_HIDDEN_INFLUENCE := 0.5

var asset_mode := "UNINITIALIZED"
var model_path := ""
var animation_path := ""
var current_semantic := "idle"
var current_animation := ""
var run_threshold_mps := DEFAULT_RUN_THRESHOLD_MPS
var model_yaw_offset_rad := 0.0
var matched_bones := 0
var root_motion_applied := false

var _visual_yaw := 0.0
var _target_visual_yaw := 0.0
var _motion_time := 0.0
var _model_yaw_root: Node3D
var _model_root: Node3D
var _animation_source_root: Node3D
var _target_skeleton: Skeleton3D
var _source_skeleton: Skeleton3D
var _animation_player: AnimationPlayer
var _bone_map: Array[Vector2i] = []
var _fallback_parts: Dictionary = {}
var _sockets: Dictionary = {}
var head_suppressed := false
var head_bone_name := ""
var _head_bone_index := -1
var _head_default_scale := Vector3.ONE
var _first_person_meshes: Array[MeshInstance3D] = []
var _shadow_source_states: Array[Dictionary] = []
var _first_person_body_triangles := 0
var _first_person_removed_triangles := 0


func setup(options: Dictionary = {}) -> Dictionary:
	run_threshold_mps = maxf(0.5, float(options.get("run_threshold_mps", DEFAULT_RUN_THRESHOLD_MPS)))
	model_yaw_offset_rad = deg_to_rad(float(options.get("model_yaw_offset_deg", 0.0)))
	_model_yaw_root = Node3D.new()
	_model_yaw_root.name = "AvatarYawRoot"
	add_child(_model_yaw_root)
	var force_fallback := bool(options.get("force_fallback", false))
	if not force_fallback and _try_load_quaternius(options):
		return _success(create_report())
	_build_fallback_humanoid()
	asset_mode = "FALLBACK"
	return _success(create_report())


func apply_motion(
	velocity: Vector3,
	up: Vector3 = Vector3.UP,
	facing_direction: Vector3 = Vector3.ZERO,
	grounded: bool = true
) -> Dictionary:
	var safe_up := up.normalized() if up.length_squared() > 0.000001 else Vector3.UP
	var horizontal_velocity := velocity - safe_up * velocity.dot(safe_up)
	var speed := horizontal_velocity.length()
	var semantic := "idle"
	if speed > IDLE_SPEED_MPS:
		semantic = "run" if speed >= run_threshold_mps else "walk"
	var direction := facing_direction - safe_up * facing_direction.dot(safe_up)
	if direction.length_squared() <= 0.000001:
		direction = horizontal_velocity
	if direction.length_squared() > 0.000001:
		var local_direction := direction.normalized()
		# Avatar motion is already expressed in the host's tangent frame.
		_target_visual_yaw = atan2(local_direction.x, local_direction.z)
	airborne = not grounded
	_locomotion = semantic
	_select_motion()
	return _success({
		"semantic": current_semantic,
		"speed_mps": speed,
		"animation": current_animation,
	})


func _select_motion() -> void:
	crouched = not airborne and bool(body_pose.targets.get("crouch", false))
	var desired := _locomotion
	if airborne:
		desired = "jump"
	elif crouched:
		desired = "crouch_idle" if _locomotion == "idle" else "crouch_walk"
	if current_semantic != desired:
		current_semantic = desired
		_play_semantic(desired)


func set_body_pose(pose: Dictionary) -> void:
	body_pose.targets = pose
	# A held light can change between animation ticks.
	if pose.get("grip") == "lamp" and not pose.has("kart") and is_instance_valid(body_pose.lamp):
		body_pose.lamp.set_lit(pose.get("light", false))
	_select_motion()


func set_model_yaw_offset_degrees(value: float) -> void:
	model_yaw_offset_rad = deg_to_rad(value)


func _process(delta: float) -> void:
	_motion_time += delta
	_visual_yaw = lerp_angle(
		_visual_yaw,
		_target_visual_yaw,
		clampf(delta * FACING_RESPONSE, 0.0, 1.0)
	)
	if head_suppressed:
		_visual_yaw = _target_visual_yaw
	if _model_yaw_root != null:
		_model_yaw_root.rotation.y = (0.0 if body_pose.targets.has("kart") else _visual_yaw) + model_yaw_offset_rad
	if _source_skeleton != null and _target_skeleton != null and _source_skeleton != _target_skeleton:
		_copy_animation_pose()
		body_pose.advance(delta, _model_yaw_root, airborne, crouched, get_bone_socket)
	if asset_mode == "FALLBACK":
		_animate_fallback()


func get_bone_socket(bone: StringName) -> Node3D:
	if _target_skeleton == null or _target_skeleton.find_bone(bone) < 0:
		return null
	if not _sockets.has(bone):
		var socket := BoneAttachment3D.new()
		socket.name = "Socket_" + String(bone)
		_target_skeleton.add_child(socket)
		socket.bone_name = bone
		_sockets[bone] = socket
	return _sockets[bone]


func set_head_suppressed(enabled: bool) -> void:
	head_suppressed = enabled
	_apply_first_person_mesh_visibility()


func has_first_person_body_mesh() -> bool:
	return not _first_person_meshes.is_empty()


func get_first_person_body_meshes() -> Array[MeshInstance3D]:
	return _first_person_meshes.duplicate()


func get_shadow_source_meshes() -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	for state in _shadow_source_states:
		result.append(state["source"] as MeshInstance3D)
	return result


func _apply_first_person_mesh_visibility() -> void:
	for body in _first_person_meshes:
		if is_instance_valid(body):
			body.visible = head_suppressed
	for state in _shadow_source_states:
		var source := state["source"] as MeshInstance3D
		if not is_instance_valid(source):
			continue
		source.visible = true if head_suppressed else bool(state["visible"])
		source.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			if head_suppressed
			else int(state["cast_shadow"])
		)


func _bind_head_bone() -> void:
	_head_bone_index = _find_head_bone(_target_skeleton)
	if _head_bone_index >= 0:
		head_bone_name = String(_target_skeleton.get_bone_name(_head_bone_index))
		_head_default_scale = _target_skeleton.get_bone_pose_scale(_head_bone_index)


func _find_head_bone(skeleton: Skeleton3D) -> int:
	if skeleton == null:
		return -1
	var exact := -1
	var suffix := -1
	for index in range(skeleton.get_bone_count()):
		var normalized := _normalized_bone_name(skeleton.get_bone_name(index))
		if normalized == "head":
			exact = index
			break
		if suffix < 0 and normalized.ends_with("head"):
			suffix = index
	return exact if exact >= 0 else suffix


func _build_first_person_body_meshes() -> void:
	_first_person_meshes.clear()
	_shadow_source_states.clear()
	_first_person_body_triangles = 0
	_first_person_removed_triangles = 0
	if _head_bone_index < 0:
		return
	var hidden_bones := _first_person_hidden_bone_set()
	_build_first_person_body_branch(_model_root, hidden_bones)


func _first_person_hidden_bone_set() -> Dictionary:
	var hidden_roots := [_head_bone_index]
	for index in range(_target_skeleton.get_bone_count()):
		if _normalized_bone_name(_target_skeleton.get_bone_name(index)).begins_with("neck"):
			hidden_roots.append(index)
	var result := {}
	for index in range(_target_skeleton.get_bone_count()):
		var current := index
		while current >= 0:
			if hidden_roots.has(current):
				result[index] = true
				break
			current = _target_skeleton.get_bone_parent(current)
	return result


func _build_first_person_body_branch(node: Node, hidden_bones: Dictionary) -> void:
	if node is MeshInstance3D:
		_build_first_person_body_mesh(node as MeshInstance3D, hidden_bones)
	for child in node.get_children():
		_build_first_person_body_branch(child, hidden_bones)


func _build_first_person_body_mesh(source: MeshInstance3D, hidden_bones: Dictionary) -> void:
	var source_mesh := source.mesh as ArrayMesh
	if source_mesh == null:
		return
	var body_mesh := ArrayMesh.new()
	var original_triangles := 0
	var kept_triangles := 0
	for surface_index in range(source_mesh.get_surface_count()):
		if source_mesh.surface_get_primitive_type(surface_index) != Mesh.PRIMITIVE_TRIANGLES:
			return
		var filtered := _filter_head_surface(source_mesh, surface_index, hidden_bones)
		if filtered.is_empty():
			return
		original_triangles += int(filtered["original_triangles"])
		var surface_arrays: Array = filtered["arrays"]
		var indices: PackedInt32Array = surface_arrays[Mesh.ARRAY_INDEX]
		kept_triangles += indices.size() / 3
		if indices.is_empty():
			continue
		var body_surface := body_mesh.get_surface_count()
		body_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_arrays)
		var material := source.get_surface_override_material(surface_index)
		if material == null:
			material = source_mesh.surface_get_material(surface_index)
		body_mesh.surface_set_material(body_surface, material)
	if kept_triangles <= 0 or kept_triangles >= original_triangles:
		return
	var parent := source.get_parent()
	if parent == null:
		return
	var body := MeshInstance3D.new()
	body.name = String(source.name) + "_FirstPersonBody"
	body.mesh = body_mesh
	body.transform = source.transform
	body.skeleton = source.skeleton
	body.skin = source.skin
	body.layers = source.layers
	body.material_override = source.material_override
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.visible = false
	parent.add_child(body)
	_first_person_meshes.append(body)
	_shadow_source_states.append({
		"source": source,
		"visible": source.visible,
		"cast_shadow": source.cast_shadow,
	})
	_first_person_body_triangles += kept_triangles
	_first_person_removed_triangles += original_triangles - kept_triangles


func _filter_head_surface(
	mesh: ArrayMesh,
	surface_index: int,
	hidden_bones: Dictionary
) -> Dictionary:
	var arrays := mesh.surface_get_arrays(surface_index)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if vertices.is_empty() or bones.size() < vertices.size() * 4 or weights.size() < bones.size():
		return {}
	var head_influence := PackedFloat32Array()
	head_influence.resize(vertices.size())
	for vertex_index in range(vertices.size()):
		var influence := 0.0
		var offset := vertex_index * 4
		for lane in range(4):
			if hidden_bones.has(bones[offset + lane]):
				influence += weights[offset + lane]
		head_influence[vertex_index] = influence
	var source_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if source_indices.is_empty():
		for index in range(vertices.size()):
			source_indices.append(index)
	var body_indices := PackedInt32Array()
	for offset in range(0, source_indices.size(), 3):
		if offset + 2 >= source_indices.size():
			return {}
		var remove_triangle := false
		for corner in range(3):
			if head_influence[source_indices[offset + corner]] > FIRST_PERSON_HIDDEN_INFLUENCE:
				remove_triangle = true
				break
		if remove_triangle:
			continue
		for corner in range(3):
			body_indices.append(source_indices[offset + corner])
	var body_arrays := arrays.duplicate(true)
	body_arrays[Mesh.ARRAY_INDEX] = body_indices
	return {
		"arrays": body_arrays,
		"original_triangles": source_indices.size() / 3,
	}


func _try_load_quaternius(options: Dictionary) -> bool:
	model_path = String(options.get("model_path", "")).strip_edges()
	if model_path.is_empty():
		model_path = _find_best_model_scene(BASE_ASSET_ROOT)
	if model_path.is_empty():
		return false
	var packed_model = load(model_path)
	if not packed_model is PackedScene:
		return false
	var model_instance = (packed_model as PackedScene).instantiate()
	if not model_instance is Node3D:
		model_instance.free()
		return false
	_model_root = model_instance as Node3D
	_model_root.name = "QuaterniusModel"
	_model_yaw_root.add_child(_model_root)
	_target_skeleton = _find_first_skeleton(_model_root)
	if _target_skeleton == null:
		_model_root.queue_free()
		_model_root = null
		return false
	_bind_head_bone()
	_build_first_person_body_meshes()
	body_pose.bind(_target_skeleton)

	_animation_player = _find_first_animation_player(_model_root)
	if _animation_player != null and _resolve_required_animations():
		_source_skeleton = _target_skeleton
		asset_mode = "QUATERNIUS_EMBEDDED"
		_play_semantic("idle")
		return true

	animation_path = String(options.get("animation_path", "")).strip_edges()
	if animation_path.is_empty():
		animation_path = _find_best_animation_scene(ANIMATION_ASSET_ROOT)
	if animation_path.is_empty():
		asset_mode = "QUATERNIUS_STATIC"
		return true
	var packed_animation = load(animation_path)
	if not packed_animation is PackedScene:
		asset_mode = "QUATERNIUS_STATIC"
		return true
	var animation_instance = (packed_animation as PackedScene).instantiate()
	if not animation_instance is Node3D:
		animation_instance.free()
		asset_mode = "QUATERNIUS_STATIC"
		return true
	_animation_source_root = animation_instance as Node3D
	_animation_source_root.name = "QuaterniusAnimationSource"
	_animation_source_root.visible = false
	add_child(_animation_source_root)
	_source_skeleton = _find_first_skeleton(_animation_source_root)
	_animation_player = _find_first_animation_player(_animation_source_root)
	if _source_skeleton == null or _animation_player == null:
		asset_mode = "QUATERNIUS_STATIC"
		return true
	_build_bone_map()
	if matched_bones < 8 or not _resolve_required_animations():
		asset_mode = "QUATERNIUS_STATIC"
		return true
	asset_mode = "QUATERNIUS_RETARGET"
	_play_semantic("idle")
	return true


func _resolve_required_animations() -> bool:
	if _animation_player == null:
		return false
	for semantic in ["idle", "walk", "run"]:
		if _find_animation_for_semantic(semantic).is_empty():
			return false
	return true


func _play_semantic(semantic: String) -> void:
	if _animation_player == null:
		current_animation = ""
		return
	var animation_name := _find_animation_for_semantic(semantic)
	if animation_name.is_empty():
		current_animation = ""
		return
	if current_animation == animation_name and _animation_player.is_playing():
		return
	current_animation = animation_name
	_animation_player.play(StringName(animation_name), BodyPose.BLEND_SECONDS)


func _find_animation_for_semantic(semantic: String) -> String:
	if _animation_player == null:
		return ""
	var candidates: Array = SEMANTIC_CANDIDATES.get(semantic, [])
	var names := _animation_player.get_animation_list()
	var best_name := ""
	var best_score := -100000
	for raw_name in names:
		var name := String(raw_name)
		if name == "RESET":
			continue
		var normalized := _normalized_token(name)
		var score := 0
		for candidate_value in candidates:
			var candidate := _normalized_token(String(candidate_value))
			if normalized == candidate:
				score = maxi(score, 100)
			elif normalized.ends_with(candidate):
				score = maxi(score, 80)
			elif normalized.contains(candidate):
				score = maxi(score, 60)
		if semantic in ["walk", "run"]:
			for unwanted in ["back", "left", "right", "strafe", "turn", "crouch", "crawl"]:
				if normalized.contains(unwanted):
					score -= 35
		if score > best_score:
			best_score = score
			best_name = name
	return best_name if best_score > 0 else ""


func _build_bone_map() -> void:
	_bone_map.clear()
	matched_bones = 0
	if _source_skeleton == null or _target_skeleton == null:
		return
	var target_by_name: Dictionary = {}
	for target_index in range(_target_skeleton.get_bone_count()):
		target_by_name[_normalized_bone_name(_target_skeleton.get_bone_name(target_index))] = target_index
	for source_index in range(_source_skeleton.get_bone_count()):
		var key := _normalized_bone_name(_source_skeleton.get_bone_name(source_index))
		if target_by_name.has(key):
			_bone_map.append(Vector2i(source_index, int(target_by_name[key])))
	matched_bones = _bone_map.size()


func _copy_animation_pose() -> void:
	for pair in _bone_map:
		var source_index := pair.x
		var target_index := pair.y
		_target_skeleton.set_bone_pose_rotation(
			target_index,
			_source_skeleton.get_bone_pose_rotation(source_index)
		)
		var normalized := _normalized_bone_name(_source_skeleton.get_bone_name(source_index))
		if normalized not in ["root", "hips", "pelvis"]:
			_target_skeleton.set_bone_pose_position(
				target_index,
				_source_skeleton.get_bone_pose_position(source_index)
			)
	root_motion_applied = false


func _find_best_model_scene(root_path: String) -> String:
	var candidates := _collect_scene_files(root_path)
	var best_path := ""
	var best_score := -100000
	for path in candidates:
		var normalized := path.to_lower()
		var score := 0
		# Keep the verified CH4/CH9 clothing-compatible rig stable when
		# several official character variants coexist in a pack.
		# This preference lives inside the Quaternius provider, never
		# in the generic character/catalog or network contracts.
		if normalized.get_file() == "superhero_male_fullbody.gltf":
			score += 200
		if normalized.contains("regular"):
			score += 50
		if normalized.contains("male") and not normalized.contains("female"):
			score += 25
		if normalized.contains("character") or normalized.contains("body"):
			score += 10
		if normalized.ends_with(".glb"):
			score += 5
		for unwanted in ["hair", "animation", "weapon", "outfit", "prop"]:
			if normalized.contains(unwanted):
				score -= 100
		if score > best_score:
			best_score = score
			best_path = path
	return best_path if best_score > -50 else ""


func _find_best_animation_scene(root_path: String) -> String:
	var candidates := _collect_scene_files(root_path)
	var best_path := ""
	var best_score := -100000
	for path in candidates:
		var normalized := path.to_lower()
		var score := 0
		if normalized.contains("godot"):
			score += 40
		if normalized.contains("animation"):
			score += 25
		if normalized.contains("noroot") or normalized.contains("no_root") or normalized.contains("inplace"):
			score += 40
		if normalized.contains("rootmotion") and not normalized.contains("no"):
			score -= 25
		if normalized.ends_with(".glb"):
			score += 10
		if score > best_score:
			best_score = score
			best_path = path
	return best_path


func _collect_scene_files(root_path: String) -> Array[String]:
	var result: Array[String] = []
	var directory := DirAccess.open(root_path)
	if directory == null:
		return result
	directory.list_dir_begin()
	while true:
		var entry := directory.get_next()
		if entry.is_empty():
			break
		if entry.begins_with("."):
			continue
		var path := root_path.path_join(entry)
		if directory.current_is_dir():
			result.append_array(_collect_scene_files(path))
		elif entry.to_lower().get_extension() in ["glb", "gltf", "fbx", "tscn"]:
			result.append(path)
	directory.list_dir_end()
	result.sort()
	return result


func _find_first_skeleton(root: Node) -> Skeleton3D:
	if root is Skeleton3D:
		return root as Skeleton3D
	for child in root.get_children():
		var found := _find_first_skeleton(child)
		if found != null:
			return found
	return null


func _find_first_animation_player(root: Node) -> AnimationPlayer:
	if root is AnimationPlayer:
		return root as AnimationPlayer
	for child in root.get_children():
		var found := _find_first_animation_player(child)
		if found != null:
			return found
	return null


func _normalized_token(value: String) -> String:
	return value.to_lower().replace("_", "").replace("-", "").replace(" ", "").replace("/", "").replace(".", "")


func _normalized_bone_name(value: String) -> String:
	var normalized := _normalized_token(value).replace(":", "")
	for prefix in ["mixamorig", "def", "org", "armature"]:
		if normalized.begins_with(prefix):
			normalized = normalized.trim_prefix(prefix)
	return normalized.replace("left", "l").replace("right", "r")


func _build_fallback_humanoid() -> void:
	_model_root = Node3D.new()
	_model_root.name = "FallbackHumanoid"
	_model_yaw_root.add_child(_model_root)
	var body_material := _material(Color(0.25, 0.48, 0.82))
	var dark_material := _material(Color(0.08, 0.11, 0.18))
	var skin_material := _material(Color(0.72, 0.52, 0.38))
	_add_box_part("Torso", Vector3(0.52, 0.64, 0.28), Vector3(0.0, 1.34, 0.0), body_material)
	_add_box_part("Pelvis", Vector3(0.40, 0.24, 0.26), Vector3(0.0, 0.94, 0.0), dark_material)
	_add_sphere_part("Head", 0.18, Vector3(0.0, 1.84, 0.0), skin_material)
	_add_capsule_part("LeftArm", 0.075, 0.62, Vector3(-0.38, 1.38, 0.0), body_material)
	_add_capsule_part("RightArm", 0.075, 0.62, Vector3(0.38, 1.38, 0.0), body_material)
	_add_capsule_part("LeftLeg", 0.09, 0.78, Vector3(-0.15, 0.52, 0.0), dark_material)
	_add_capsule_part("RightLeg", 0.09, 0.78, Vector3(0.15, 0.52, 0.0), dark_material)


func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.8
	return material


func _add_box_part(part_name: String, size: Vector3, position_value: Vector3, material: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_add_fallback_part(part_name, mesh, position_value, material)


func _add_sphere_part(part_name: String, radius: float, position_value: Vector3, material: Material) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	_add_fallback_part(part_name, mesh, position_value, material)


func _add_capsule_part(part_name: String, radius: float, height: float, position_value: Vector3, material: Material) -> void:
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	_add_fallback_part(part_name, mesh, position_value, material)


func _add_fallback_part(part_name: String, mesh: PrimitiveMesh, position_value: Vector3, material: Material) -> void:
	var pivot := Node3D.new()
	pivot.name = part_name
	pivot.position = position_value
	_model_root.add_child(pivot)
	var instance := MeshInstance3D.new()
	instance.name = "Mesh"
	instance.mesh = mesh
	instance.material_override = material
	pivot.add_child(instance)
	_fallback_parts[part_name] = pivot


func _animate_fallback() -> void:
	var amplitude := 0.0
	var frequency := 1.0
	if current_semantic == "walk":
		amplitude = 0.55
		frequency = 7.5
	elif current_semantic == "run":
		amplitude = 0.95
		frequency = 11.0
	var swing := sin(_motion_time * frequency) * amplitude
	for pair in [["LeftArm", swing], ["RightArm", -swing], ["LeftLeg", -swing], ["RightLeg", swing]]:
		var part: Node3D = _fallback_parts.get(String(pair[0]))
		if part != null:
			part.rotation.x = float(pair[1])
	var torso: Node3D = _fallback_parts.get("Torso")
	if torso != null:
		torso.rotation.z = sin(_motion_time * 2.0) * 0.015 if current_semantic == "idle" else 0.0


func create_visual_observation() -> Dictionary:
	# Explicit diagnostic sampling only; never executed from the animation loop.
	var pose: Array = []
	if _target_skeleton != null:
		for index in range(_target_skeleton.get_bone_count()):
			var rotation := _target_skeleton.get_bone_pose_rotation(index)
			pose.append([snappedf(rotation.x, 0.0001), snappedf(rotation.y, 0.0001),
				snappedf(rotation.z, 0.0001), snappedf(rotation.w, 0.0001)])
	return {
		"semantic": current_semantic,
		"animation": current_animation,
		"animation_playing": _animation_player != null and _animation_player.is_playing(),
		"animation_position_seconds": _animation_player.current_animation_position if _animation_player != null else -1.0,
		"target_pose_sha256": JSON.stringify(pose).sha256_text() if not pose.is_empty() else "",
		"target_bone_count": pose.size(),
	}


func create_report() -> Dictionary:
	return {
		"schema": "planet_simulator.quaternius_avatar_presenter.v1",
		"asset_mode": asset_mode,
		"model_path": model_path,
		"animation_path": animation_path,
		"current_semantic": current_semantic,
		"current_animation": current_animation,
		"run_threshold_mps": run_threshold_mps,
		"matched_bones": matched_bones,
		"target_skeleton": _target_skeleton != null,
		"source_skeleton": _source_skeleton != null,
		"animation_ready": _animation_player != null and _resolve_required_animations(),
		"root_motion_applied": root_motion_applied,
		"body_pose": body_pose.report(),
		"head_bone": head_bone_name,
		"head_suppressed": head_suppressed,
		"head_scale_preserved": (
			_target_skeleton != null
			and _head_bone_index >= 0
			and _target_skeleton.get_bone_pose_scale(_head_bone_index).is_equal_approx(_head_default_scale)
		),
		"first_person_body_mesh_count": _first_person_meshes.size(),
		"first_person_body_triangles": _first_person_body_triangles,
		"first_person_removed_triangles": _first_person_removed_triangles,
		"first_person_shadow_source_count": _shadow_source_states.size(),
	}


func _success(details: Dictionary = {}) -> Dictionary:
	return {"success": true, "error_code": "", "details": details.duplicate(true)}
