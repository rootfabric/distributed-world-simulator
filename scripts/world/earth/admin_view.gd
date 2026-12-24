extends Node3D
## Presentation in EarthRange coordinates. No physics bodies or network writes.
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
const BLUE := Color(0.12,0.65,1.0,0.17)
const GOLD := Color(1.0,0.62,0.14,0.17)
const RADIUS := 64.0
var allowed: Callable
var append_gameplay: Callable
var lunar := false
var server_label: Label
var zones: Node3D
var lines: MeshInstance3D
var native := {}
var elapsed := 0.0
var voxel_tiles := {}
var moon_mesh: Node3D
var voxel_material: StandardMaterial3D
const TILE_SIDE := preload("earth_dig_view.gd").SIDE
const VOXEL_RADIUS := 18.0


func _ready() -> void:
	add_to_group(&"earth_admin_overlays")
	set_process(false)


func command(args: Array[String], layer: String) -> Dictionary:
	if not allowed.call():
		return {"success":false,"error_code":"FORBIDDEN","output":"Только для администратора"}
	if args.size() > 1 or (args.size() == 1 and args[0] not in ["on","off"]):
		return {"success":false,"error_code":"INVALID_ARGUMENT","output":layer+" [on|off]"}
	var current := zones != null if layer == "world.zones" else lines != null
	var enable := not current if args.is_empty() else args[0] == "on"
	if current != enable:
		if layer == "world.zones":
			_set_zones(enable)
		else:
			_set_lines(enable)
	set_process(zones != null or lines != null)
	return {"success":true,"output":layer+(" ON" if enable else " OFF")}


func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	return mat


func _set_zones(enable: bool) -> void:
	if not enable:
		if zones:
			server_label.get_parent().queue_free()
			zones.queue_free()
			zones = null
		return
	zones = Node3D.new()
	add_child(zones)
	var hud := CanvasLayer.new()
	add_child(hud)
	server_label = Label.new()
	server_label.position = Vector2(24,120)
	server_label.add_theme_color_override("font_outline_color",Color.BLACK)
	server_label.add_theme_constant_override("outline_size",5)
	hud.add_child(server_label)
	var field := MeshInstance3D.new()
	var screen := QuadMesh.new()
	screen.size = Vector2(2,2)
	field.mesh = screen
	field.ignore_occlusion_culling = true
	field.custom_aabb = AABB(-Vector3.ONE*1e8,Vector3.ONE*2e8)
	field.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shader := ShaderMaterial.new()
	shader.shader = preload("admin_zone.gdshader")
	shader.set_shader_parameter("centre",Seam.RANGE_CENTRE)
	shader.set_shader_parameter("half_size",Seam.RANGE_HALF_SIZE)
	shader.set_shader_parameter("margin",Seam.RANGE_MARGIN)
	field.material_override = shader
	zones.add_child(field)
	var low := Seam.RANGE_CENTRE - Vector2.ONE * Seam.RANGE_HALF_SIZE
	var high := Seam.RANGE_CENTRE + Vector2.ONE * Seam.RANGE_HALF_SIZE
	var corners := [low, Vector2(high.x,low.y), high, Vector2(low.x,high.y)]
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i+1)%4]
		var d := (b-a).normalized()
		var inward := Vector3(-d.y,0,d.x)
		for side in [-1,1]:
			var tint := BLUE if side < 0 else GOLD
			for j in 4:
				var p := a.lerp(b,(j+0.5)/4.0)
				var label := Label3D.new()
				label.text = "A · Земля" if side < 0 else "B · Полигон"
				label.modulate = Color(tint,1)
				label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
				label.pixel_size = 0.012
				label.visibility_range_end = 60
				label.position = Vector3(p.x,3.8 if side < 0 else 3.0,p.y)+inward*side*2.0
				zones.add_child(label)


func switch_body(frame: Node3D, moon: bool) -> void:
	lunar = moon
	if lines:
		lines.mesh = null
		for tile in voxel_tiles.values():
			tile.node.hide()
			tile.node.queue_free()
		voxel_tiles.clear()
		elapsed = 1.0
	if zones:
		zones.visible = not lunar
	reparent(frame,false)


func _track(node: Node) -> void:
	if node is CollisionObject3D:
		native[node.get_instance_id()] = true


func _set_lines(enable: bool) -> void:
	if not enable:
		if lines:
			get_tree().node_added.disconnect(_track)
			native.clear()
			voxel_tiles.clear()
			voxel_material = null
			lines.queue_free()
			lines = null
		return
	voxel_material = _material(Color(0.17,1.0,0.69,0.6))
	voxel_material.no_depth_test = false
	lines = MeshInstance3D.new()
	lines.material_override = _material(Color(0.18,1,0.63,0.75))
	lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(lines)
	get_tree().node_added.connect(_track)
	for body in get_tree().root.find_children("*","CollisionObject3D",true,false):
		_track(body)
	elapsed = 1.0


func _process(delta: float) -> void:
	if not allowed.call():
		_set_lines(false)
		_set_zones(false)
		set_process(false)
		return
	if zones:
		zones.visible = not lunar
		var eye := get_viewport().get_camera_3d()
		if eye:
			var p := to_local(eye.global_position)
			var inside := Seam.range_distance(p.x,p.z) < 0
			server_label.text = "C · Луна" if lunar else ("B · Полигон" if inside else "A · Земля")
			server_label.modulate = Color.WHITE if lunar else Color(GOLD if inside else BLUE,1)
	elapsed += delta
	if not lines or elapsed < 0.2 or not is_visible_in_tree():
		return
	elapsed = 0
	var camera := get_viewport().get_camera_3d()
	if camera:
		_draw_near(to_local(camera.global_position))


func _draw_near(center: Vector3) -> void:
	var bounds := AABB(center-Vector3.ONE*RADIUS, Vector3.ONE*RADIUS*2)
	var points := PackedVector3Array()
	var boxes: Array[AABB] = []
	var terrain = Movement.moon_floor if lunar else Movement.earth_floor
	if not lunar:
		boxes = Movement.nearby_solids(bounds)
	elif terrain and terrain.hill != null and not terrain.hill.blocks.is_empty():
		terrain.hill.append_obstacles(bounds,boxes)
	if terrain:
		for item in terrain.item_obstacles:
			if bounds.intersects(item):
				boxes.append(item)
	if not lunar and terrain:
		for timber: AABB in terrain.timber_obstacles:
			if bounds.intersects(timber):
				boxes.append(timber)
	if append_gameplay.is_valid():
		append_gameplay.call(points,bounds,boxes)
	for box in boxes:
		for i in 8:
			for bit in [1,2,4]:
				if not (i & bit):
					points.append(box.get_endpoint(i))
					points.append(box.get_endpoint(i | bit))
	_sync_voxels(center,terrain)
	if terrain:
		_ground_grid(points,center,terrain)
	var inverse := global_transform.affine_inverse()
	for id in native.keys():
		var body: CollisionObject3D = instance_from_id(id) as CollisionObject3D
		if not is_instance_valid(body) or not body.is_inside_tree():
			native.erase(id)
			continue
		# Earth and Moon share a World3D and their floating origins overlap.
		if not get_parent().is_ancestor_of(body) or body.get_world_3d() != get_world_3d():
			continue
		if body.collision_layer == 0 and body.collision_mask == 0:
			continue
		for owner_id in body.get_shape_owners():
			if body.is_shape_owner_disabled(owner_id):
				continue
			var pose := inverse * body.global_transform * body.shape_owner_get_transform(owner_id)
			for index in body.shape_owner_get_shape_count(owner_id):
				var shape := body.shape_owner_get_shape(owner_id,index)
				if shape == null:
					continue
				var debug := shape.get_debug_mesh()
				if debug == null or not bounds.intersects(pose * debug.get_aabb().grow(0.001)):
					continue
				for surface in debug.get_surface_count():
					var arrays := debug.surface_get_arrays(surface)
					var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
					if arrays[Mesh.ARRAY_INDEX] == null:
						points.append_array(pose * vertices)
					else:
						for idx in arrays[Mesh.ARRAY_INDEX]:
							points.append(pose * vertices[idx])
	if points.is_empty():
		lines.mesh = null
		return
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = points
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES,data)
	lines.mesh = mesh


# The ground is an implicit field, not a CollisionObject3D. Sample the local
# surface separately and leave gaps at cliffs instead of bridging them.
func _ground_grid(points: PackedVector3Array, center: Vector3, soil) -> void:
	var p: Vector3 = soil.map.inverse(center)
	if absf(p.y) > RADIUS:
		return
	var previous := PackedVector3Array()
	for z in range(-6,7):
		var row := PackedVector3Array()
		for x in range(-6,7):
			var u := roundf(p.x)+x
			var v := roundf(p.z)+z
			var h: float = soil.height(u,v,minf(0,p.y))
			var point: Vector3 = soil.map.point(u,h,v)
			if x > -6 and _plain_edge(row[-1],point,soil):
				points.append(row[-1])
				points.append(point)
			if z > -6 and _plain_edge(previous[x+6],point,soil):
				points.append(previous[x+6])
				points.append(point)
			row.append(point)
		previous = row


func _plain_edge(a: Vector3, b: Vector3, soil) -> bool:
	if a.distance_to(b) >= 1.5:
		return false
	var key := Vector3i(((a+b)*0.5/TILE_SIDE).floor())
	for k in [key,key-Vector3i.UP]:
		if soil.tiles.has(k) or voxel_tiles.has(k):
			return false
	return true


# SurfaceNet builds these local vertices from the movement density field.
# Excavation replaces changed dictionaries. Reuse geometry for untouched tiles.
func _sync_voxels(center: Vector3, soil) -> void:
	var keep := {}
	if soil:
		# Lunar edits outside the hill are streamed directly into EarthDigView.
		var sources: Dictionary = soil.tiles
		if lunar and is_instance_valid(moon_mesh):
			sources = sources.duplicate()
			for key in moon_mesh._models:
				if not sources.has(key):
					sources[key] = moon_mesh._models[key].mesh
		for key: Vector3i in sources:
			var origin := Vector3(key)*TILE_SIDE
			if center.distance_squared_to(origin+Vector3.ONE*TILE_SIDE*0.5) > VOXEL_RADIUS*VOXEL_RADIUS:
				continue
			var source = sources[key]
			if source == null or (source is Dictionary and source.indices.is_empty()):
				continue
			keep[key] = true
			if voxel_tiles.has(key) and is_same(voxel_tiles[key].source,source):
				continue
			if voxel_tiles.has(key):
				voxel_tiles[key].node.queue_free()
			var data: Dictionary
			if source is Mesh:
				var arrays: Array = source.surface_get_arrays(0)
				data = {"vertices":arrays[Mesh.ARRAY_VERTEX],"normals":arrays[Mesh.ARRAY_NORMAL],
					"indices":arrays[Mesh.ARRAY_INDEX]}
			else:
				data = source
			var node := MeshInstance3D.new()
			node.mesh = _wire(data)
			node.material_override = voxel_material
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.position = origin
			lines.add_child(node)
			voxel_tiles[key] = {"source":source,"node":node}
	for key in voxel_tiles.keys():
		if not keep.has(key):
			voxel_tiles[key].node.queue_free()
			voxel_tiles.erase(key)


static func _wire(data: Dictionary) -> ArrayMesh:
	var vertices: PackedVector3Array = data.vertices.duplicate()
	var normals: PackedVector3Array = data.normals
	for i in vertices.size():
		vertices[i] += normals[i]*0.012
	var triangles: PackedInt32Array = data.indices
	var edges := PackedInt32Array()
	var seen := {}
	for i in range(0,triangles.size(),3):
		for j in 3:
			var a := triangles[i+j]
			var b := triangles[i+(j+1)%3]
			var pair := Vector2i(mini(a,b),maxi(a,b))
			if not seen.has(pair):
				seen[pair] = true
				edges.append(a)
				edges.append(b)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = edges
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES,arrays)
	return mesh
