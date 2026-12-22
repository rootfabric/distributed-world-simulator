extends RefCounted
## Query the geometry actually on screen, including bodies which just
## changed between dynamic and static, independently of the physics flush.
const Slab = preload("mono_slab.gd")
var origin: Vector3
var tip: Vector3
var hit := {}


func _take(tower: Node3D,kind: String,key: int,at: Vector3) -> void:
	if origin.distance_squared_to(at)>=origin.distance_squared_to(tip):
		return
	tip = at
	hit = {"tower":tower,"kind":kind,"key":key,"at":at}


func _boxes(tower: Node3D,kind: String,key: int,body: Node3D,parts: Array) -> void:
	var start := body.to_local(origin)
	var stop := body.to_local(tip)
	for box in parts:
		var point = box.intersects_segment(start,stop)
		if point!=null:
			stop = point
			_take(tower,kind,key,body.to_global(point))


func _folded(tower: Node3D,kind: String,key: int,body: Node3D,form) -> void:
	var face: Dictionary = form.trace.intersect_segment(body.to_local(origin),body.to_local(tip))
	if not face.is_empty():
		_take(tower,kind,key,body.to_global(face.position))


func _wall(tower: Node3D,key: int,wall: Node3D) -> void:
	var start := wall.to_local(origin)
	var stop := wall.to_local(tip)
	if AABB(Vector3(0,0,-0.4),Vector3(6,3,0.71)).intersects_segment(start,stop)==null:
		return
	for tile in wall.tiles:
		if not tile.get_child_count():
			continue
		var mesh: ArrayMesh = tile.get_child(1).mesh
		if mesh.get_aabb().intersects_segment(start,stop)==null:
			continue
		# Cached with the shared tile shape. A local rebuild gets a new shape.
		var shape: ConcavePolygonShape3D = tile.get_child(0).shape
		if not shape.has_meta("pick_mesh"):
			var triangles := TriangleMesh.new()
			triangles.create_from_faces(shape.get_faces())
			shape.set_meta("pick_mesh",triangles)
		var tri: TriangleMesh = shape.get_meta("pick_mesh")
		var face := tri.intersect_segment(start,stop)
		if face.is_empty():
			continue
		stop = face.position
		_take(tower,"wall",key,wall.to_global(stop))


func cast(towers: Array,start: Vector3,stop: Vector3) -> Dictionary:
	origin = start
	tip = stop
	hit = {}
	for b in towers:
		for i in b.walls.size():
			if b.walls[i].live:
				_wall(b,i,b.walls[i])
		for i in b.decks:
			var deck: StaticBody3D = b.decks[i]
			if deck.has_meta("fold"):
				_folded(b,"deck",i,deck,deck.get_meta("fold"))
				continue
			var size: Vector3 = deck.get_child(0).shape.size
			_boxes(b,"deck",i,deck,[AABB(-size*0.5,size)])
		for i in b.ends:
			var g: Dictionary = b.ends[i]
			if g.body.has_meta("fold"):
				_folded(b,"end",i,g.body,g.body.get_meta("fold"))
			else:
				_boxes(b,"end",i,g.body,g.parts)
		for kind in ["parked","active"]:
			var groups: Array = b.debris.get(kind)
			for i in groups.size():
				var g: Dictionary = groups[i]
				if g.form==null:
					_boxes(b,kind,i,g.body,g.parts)
				else:
					_folded(b,kind,i,g.body,g.form)
	if hit.get("kind")=="wall":
		var wall = hit.tower.walls[hit.key]
		var point: Vector3 = wall.to_local(hit.at)
		var uv := Vector2(point.x,point.y)
		# Rough crater rims and window reveals may project exactly onto the
		# missing neighbour. Only snap within the immediately adjacent cells.
		var cell_id := Slab.cell(uv)
		if cell_id>=0 and wall.slab.surface(cell_id)>0:
			hit.point = uv
			return hit
		var center := Vector2i((uv/Slab.P).floor())
		var distance := INF
		for y in range(maxi(0,center.y-1),mini(Slab.NY,center.y+2)):
			for x in range(maxi(0,center.x-1),mini(Slab.NX,center.x+2)):
				var id := y*Slab.NX+x
				if wall.slab.surface(id)<=0:
					continue
				var cell := Slab.point(id)
				var sample := uv.clamp(cell-Vector2.ONE*(Slab.P*0.49999),cell+Vector2.ONE*(Slab.P*0.49999))
				if sample.distance_squared_to(uv)<distance:
					hit.point = sample
					distance = sample.distance_squared_to(uv)
		if not hit.has("point"):
			return {}
	return hit
