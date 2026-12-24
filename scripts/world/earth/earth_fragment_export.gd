extends RefCounted
## Run in physics-B before compaction. Only detached rigid groups may leave.
const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
const BATCH := 32
var serial := 0


static func shapes_of(body: RigidBody3D) -> Array:
	var shapes := []
	for node in body.get_children():
		if node is CollisionShape3D and not node.disabled:
			if node.shape is BoxShape3D:
				shapes.append([node.transform,node.shape.size])
			elif node.shape is ConvexPolygonShape3D:
				shapes.append([node.transform,node.shape.points])
			else:
				return []
	return shapes


func _export(body: RigidBody3D, tint: Color, rows: Array) -> bool:
	var p := body.global_position
	if Seam.range_distance(p.x,p.z) <= .12:
		return false
	var shapes := shapes_of(body)
	if shapes.is_empty():
		return false
	serial += 1
	rows.append({"id":serial,"epoch":1,"at":body.global_transform,"velocity":body.linear_velocity,
		"spin":body.angular_velocity,"kg":body.mass,"linear":body.linear_damp,"angular":body.angular_damp,
		"sleeping":body.sleeping,"shapes":shapes,"tint":tint})
	body.free()
	return true


func collect(scene) -> Array:
	var rows := []
	for i in scene.towers.models.size():
		var tower = scene.towers.models[i]
		for j in range(tower.debris.active.size()-1,-1,-1):
			var group: Dictionary = tower.debris.active[j]
			if not _export(group.body,group.get("color",tower.fragment_color),rows):
				continue
			tower._watch.remove_at(j)
			tower.debris.active.remove_at(j)
			tower.stock -= group.kg
			scene.towers.dirty[i] = true
			if rows.size() >= BATCH:
				return rows
	for i in scene.houses.size():
		var home = scene.houses[i]
		for j in range(home.moving.size()-1,-1,-1):
			var group: Dictionary = home.moving[j]
			# The original clay house uses a procedural palette, not _colors.
			var tint: Color = Color("b76a48") if i==0 else home.plan.color_for(group.ids[0])
			if not _export(group.body,tint,rows):
				continue
			for id in group.ids:
				home.taken[id] = true
			home.moving.remove_at(j)
			scene._dirty[i] = true
			if rows.size() >= BATCH:
				return rows
	return rows
