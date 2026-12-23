extends RefCounted
## Immutable Blender rest geometry, shared between Lyra instances.
const FILE := "res://scripts/research/fabric_planet/blender_lyra.bin"
const Finish = preload("blender_finish.gdshader")
const Surface = preload("shell_surface.gd")
const BodySheet = preload("door_panel.gd")
const Paint = preload("ev_skin.gd")
const Fittings = preload("door_parts.gd")
const PIVOT := Vector3(0.82,0.95,0)
static var asset_hash := ""
static var pieces := {}
static var weights := {}


static func load_body() -> void:
	if pieces:
		return
	asset_hash = FileAccess.get_sha256(FILE)
	var stream := FileAccess.open(FILE,FileAccess.READ)
	var magic := stream.get_buffer(4).get_string_from_ascii()
	assert(magic=="LYR1")
	for group in stream.get_32():
		var length := stream.get_32()
		var count := stream.get_32()
		var num_indices := stream.get_32()
		var header := stream.get_buffer(length).get_string_from_ascii().split(" ")
		var key := header[0]
		var coords := stream.get_buffer(count*12).to_float32_array()
		var pts := PackedVector3Array()
		for j in range(0,coords.size(),3):
			pts.append(Vector3(coords[j],coords[j+1],coords[j+2]))
		if not pieces.has(key):
			pieces[key] = {"solids":[]}
		var part: Dictionary = pieces[key]
		if header[1]=="solid":
			part.solids.append({"pts":pts,"indices":stream.get_buffer(num_indices*4).to_int32_array(),
				"color":header[3],"name":header[2]})
		else:
			part[header[1]] = pts
			if header[1]=="shell":
				assert(count==Surface.N)
				part.tint = Color(header[3])
	assert(stream.get_position()==stream.get_length() and pieces.size()==31)


static func local_point(p: Dictionary,point: Vector3) -> Vector3:
	var q: Vector3 = point-p.center
	if p.style=="door":
		return PIVOT+Vector3(p.side*q.x,q.y,p.side*q.z)
	return q


static func sample(u: float,v: float,p: Dictionary) -> Vector3:
	var i := roundi(v*Surface.NY)*Surface.W+roundi(u*Surface.NX)
	return local_point(p,pieces[p.key].shell[i])


static func gauge(key: String) -> float:
	return 0.0009 if key=="roof" or key.begins_with("door") else 0.0008


static func weigh(model: RefCounted) -> void:
	load_body()
	if not weights:
		var inner := Surface.new(BodySheet.sample.bind(false),"steel",0.0008)
		for key in pieces:
			if not pieces[key].has("shell"):
				continue
			var part: Dictionary = model.parts[model.ids[key]]
			var skin := Surface.new(sample.bind(part),"steel",gauge(key))
			if part.style=="door":
				weights[key] = skin.mass+inner.mass+Fittings.RIB_KG+Fittings.FRAME_KG+Fittings.GLASS_KG
			else:
				# Fixed backing / reinforcements remain with the carrier.
				weights[key] = skin.mass+(6.0 if key=="roof" else 1.5)
	for key in weights:
		var part: Dictionary = model.parts[model.ids[key]]
		part.kg = weights[key]+(3.0 if model.reinforced and part.style=="door" else 0.0)


static func mount(door: Node3D,p: Dictionary) -> void:
	door.outer_sample = sample.bind(p)
	door.outer_key = "lyra/"+p.key
	door.outer_color = pieces[p.key].tint
	door.finish = Finish
	for item in pieces[p.key].solids:
		door.trim.append({"mesh":bake(item,p.center),"color":item.color,"side":p.side})
	for point in pieces[p.key].window:
		door.outline.append(local_point(p,point))


static func shape(skin: Node3D,p: Dictionary) -> BodySheet:
	var panel := BodySheet.new(skin,true,sample.bind(p),gauge(p.key),"lyra/"+p.key)
	panel.paint.shader = Finish
	panel.paint.set_shader_parameter("tint",pieces[p.key].tint)
	return panel


static func bake(item: Dictionary,center: Vector3) -> ArrayMesh:
	if item.has("mesh"):
		return item.mesh
	var raw := []
	raw.resize(Mesh.ARRAY_MAX)
	var pts: PackedVector3Array = item.pts.duplicate()
	var indices: PackedInt32Array = item.indices
	var normals := PackedVector3Array()
	normals.resize(pts.size())
	for i in pts.size():
		pts[i] -= center
	for j in range(0,indices.size(),3):
		var a := indices[j]
		var b := indices[j+1]
		var c := indices[j+2]
		var n := (pts[c]-pts[a]).cross(pts[b]-pts[a]).normalized()
		for k in [a,b,c]:
			normals[k] += n
	for i in normals.size():
		normals[i] = normals[i].normalized()
	raw[Mesh.ARRAY_VERTEX] = pts
	raw[Mesh.ARRAY_NORMAL] = normals
	raw[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,raw)
	item.mesh = mesh
	return mesh


# Reuse the rest triangles and match the 27-point deformation shader.
# Only refit on a query after a strike or a change in elastic compression.
static func refit(skin: Node3D,cell: RefCounted) -> Dictionary:
	var state: Dictionary = skin.get_meta("ray_state")
	if state.compression==cell.compression and state.offsets==cell.offsets:
		return state
	var axis: Vector3 = cell.compression.normalized()
	var thickness := maxf(0.0001,axis.abs().dot(cell.size))
	var faces := PackedVector3Array()
	for point in state.rest:
		var q: Vector3 = point+cell.displacement(point)-cell.shift
		faces.append(q-cell.compression*(q.dot(axis)/thickness))
	state.compression = cell.compression
	state.offsets = cell.offsets.duplicate()
	state.faces = faces
	state.bounds = bounds_of(faces)
	return state


static func bounds_of(faces: PackedVector3Array) -> AABB:
	var box := AABB(faces[0],Vector3.ZERO)
	for point in faces:
		box = box.expand(point)
	return box.grow(0.001)


static func fit(skin: Node3D,p: Dictionary,cell: RefCounted) -> Shape3D:
	var part: Dictionary = pieces[p.key]
	for item in part.solids:
		var node := Paint.mesh(skin,bake(item,p.center),Vector3.ZERO,item.color)
		if item.name in ["lagoon","glass"]:
			node.set_meta("finish",1 if item.name=="lagoon" else 2)
		if item.name=="rubber":
			node.set_meta("tyre",true)
	if p.key in ["front","rear"]:
		Paint.box(skin,Vector3.ZERO,p.size,"344452")
	if p.key.begins_with("post"):
		Paint.box(skin,Vector3(signf(p.center.x)*1.634,0.905,p.center.z)-p.center,
			Vector3(0.09,0.72,0.11),"1c2936")
	skin.prepare(cell,false)
	for node in skin.get_children():
		if node.mesh is ArrayMesh:
			node.material_override.set_shader_parameter("smooth_body",true)
			node.material_override.set_shader_parameter("finish",node.get_meta("finish",0))
	if p.style=="wheel":
		return null
	if not part.has("hull"):
		var points := PackedVector3Array()
		var faces := PackedVector3Array()
		for node in skin.get_children():
			for vertex in node.mesh.get_faces():
				faces.append(node.transform*vertex)
			for vertex in node.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
				points.append(node.transform*vertex)
		var hull := ConvexPolygonShape3D.new()
		hull.points = points
		hull.set_meta("faces",faces)
		part.hull = hull
		part.bounds = bounds_of(faces)
	var rest: PackedVector3Array = part.hull.get_meta("faces")
	skin.set_meta("ray_state",{"rest":rest,"faces":rest,"bounds":part.bounds,
		"compression":cell.compression,"offsets":cell.offsets.duplicate()})
	return part.hull
