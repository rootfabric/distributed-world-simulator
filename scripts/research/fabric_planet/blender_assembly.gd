extends Node3D
## A model-independent FABRIC assembly. Rest data uses metres and kg.
const TriangleSheet = preload("blender_triangle.gd")
const Graph = preload("fracture_graph.gd")
const Catalog = preload("sheet_catalog.gd")
const Paint = preload("ev_skin.gd")
const Glass = preload("blender_glass.gd")
const Geometry = preload("blender_body.gd")
const Cage = preload("crash_cage.gd")
const Spec = preload("crash_material.gd")
const SAMPLE := "res://tools/research/fabric_blender/Guard.fabric.json"
# Gameplay work per m² for normal / tangential separation.
const LINKS := {"weld":[4200000.0,5300000.0],"bolt":[1700000.0,2300000.0],"seal":[530000.0,810000.0]}
var graph := Graph.new()
var names := {}
var bodies := []
var body_for := {}
var colliders := []
var bounds := AABB()
var total := 0.0
var builds := 0
var shed := 0.0


static func valid3(v: Variant) -> bool:
	if not v is Array or v.size()!=3:
		return false
	for x in v:
		if typeof(x) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(x) or absf(x)>100000:
			return false
	return true


static func vec(v: Array) -> Vector3:
	return Vector3(v[0],v[1],v[2])


static func positive(x: Variant) -> bool:
	return typeof(x) in [TYPE_FLOAT,TYPE_INT] and is_finite(x) and x>0 and x<1e10


static func validate(data: Variant) -> String:
	if not data is Dictionary or data.get("format")!="FABRIC_ASSEMBLY_1":
		return "Неизвестный формат сборки"
	if not data.get("parts") is Array or data.parts.is_empty() or not data.get("joints") is Array:
		return "Нет деталей или списка креплений"
	var known := {}
	for p in data.parts:
		if not p is Dictionary or not p.get("id") is String or p.id.is_empty() or known.has(p.id):
			return "У детали отсутствует имя или имя повторяется"
		known[p.id] = true
		if not p.get("grade") is String or not Catalog.all().has(p.grade):
			return "Неизвестный материал • "+p.id
		if not positive(p.get("measure")) or typeof(p.get("mm")) not in [TYPE_FLOAT,TYPE_INT] or not (positive(p.mm) or p.mm==0):
			return "Неверный размер • "+p.id
		if not valid3(p.get("center")) or (p.get("color")!=null and not valid3(p.color)):
			return "Неверный центр или цвет • "+p.id
		if not p.get("vertices") is Array or not p.get("indices") is Array or p.indices.is_empty() or p.indices.size()%3:
			return "Нет треугольников • "+p.id
		for v in p.vertices:
			if not valid3(v):
				return "Неверная вершина • "+p.id
		for i in p.indices:
			if typeof(i) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(i) or i<0 or i>=p.vertices.size() or floorf(i)!=i:
				return "Неверный индекс • "+p.id
		if p.mm==0 and p.vertices.size()<4:
			return "Недостаточно точек объёма • "+p.id
		for j in range(0,p.indices.size(),3):
			var a := vec(p.vertices[int(p.indices[j])])
			var b := vec(p.vertices[int(p.indices[j+1])])
			var c := vec(p.vertices[int(p.indices[j+2])])
			if (b-a).cross(c-a).length_squared()<=1e-24:
				return "Вырожденный треугольник • "+p.id
	for e in data.joints:
		if not e is Dictionary or not known.has(e.get("a")) or not known.has(e.get("b")) or e.a==e.b:
			return "Крепление не соединяет две детали"
		if not LINKS.has(e.get("kind")) or not positive(e.get("mm2")) or not valid3(e.get("at")) or not valid3(e.get("axis")) or vec(e.axis).is_zero_approx():
			return "Неверные параметры крепления"
	return ""


func load_file(path: String) -> String:
	if graph.parts:
		return "Сборка уже загружена"
	if not FileAccess.file_exists(path):
		return "Не найден файл сборки"
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	var error := validate(data)
	if error:
		return error
	for p in data.parts:
		_part(p)
	for link in data.joints:
		var work: Array = LINKS[link.kind]
		graph.connect_parts(names[link.a],names[link.b],vec(link.at),vec(link.axis),link.mm2*1e-6,
			{"opening":work[0],"shear":work[1],"grain":0.0})
	for ids in graph.components(names.values()):
		_compile(ids,Transform3D.IDENTITY)
	return ""


# Give an open sheet a small volume for contact without doubling its visual area.
static func proxy(faces: PackedVector3Array,mm: float) -> ConvexPolygonShape3D:
	var shape := ConvexPolygonShape3D.new()
	shape.margin = 0.001
	if mm==0:
		shape.points = faces
		return shape
	var pts := PackedVector3Array()
	for j in range(0,faces.size(),3):
		var n := (faces[j+1]-faces[j]).cross(faces[j+2]-faces[j]).normalized()*(mm*0.0005)
		for i in range(j,j+3):
			pts.append(faces[i]+n)
			pts.append(faces[i]-n)
	shape.points = pts
	return shape


func _part(p: Dictionary) -> void:
	var profile := Catalog.get_profile(p.grade)
	var kg: float = p.measure*profile.density*(p.mm*0.001 if p.mm>0 else 1.0)
	var center := vec(p.center)
	var id := graph.add_part(center,kg)
	total += kg
	names[p.id] = id
	var points := PackedVector3Array()
	for vertex in p.vertices:
		points.append(vec(vertex))
	var mesh := Geometry.bake({"pts":points,"indices":PackedInt32Array(p.indices)},Vector3.ZERO)
	var box := mesh.get_aabb()
	box.position += center
	bounds = box if id==0 else bounds.merge(box)
	var faces := mesh.get_faces()
	var col := CollisionShape3D.new()
	col.shape = proxy(faces,p.mm)
	colliders.append(col)
	var skin := Paint.SkinPanel.new()
	col.add_child(skin)
	var node := Paint.mesh(skin,mesh,Vector3.ZERO,profile.tint)
	if p.mm>0:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if p.get("color")!=null:
		node.material_override.albedo_color = Color(p.color[0],p.color[1],p.color[2]).linear_to_srgb()
	var part: Dictionary = graph.parts[id]
	part.merge({"name":p.id,"grade":profile,"mm":p.mm,"skin":skin,"faces":faces,"work":0.0,
		"bounds":Geometry.bounds_of(faces)})
	if profile.response=="glass":
		node.material_override = Glass.material()
	elif profile.response=="metal" and p.mm>0:
		var color: Color = node.material_override.albedo_color
		node.free()
		part.cell = TriangleSheet.new(skin,points,PackedInt32Array(p.indices),profile,p.mm,color)
		part.base_kg = kg
	elif profile.response=="metal":
		var size := (box.position-center).abs().max((box.end-center).abs())*2
		var spec := {"material":Spec.Kind.SHEET if p.mm>0 else Spec.Kind.FRAME,
			"style":"sheet" if p.mm>0 else "frame","at":Vector3.ZERO,"size":size.max(Vector3.ONE*maxf(.004,p.mm*.001))}
		part.cell = Cage.new(spec,col.shape,true)
		skin.prepare(part.cell,false)
		skin.set_meta("ray_state",{"faces":faces,"rest":faces,"bounds":part.bounds,
			"offsets":part.cell.offsets.duplicate(),"compression":Vector3.ZERO})
	else:
		node.material_override.cull_mode = BaseMaterial3D.CULL_DISABLED


func _compile(ids: Array,frame: Transform3D,old: RigidBody3D=null) -> void:
	var center := Vector3.ZERO
	var kg := 0.0
	for id in ids:
		var p: Dictionary = graph.parts[id]
		center += p.center*p.kg
		kg += p.kg
	center /= kg
	var body := RigidBody3D.new()
	body.mass = kg
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3.ZERO
	body.transform = frame.translated_local(center)
	body.set_meta("center",center)
	body.set_meta("ids",ids)
	for id in ids:
		var col: CollisionShape3D = colliders[id]
		if old:
			old.remove_child(col)
		col.position = graph.parts[id].center-center
		body.add_child(col)
		body_for[id] = body
	add_child(body)
	if old:
		body.angular_velocity = old.angular_velocity
		body.linear_velocity = old.linear_velocity+old.angular_velocity.cross(body.position-old.position-old.basis*old.center_of_mass)
	bodies.append(body)
	builds += 1


func pick(origin: Vector3,ray: Vector3) -> Dictionary:
	var best := INF
	var hit := {}
	for id in colliders.size():
		if not body_for.has(id):
			continue
		var col: CollisionShape3D = colliders[id]
		var start := col.to_local(origin)
		var dir := col.global_basis.inverse()*ray
		var p: Dictionary = graph.parts[id]
		if p.get("cell") is TriangleSheet:
			var h: Dictionary = p.cell.hit(start,dir,best)
			if h:
				h.id = id
				h.dir = dir.normalized()
				best = h.distance
				hit = h
			continue
		if p.bounds.intersects_ray(start,dir)==null:
			continue
		var f: PackedVector3Array = p.faces
		for i in range(0,f.size(),3):
			var q = Geometry3D.ray_intersects_triangle(start,dir,f[i],f[i+1],f[i+2])
			if q!=null and start.distance_to(q)<best:
				best = start.distance_to(q)
				hit = {"id":id,"point":q,"axis":(f[i+1]-f[i]).cross(f[i+2]-f[i]).normalized(),
					"dir":dir.normalized()}
	return hit


func strike(hit: Dictionary,joules: float) -> Dictionary:
	if not hit or joules<=0 or not is_finite(joules):
		return {}
	var id: int = hit.id
	var p: Dictionary = graph.parts[id]
	if not body_for.has(id):
		return {}
	var body: RigidBody3D = body_for[id]
	var response: Dictionary = p.grade
	var q: float = joules/p.kg
	if not p.get("cell") is TriangleSheet:
		p.work += q
	if response.response=="glass" and q>=response.dent:
		Glass.mark(p.skin.get_child(0).material_override,hit.point,hit.axis,p.work)
	elif p.get("cell") is TriangleSheet:
		var sheet: TriangleSheet = p.cell
		if not sheet.strike(hit,hit.dir,joules*(1.0-response.transfer),false):
			return {}
		p.work += q
		var kg: float = 0.0 if sheet.lost==sheet.live.size() else p.base_kg*sheet.mass/sheet.original
		var loss: float = maxf(0,p.kg-kg)
		shed += loss
		p.kg = kg
		if sheet.lost==sheet.live.size():
			return _clear_panel(id,body)
		if loss>0:
			body.mass -= loss
			var focus := Vector3.ZERO
			for member in body.get_meta("ids"):
				focus += colliders[member].position*graph.parts[member].kg
			body.center_of_mass = focus/body.mass
	elif response.response=="metal" and q>=response.dent:
		p.cell.indent(hit.point,hit.dir,minf(1.0,q/response.bend))
		if p.cell.changed:
			p.skin.apply_cage(p.cell,false)
			var state := Geometry.refit(p.skin,p.cell)
			p.faces = state.faces
			p.bounds = state.bounds
			colliders[id].shape = proxy(p.faces,p.mm)
	var result := graph.load_front(body.get_meta("ids"),p.center+hit.point,hit.dir,joules*response.transfer,id)
	var direction: Vector3 = body.basis*hit.dir
	if result and result.groups.size()>1:
		var frame := body.transform.translated_local(-body.get_meta("center"))
		bodies.erase(body)
		for ids in result.groups:
			_compile(ids,frame,body)
		body.free()
	var struck: RigidBody3D = body_for[id]
	struck.sleeping = false
	struck.linear_velocity += direction*minf(sqrt(2*joules)/struck.mass,3.0)
	return result


func _clear_panel(id: int,body: RigidBody3D) -> Dictionary:
	var remaining: Array = body.get_meta("ids").duplicate()
	remaining.erase(id)
	var before := graph.broken
	for i in graph.adjacent[id]:
		if graph.bonds[i].damage<1.0:
			graph.bonds[i].damage = 1.0
			graph.broken += 1
	var groups := graph.components(remaining)
	bodies.erase(body)
	body_for.erase(id)
	var frame := body.transform.translated_local(-body.get_meta("center"))
	for ids in groups:
		_compile(ids,frame,body)
	body.free()
	return {"groups":groups,"severed":graph.broken-before}
