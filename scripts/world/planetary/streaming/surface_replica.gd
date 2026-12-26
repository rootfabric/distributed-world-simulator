extends Node3D
## Client consumes server meshes. No terrain, cave or placement generation here.
const Worker = preload("surface_worker.gd")
const Forest = preload("../generation/forest.gd")
var scope := ""
var serial := -1
var session := -1
var _growing := {}
var flight_mode := false
var heights := {}
var pending := {}
var active := {}
var wanted := {}
var models := {}
var detail := false
var _prefer_detail := false
var _retired := []


func setup() -> bool:
	var db := Forest.catalog()
	if db.is_empty():
		return false
	for kind in db.models:
		models[kind] = load(db.models[kind].mesh)
		if not models[kind] is Mesh:
			return false
	var stone := SphereMesh.new()
	stone.radial_segments = 7
	stone.rings = 3
	models.stone = stone
	return true


func clear_view() -> void:
	for holder in active.values():
		holder.free()
	for holder in _retired:
		holder.free()
	_retired.clear()
	active.clear()
	pending.clear()
	wanted.clear()
	_growing.clear()
	heights.clear()
	detail = false
	serial = -1
	session = -1
	scope = ""


func _manifest(frame: Dictionary) -> void:
	if frame.scope != scope or frame.get("session", -1) != session:
		clear_view()
	session = frame.get("session", -1)
	scope = frame.scope
	serial = frame.serial
	wanted.clear()
	if frame.keys.is_empty():
		clear_view()
		scope = frame.scope
		serial = frame.serial
		return
	for key in frame.keys:
		wanted[key] = true
	for key in pending.keys():
		if not wanted.has(key):
			pending.erase(key)
	for key in active.keys():
		if not wanted.has(key):
			var node: Node3D = active[key]
			_growing.erase(node)
			heights.erase(key)
			if key.w == Worker.OVERVIEW and _retired.is_empty():
				_retired.append(node)
			else:
				node.queue_free()
			active.erase(key)
	_refresh_detail()


func receive(frame: Dictionary) -> Dictionary:
	if frame.has("keys"):
		if frame.serial > serial:
			_manifest(frame)
		return {}
	if frame.scope != scope or frame.serial != serial or not wanted.has(frame.key):
		return {}
	var key: Vector4i = frame.key
	var bytes: PackedByteArray = pending.get(key, PackedByteArray())
	if bytes.size() != frame.offset or frame.size > Worker.MAX_BYTES or frame.offset + frame.part.size() > frame.size:
		return {}
	bytes.append_array(frame.part)
	pending[key] = bytes
	if bytes.size() < frame.size:
		return {}
	pending.erase(key)
	var packet = bytes_to_var(bytes)
	if not packet is Dictionary or packet.get("scope") != scope or packet.get("key") != key:
		return {}
	var data: Dictionary = packet.data
	var holder := Node3D.new()
	holder.position = data.origin
	if key.w == Worker.GROVE:
		_plants(holder, data)
	elif flight_mode and key.w == Worker.OVERVIEW:
		heights[key] = data
	elif not data.indices.is_empty():
		var surface := MeshInstance3D.new()
		var material := StandardMaterial3D.new()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = data.vertices
		arrays[Mesh.ARRAY_INDEX] = data.indices
		arrays[Mesh.ARRAY_NORMAL] = data.normals
		if key.w == Worker.TILE:
			arrays[Mesh.ARRAY_COLOR] = data.colors
			material.vertex_color_use_as_albedo = true
		else:
			material.albedo_color = Color("918466")
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		surface.mesh = mesh
		surface.material_override = material
		holder.add_child(surface)
	add_child(holder)
	active[key] = holder
	holder.visible = (key.w == Worker.TILE) == detail
	if key.w == Worker.OVERVIEW:
		for old in _retired:
			old.queue_free()
		_retired.clear()
	if _prefer_detail and not detail:
		_refresh_detail()
	return {"scope": scope, "session": session, "key": key}


func _process(delta: float) -> void:
	for holder in _growing.keys():
		var progress := minf(1.0, _growing[holder] + delta * 1.5)
		for child in holder.get_children():
			var batch: MultiMesh = child.multimesh
			batch.visible_instance_count = ceili(batch.instance_count * progress)
		if progress >= 1:
			_growing.erase(holder)
		else:
			_growing[holder] = progress


func set_detail(enabled: bool) -> void:
	_prefer_detail = enabled
	_refresh_detail()


func _refresh_detail() -> void:
	detail = _prefer_detail and not wanted.is_empty()
	for key in wanted:
		if key.w == Worker.TILE and not active.has(key):
			detail = false
			break
	for holder in _retired:
		holder.visible = not detail
	for key in active:
		active[key].visible = (key.w == Worker.TILE) == detail


func _plants(holder: Node3D, data: Dictionary) -> void:
	for kind in data.groups:
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = models[kind]
		var packed: PackedFloat32Array = data.groups[kind]
		batch.instance_count = floori(packed.size() / 12.0)
		batch.buffer = packed
		if not flight_mode:
			batch.visible_instance_count = 0
			_growing[holder] = 0.0
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = batch
		if flight_mode:
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(instance)
