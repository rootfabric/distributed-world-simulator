extends Node3D

const Model = preload("assembly.gd")
const Parts = Model.Parts
const Catalog = Parts.Blueprint.Catalog
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
var bins := []
var nodes := {}
var materials := {}


func _exit_tree() -> void:
	clear_bins()


func clear_bins() -> void:
	for key in bins:
		Movement.earth_walls.erase(key)
		Movement.earth_wall_radius.erase(key)
	bins.clear()


func material(key: String,stock := "") -> StandardMaterial3D:
	var cache_key := key+"/"+stock
	if materials.has(cache_key):
		return materials[cache_key]
	var m := StandardMaterial3D.new()
	m.roughness = .7
	if key in ["yes","no"]:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = Color(.15,1,.68,.52) if key=="yes" else Color(1,.22,.13,.55)
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	else:
		m.albedo_color = Color(Parts.PALETTE.get(key,key))
		if key in ["lens","charge"]:
			m.emission_enabled = true
			m.emission = m.albedo_color
			m.emission_energy_multiplier = 1.5
		if key in ["zinc","frame"]:
			m.metallic = .32
		if not stock.is_empty():
			Parts.Blueprint.Stock.shade(m,stock)
	materials[cache_key] = m
	return m


func _wedge(size: Vector3) -> PackedVector3Array:
	var v := size*.5
	return PackedVector3Array([Vector3(-v.x,-v.y,-v.z),Vector3(v.x,-v.y,-v.z),
		Vector3(-v.x,-v.y,v.z),Vector3(v.x,-v.y,v.z),Vector3(-v.x,v.y,-v.z),Vector3(v.x,v.y,-v.z)])


func mesh(parent: Node3D, box: AABB, color: String, kind := "box", axes := Basis.IDENTITY,stock := "") -> void:
	var instance := MeshInstance3D.new()
	if kind in Catalog.NAMES:
		instance.mesh = Catalog.mesh(kind)
	elif kind=="cylinder":
		var cylinder := CylinderMesh.new()
		cylinder.height = box.size.y
		cylinder.top_radius = box.size.x*.5
		cylinder.bottom_radius = cylinder.top_radius
		instance.mesh = cylinder
	elif kind=="wedge":
		var vertices := _wedge(box.size)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_smooth_group(-1)
		for i in [0,2,1,1,2,3,0,1,4,4,1,5,0,4,2,1,3,5,4,5,2,2,5,3]:
			st.add_vertex(vertices[i])
		st.generate_normals()
		instance.mesh = st.commit()
	else:
		var shape := BoxMesh.new()
		shape.size = box.size
		instance.mesh = shape
	instance.material_override = material(color,stock)
	instance.basis = axes*Basis.from_scale(box.size) if kind in Catalog.NAMES else axes
	instance.position = box.get_center()
	parent.add_child(instance)


func part(row: Dictionary, server: bool, ghost := "") -> Node3D:
	var node := StaticBody3D.new() if server else Node3D.new()
	node.transform = Parts.pose(row)
	if row.k=="floor" and row.parent==0 and row.t<4 and not ghost.is_empty():
		node.position.y += .02
	for item in Parts.solids(row):
		var box: AABB = item[0]
		var axes: Basis = item[3] if item.size()>3 else Basis.IDENTITY
		var local_size := (axes.transposed()*box.size).abs()
		box = AABB(box.get_center()-local_size*.5,local_size)
		var kind: String = item[2] if item.size()>2 else "box"
		if kind in Parts.Geo.PITCHED:
			var angle := Parts.Geo.pitch(kind,box.size)
			var dim := Parts.Geo.panel_size(box.size,angle)
			box = AABB(box.get_center()-dim*.5,dim)
			axes = axes*Basis(Vector3.RIGHT,angle)
		if server:
			var collider := CollisionShape3D.new()
			if kind in Catalog.NAMES:
				collider.shape = Catalog.collider(kind,box.size)
			elif kind=="cylinder":
				var cylinder := CylinderShape3D.new()
				cylinder.radius = box.size.x*.5
				cylinder.height = box.size.y
				collider.shape = cylinder
			elif kind=="wedge":
				var wedge := ConvexPolygonShape3D.new()
				wedge.points = _wedge(box.size)
				collider.shape = wedge
			else:
				var shape := BoxShape3D.new()
				shape.size = box.size
				collider.shape = shape
			collider.position = box.get_center()
			collider.basis = axes
			node.add_child(collider)
		else:
			var shade: String = item[1] if ghost.is_empty() else ghost
			if not row.get("grid_enabled",true) and shade in ["lens","charge"]:
				shade = "rubber"
			mesh(node,box,shade,kind,axes,item[4] if item.size()>4 else "")
	if server or not ghost.is_empty() or row.has("damage"):
		return node
	match row.k:
		"wall","half":
			for i in range(-3,4):
				mesh(node,AABB(Vector3(.24*i-.006,.01,.05),Vector3(.012,2.38 if row.k=="wall" else 1.08,.003)),"zinc")
		"floor","roof":
			var y := .003 if row.k=="floor" else .08
			for i in range(-4,4):
				mesh(node,AABB(Vector3(i*.25+.002,y,-.995),Vector3(.246,.009,1.99)),"timber" if row.k=="floor" else "zinc")
		"cube","block":
			var side := 1.0 if row.k=="block" else .5
			for y in [.025,side-.055]:
				mesh(node,AABB(Vector3(-side*.5-.002,y,-side*.5-.002),Vector3(side+.004,.03,side+.004)),"frame")
		"table":
			for i in range(4):
				mesh(node,AABB(Vector3(-.797,.9,-.396+.2*i),Vector3(1.594,.006,.193)),"timber")
		"board":
			for x in [-.47,.43]:
				mesh(node,AABB(Vector3(x,.11,.04),Vector3(.04,1.07,.004)),"trim")
			for x in [-.32,.02]:
				mesh(node,AABB(Vector3(x,.63,.04),Vector3(.30,.016,.004)),"safety")
		"crate":
			mesh(node,AABB(Vector3(-.115,.28,.25),Vector3(.23,.06,.025)),"rubber")
	return node


func apply(model: Model, server: bool) -> void:
	clear_bins()
	var next := {}
	for row in model.rows:
		var id: int = row.id
		if nodes.has(id) and nodes[id].row==row:
			next[id] = nodes[id]
			nodes.erase(id)
		else:
			var node := part(row,server)
			add_child(node)
			next[id] = {"node":node,"row":row}
		for box: AABB in model.shapes[id]:
			var p := box.get_center()
			var key := Vector2(p.x,p.z).snapped(Vector2(5,5))+Vector2(.042,.042)
			if not Movement.earth_walls.has(key):
				Movement.earth_walls[key] = []
				bins.append(key)
			Movement.earth_walls[key].append(Movement.walking_box(box))
			# The centre may be snapped by 2.5 m plus the walking clearance.
			var radius := maxf(box.size.x,box.size.z)*.5+3.0
			if radius>Movement.earth_wall_radius.get(key,6.0):
				Movement.earth_wall_radius[key] = radius
	for entry in nodes.values():
		entry.node.free()
	nodes = next
