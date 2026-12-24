extends Node3D
## Presentation in EarthRange coordinates. No physics bodies or network writes.
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
const BLUE := Color(0.12,0.65,1.0,0.17)
const GOLD := Color(1.0,0.62,0.14,0.17)
const RADIUS := 64.0
var allowed: Callable
var lunar := false
var server_label: Label
var zones: Node3D
var lines: MeshInstance3D
var native := {}
var elapsed := 0.0


func _ready() -> void:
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
	var low := Seam.RANGE_CENTRE - Vector2.ONE * Seam.RANGE_HALF_SIZE
	var high := Seam.RANGE_CENTRE + Vector2.ONE * Seam.RANGE_HALF_SIZE
	var corners := [low, Vector2(high.x,low.y), high, Vector2(low.x,high.y)]
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i+1)%4]
		var d := (b-a).normalized()
		var inward := Vector3(-d.y,0,d.x)
		var frame := Basis(Vector3(d.x,0,d.y), Vector3.UP, inward)
		for side in [-1,1]:
			var tint := BLUE if side < 0 else GOLD
			var wall := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(a.distance_to(b),1.8,0.025)
			wall.mesh = box
			wall.material_override = _material(tint)
			wall.material_override.no_depth_test = false
			wall.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var middle := a.lerp(b,0.5)
			wall.transform = Transform3D(frame,Vector3(middle.x,1.5-side*0.9,middle.y)+inward*side*Seam.RANGE_MARGIN)
			zones.add_child(wall)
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


func _track(node: Node) -> void:
	if node is CollisionObject3D:
		native[node.get_instance_id()] = true


func _set_lines(enable: bool) -> void:
	if not enable:
		if lines:
			get_tree().node_added.disconnect(_track)
			native.clear()
			lines.queue_free()
			lines = null
		return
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
	for box in boxes:
		for i in 8:
			for bit in [1,2,4]:
				if not (i & bit):
					points.append(box.get_endpoint(i))
					points.append(box.get_endpoint(i | bit))
	if terrain:
		_ground_grid(points,center,terrain)
	var inverse := global_transform.affine_inverse()
	for id in native.keys():
		var body: CollisionObject3D = instance_from_id(id) as CollisionObject3D
		if not is_instance_valid(body) or not body.is_inside_tree():
			native.erase(id)
			continue
		if body.get_world_3d() != get_world_3d():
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
			if x > -6 and row[-1].distance_to(point) < 1.5:
				points.append(row[-1])
				points.append(point)
			if z > -6 and previous[x+6].distance_to(point) < 1.5:
				points.append(previous[x+6])
				points.append(point)
			row.append(point)
		previous = row
