extends Node3D
const PlanetTrees = preload("res://scripts/world/planetary/streaming/earth_trunks.gd")
const Space = preload("res://tools/treegen/trunk_space.gd")
const Cut = preload("res://tools/treegen/trunk_cut.gd")
var builder := Space.Grove.Builder.new()
var pieces := {}
var loose := {}


# Use the replicated timber axis even when the mesh origin is at the stump.
# Only the server can remove the piece and credit its volume.
func pickup_prompt(eye: Vector3, forward: Vector3, direct_distance: float) -> String:
	var end := eye + forward * Space.REACH
	var best := INF
	var prompt := ""
	for row in loose.values():
		var at: Transform3D = row.at
		var half_axis: Vector3 = at.basis.y * row.length * 0.5
		if eye.distance_to(at.origin) > Space.REACH + half_axis.length():
			continue
		var pair := Geometry3D.get_closest_points_between_segments(
			eye, end, at.origin - half_axis, at.origin + half_axis)
		var gap := pair[0].distance_to(pair[1])
		var distance := eye.distance_to(pair[1])
		if distance > Space.REACH or gap >= maxf(0.25, row.radius):
			continue
		if direct_distance <= distance:
			continue
		var score := gap + distance * 0.002
		if score < best:
			best = score
			prompt = "E — Подобрать доску" if row.board else "E — Подобрать бревно"
	return prompt


func pose(a: Array) -> Transform3D:
	return Transform3D(Basis(Quaternion(a[3],a[4],a[5],a[6]).normalized()),Vector3(a[0],a[1],a[2]))


func part(id: String) -> MeshInstance3D:
	if not pieces.has(id):
		var node := MeshInstance3D.new()
		add_child(node)
		pieces[id] = node
	return pieces[id]


func _tree(data: Dictionary, cell: Vector2i) -> Dictionary:
	if data.has("planet_tree"):
		return PlanetTrees.unpack(data.planet_tree)
	var groups := {}
	builder._cluster(cell,Space.Grove.SIMPLE,groups,data.has("range_tree"))
	var tree: Dictionary = groups[Space.Grove.STAND][0]
	if data.has("range_tree"):
		# The local origin is also the exact key for hiding the uncut instance.
		var saved := PlanetTrees.unpack(data.range_tree)
		tree.pose = Transform3D(saved.pose.basis,tree.pose.origin)
	return tree


func receive(grove: Space.Grove, data: Dictionary) -> void:
	if data.has("gone"):
		loose.erase(data.gone)
		if pieces.has(data.gone):
			pieces[data.gone].queue_free()
			pieces.erase(data.gone)
		return
	var id: String = data.id
	if not data.has("cell"):
		if not data.get("wall", false):
			loose[id] = {"at":pose(data.at), "length":data.length, "radius":data.radius, "board":data.board}
		if data.has("source"):
			var cell := Vector2i(data.source[0],data.source[1])
			var key := "tree/%d/%d" % [cell.x,cell.y]
			if pieces.has(key):
				pieces[id] = pieces[key]
				pieces.erase(key)
			else:
				var row := _tree(data,cell)
				var node := part(id)
				node.mesh = Cut.split(Space.Grove.TEMPLATES[row.group],data.cut/row.pose.basis.y.length())[1]
				node.set_meta("offset",top_offset(row,data.cut))
			pieces[id].transform = pose(data.at) * pieces[id].get_meta("offset")
			pieces[id].set_meta("center",pose(data.at).origin)
			return
		if pieces.has(id):
			pieces[id].transform = pose(data.at)
			return
		var piece := part(id)
		if data.get("wall",false):
			piece.transform = pose(data.at)
			for j in 8:
				var plank := MeshInstance3D.new()
				plank.mesh = BoxMesh.new()
				plank.mesh.size = Vector3(1,0.123,0.04)
				plank.position.y = (j-3.5)*0.125
				var finish := StandardMaterial3D.new()
				finish.albedo_color = Color("b17a48").lightened((j%3)*0.045)
				plank.material_override = finish
				piece.add_child(plank)
			return
		if data.board:
			var mat := StandardMaterial3D.new()
			mat.albedo_color = Color("daa367")
			piece.material_override = mat
			var box := BoxMesh.new()
			box.size = Vector3(data.radius * 2.5,data.length,data.radius * PI / 2.5)
			piece.mesh = box
		else:
			piece.mesh = log_mesh(data)
		piece.transform = pose(data.at)
		return
	var root_id := id + "/root"
	if pieces.has(root_id) and pieces[root_id].has_meta("cut"):
		if data.has("at") and pieces.has(id):
			pieces[id].transform = pose(data.at) * pieces[id].get_meta("offset")
		return
	# The join snapshot for timber can precede terrain on a different channel.
	if data.has("surface") and data.surface != builder._map.relief.key:
		builder._map.relief = Space.Grove.Soil.Relief.new(data.surface)
	var tree := _tree(data,Vector2i(data.cell[0],data.cell[1]))
	var standing := part(root_id)
	standing.transform = tree.pose
	if not data.has("planet_tree"):
		grove.hide_tree(tree.pose.origin)
	var mesh: ArrayMesh = Space.Grove.TEMPLATES[tree.group]
	var height: float = tree.pose.basis.y.length()
	if data.cut == 0:
		if data.has("notch"):
			var n: Array = data.notch
			var y: float = n[0] / height
			var face := Vector3(n[1],0,n[2])
			var split := Cut.split(mesh,y)
			standing.mesh = wedge(split[0],y,face,-n[3])
			var upper := part(id + "/notch")
			upper.transform = tree.pose
			upper.mesh = wedge(split[1],y,face,n[3])
			return
		standing.mesh = mesh
		var wood := Space.Timber.new(tree)
		for i in data.levels.size():
			wood.graph.bonds[i].damage = data.levels[i]
		Cut.mark(standing,wood,height)
		return
	if pieces.has(id + "/notch"):
		pieces[id + "/notch"].queue_free()
		pieces.erase(id + "/notch")
	var halves := Cut.split(mesh,data.cut / height)
	if standing.mesh != null:
		standing.set_surface_override_material(0,null)
	standing.mesh = halves[0]
	standing.set_meta("cut",true)
	if data.has("at"):
		var top := part(id)
		top.mesh = halves[1]
		var offset := top_offset(tree,data.cut)
		top.set_meta("offset",offset)
		top.transform = pose(data.at) * offset


func top_offset(tree: Dictionary, cut: float) -> Transform3D:
	var start := Transform3D(tree.pose.basis.orthonormalized(),tree.pose.origin)
	start.origin += start.basis.y * ((Space.Timber.length_m(tree.pose) + cut) * 0.5 + 0.008)
	return start.affine_inverse() * tree.pose


# Open two opposed lips at the severing plane, deepest at the blade entry.
func wedge(source: ArrayMesh, y: float, face: Vector3, amount: float) -> ArrayMesh:
	var result := ArrayMesh.new()
	for surface in source.get_surface_count():
		var data := source.surface_get_arrays(surface)
		var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
		for i in vertices.size():
			var point := vertices[i]
			if absf(point.y-y) < 0.00001 and Vector2(point.x,point.z).length() < 0.11:
				var depth := clampf(point.dot(face) + 0.016,0,0.052)
				point.y += depth * amount * 0.32
				vertices[i] = point
		data[Mesh.ARRAY_VERTEX] = vertices
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data)
		result.surface_set_material(surface,source.surface_get_material(surface))
	return result


func log_mesh(data: Dictionary) -> ArrayMesh:
	var cylinder := CylinderMesh.new()
	cylinder.height = data.length
	cylinder.top_radius = data.radius
	cylinder.bottom_radius = data.radius
	cylinder.radial_segments = 24
	cylinder.cap_top = false
	cylinder.cap_bottom = false
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,cylinder.get_mesh_arrays())
	var template: ArrayMesh = Space.Grove.TEMPLATES[int(data.bark)]
	var bark: StandardMaterial3D = template.surface_get_material(0).duplicate()
	bark.vertex_color_use_as_albedo = false
	bark.uv1_scale = Vector3(1,data.length / (TAU * data.radius),1)
	mesh.surface_set_material(0,bark)
	var ends := SurfaceTool.new()
	ends.begin(Mesh.PRIMITIVE_TRIANGLES)
	var grain := ShaderMaterial.new()
	grain.shader = preload("res://tools/treegen/trunk_end.gdshader")
	ends.set_material(grain)
	for side in [-1,1]:
		var center: Vector3 = Vector3.UP * (side * data.length * 0.5)
		for i in cylinder.radial_segments:
			ends.set_normal(Vector3.UP * side)
			ends.set_uv(Vector2.ZERO)
			ends.add_vertex(center)
			for j in [i,i+1]:
				var dir := Vector2.from_angle(TAU * j / cylinder.radial_segments)
				ends.set_uv(dir * 0.035)
				ends.add_vertex(center + Vector3(dir.x,0,dir.y) * data.radius)
	return ends.commit(mesh)
