extends Node3D

# Geometry is local to the spawn tangent frame. The network supplies positions
# in metres; world streaming can move the render origin without rebuilding tape.
const Projector = preload("res://scripts/app/earth_surface_render_projector.gd")
const CORNERS := [Vector2(-80, -140), Vector2(80, -140), Vector2(80, 20), Vector2(-80, 20)]
const SPANS := 40
const RED := Color("e63b20")
const WHITE := Color("fff7e5")
const GRAPHITE := Color("21383f")
const MINT := Color("8de4c8")
var station := preload("earth_station.gd").new()
var anchor: Transform3D
var post_count := 0
var _geometry := SurfaceTool.new()
var _sample: Callable
var _server := false
var _sign_index := 0
var _part: Node3D
var _boxes := []
var _surface := StandardMaterial3D.new()


func setup(world, direction: Vector3, map_direction: Callable) -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	anchor = Projector.create_surface_anchor(world.get_surface_point(direction))
	var inverse := anchor.affine_inverse()
	_sample = func(point: Vector2) -> Vector3:
		return inverse * world.get_surface_point(map_direction.call(point.x, point.y))
	_setup_parts(false)
	project(world)


func setup_server(map) -> void:
	_sample = func(p: Vector2) -> Vector3: return map.point(p.x,0,p.y)
	_setup_parts(true)


func _setup_parts(server: bool) -> void:
	_server = server
	add_child(station)
	station.setup(server)
	_surface.vertex_color_use_as_albedo = true
	_surface.cull_mode = BaseMaterial3D.CULL_DISABLED
	_surface.roughness = 0.76
	_sign(Vector3(-1.87, 0, -5.1), Vector3.BACK, "СНАРЯЖЕНИЕ", "E   Взять    ·    Tab   Рюкзак")
	_sign(Vector3(1.87, 0, -5.1), Vector3.BACK, "СУНДУКИ", "E   Открыть    ·    ЛКМ   Кирка")
	for i in CORNERS.size():
		_edge(CORNERS[i], CORNERS[(i + 1) % CORNERS.size()])
	# First visible from the start, off the line of sight to tools and peers.
	_sign(_sample.call(Vector2(-20.0, -4.8)), Vector3.BACK, "ПОЛИГОН   B", "Земля за лентой")
	var hill := preload("hill/hill_field.gd")
	_sign(Vector3(-10.6,0,-3.8),Vector3.BACK,"←  ОБВАЛЫ","За домом слева   •   15 м")
	for i in hill.CENTERS.size():
		_sign(Vector3(hill.CENTERS[i]-2.0,0,-9.55),Vector3.BACK,"%d   %s" % [i+1,hill.TITLES[i]],hill.NAMES[i])
	_sign(Vector3(-13.3,0,-8.5),Vector3.BACK,"ЛОПАТА","J  засыпка   •   K  трамбовка")
	station.refresh()
	_sample = Callable()


func _begin() -> void:
	_boxes = []
	if _server:
		_part = StaticBody3D.new()
	else:
		_part = MeshInstance3D.new()
		_geometry.begin(Mesh.PRIMITIVE_TRIANGLES)
		_geometry.set_smooth_group(-1)


func _finish(key: String, material: String) -> void:
	if not _server:
		_geometry.set_material(_surface)
		_geometry.generate_normals()
		_part.mesh = _geometry.commit()
		_geometry.clear()
	add_child(_part)
	station.register(key,_part,material,_boxes)


func project(world) -> void:
	transform = Projector.project_anchor(anchor, world.get_render_origin(), world.basis)


func _edge(a: Vector2, b: Vector2) -> void:
	var left: Vector3 = _sample.call(a)
	var along := (b - a).normalized()
	var inward := Vector3(-along.y, 0.0, along.x)
	for span in SPANS:
		var next := a.lerp(b, float(span + 1) / SPANS)
		var right: Vector3 = _sample.call(next)
		_post(left, span % 5 == 0)
		if span == SPANS / 2 + 4:
			_sign(left + inward * 0.08, inward, "ЗЕМЛЯ   A", "Переход через ленту")
			_sign(left - inward * 0.08, -inward, "ПОЛИГОН   B", "Переход через ленту")
		_begin()
		_ribbon(left, right, 0.97, 0.145)
		_ribbon(left, right, 0.47, 0.07)
		_finish("tape/" + str(post_count),"fabric")
		left = right


func _ribbon(a: Vector3, b: Vector3, height: float, width: float) -> void:
	# The flexible boundary admits walkers crossing between regions.
	# It still catches loose objects and can be cut with the pick.
	if _server:
		var size := Vector3(0.025,width+0.06,0.025) + (b-a).abs()
		station._shape(_part,(a+b)*0.5+Vector3.UP*(height+width*0.5-0.03),size)
		return
	var bottom := a + Vector3.UP * height
	var top := bottom + Vector3.UP * width
	for stripe in 10:
		var t := float(stripe + 1) * 0.1
		var sag := 0.23 * t * (1.0 - t)
		var next_bottom := a.lerp(b, t) + Vector3.UP * (height - sag)
		var next_top := next_bottom + Vector3.UP * width
		if stripe < 9:
			next_top += (b - a).normalized() * width * 0.65
		_quad(bottom, next_bottom, next_top, top, WHITE if stripe % 2 == 0 else RED)
		bottom = next_bottom
		top = next_top


func _post(base: Vector3, marked: bool) -> void:
	post_count += 1
	_begin()
	_box(base + Vector3.UP * 0.04, Vector3(0.22, 0.22, 0.22), GRAPHITE)
	_box(base + Vector3.UP * 0.63, Vector3(0.075, 1.16, 0.075), GRAPHITE)
	_box(base + Vector3.UP * 1.19, Vector3(0.09, 0.12, 0.09), WHITE)
	_box(base + Vector3.UP * 1.28, Vector3(0.10, 0.08, 0.10), RED)
	if marked:
		_box(base + Vector3.UP * 0.73, Vector3(0.085, 0.19, 0.085), WHITE)

	_finish("post/" + str(post_count),"wood")


func _sign(base: Vector3, normal: Vector3, title: String, caption: String) -> void:
	_begin()
	_sign_index += 1
	var facing := Basis(Vector3.UP.cross(normal), Vector3.UP, normal)
	_box(base + Vector3.UP * 0.7, Vector3(0.065, 1.56, 0.065), GRAPHITE)
	var centre := base + Vector3.UP * 1.84
	_box(centre, Vector3(2.1, 0.76, 0.07), GRAPHITE, facing)
	_box(centre + Vector3.UP * 0.36, Vector3(2.1, 0.045, 0.075), RED, facing)
	_finish("sign/" + str(_sign_index),"wood")
	if _server:
		return
	for headline in [true, false]:
		var label := Label3D.new()
		label.text = title if headline else caption
		label.font_size = 72 if headline else 36
		label.pixel_size = 0.0035
		label.outline_size = 0
		label.modulate = WHITE if headline else MINT
		label.double_sided = false
		label.transform = Transform3D(facing, centre + normal * 0.041 + Vector3.UP * (0.095 if headline else -0.17))
		_part.add_child(label)


func _box(centre: Vector3, size: Vector3, color: Color, frame := Basis.IDENTITY) -> void:
	var bounds := Transform3D(frame,Vector3.ZERO) * AABB(-size*0.5,size)
	_boxes.append(station._obstacle(centre,bounds.size))
	if _server:
		station._shape(_part,centre,bounds.size)
		return
	var half := [frame.x * size.x * 0.5, frame.y * size.y * 0.5, frame.z * size.z * 0.5]
	for i in 3:
		var u: Vector3 = half[(i + 1) % 3]
		var v: Vector3 = half[(i + 2) % 3]
		for side in [-1, 1]:
			var p: Vector3 = centre + half[i] * side
			var x: Vector3 = u * side
			_quad(p - x - v, p - x + v, p + x + v, p + x - v, color)


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	_geometry.set_color(color)
	for vertex in [a, b, c, a, c, d]:
		_geometry.add_vertex(vertex)
