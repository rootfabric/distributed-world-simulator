extends RefCounted

# Zero means ground and positive ids refer to editable workshop rows. Each
# negative id names a stable building site, never a transient physics RID.
# Both peers derive these surfaces from the already replicated house frames.
const Plan = preload("blueprint.gd")
const MeshBatch = preload("res://scripts/research/fabric_planet/house_mesh.gd")
var retired := []
var sites := {}
var versions := {}
var buildings: Node
signal replaced(id: int)


func bind(source: Node, read_only := false) -> void:
	if buildings==source:
		return
	if is_instance_valid(buildings):
		buildings.mounts_changed.disconnect(refresh)
	buildings = source
	sites.clear()
	versions.clear()
	buildings.mounts_changed.connect(refresh)
	if not read_only:
		buildings.set_workshop_sites(retired)
	for index in buildings.reports.size():
		refresh(index)


func refresh(index: int) -> void:
	var id := -1-index
	var boxes := []
	var tilted := []
	var origin: Vector3
	if index<buildings.SITES.size():
		var plan = buildings.plans[index]
		origin = buildings.SITES[index]
		var hp: PackedByteArray = buildings.mount_masks[index]
		# A change of hit points without a lost block leaves the same surfaces.
		var missing := hp.count(0)
		if versions.get(id)==missing and missing==0:
			return
		versions[id] = missing
		for i in plan.count:
			if not hp[i]:
				continue
			var pose: Transform3D = plan.pose[i]
			var size: Vector3 = plan.size[i]
			var box := pose*AABB(-size*.5,size)
			box.position += origin
			# Sloped roof panels must not invent a horizontal bearing at
			# the top of their bounding box.
			if not pose.basis.is_equal_approx(Basis.IDENTITY):
				tilted.append(box)
			else:
				boxes.append(box)
	else:
		var frame = buildings.towers.frames[index-buildings.SITES.size()]
		origin = frame.position
		var rows: Dictionary = frame.stream.rows
		var anchors := {}
		for key in rows:
			# W = live facade, A = attached deck or gable. Never mount on
			# loose rubble, including parked fragments.
			if rows[key][1] and (key.begins_with("w") or key.begins_with("a")):
				anchors[key] = rows[key][0]
		if versions.get(id)==anchors:
			return
		versions[id] = anchors
		for key in anchors:
			var pose: Transform3D = anchors[key]
			pose.origin += origin
			for local: AABB in rows[key][2][1]:
				boxes.append(pose*local)
	register_site(id,buildings.TITLES[index],origin,boxes,tilted)


func register_site(id: int,title: String,origin: Vector3,boxes: Array,tilted := []) -> void:
	var extent := AABB(origin,Vector3.ZERO)
	for box: AABB in boxes+tilted:
		extent = extent.merge(box)
	var old: Dictionary = sites.get(id,{})
	if not old.is_empty() and old.boxes==boxes and old.tilted==tilted:
		return
	# Retain the buildable area when an upper storey collapses.
	var area: AABB = old.get("area",extent).merge(extent)
	sites[id] = {"title":title,"origin":origin,"extent":extent,"area":area,
		"boxes":boxes,"tilted":tilted}
	replaced.emit(id)


func set_retired(ids: Array) -> void:
	if ids==retired:
		return
	retired = ids.duplicate()
	if is_instance_valid(buildings):
		buildings.set_workshop_sites(retired)


func settled(id: int) -> bool:
	var index := -1-id
	if index<buildings.SITES.size():
		return buildings.houses.is_empty() or buildings.houses[index].phase==buildings.Home.SLEEP
	return buildings.towers.models.is_empty() or not buildings.towers.models[index-buildings.SITES.size()].busy()


func signature(id: int) -> String:
	var site: Dictionary = sites[id]
	if not site.has("stamp"):
		var tokens := PackedStringArray()
		for box: AABB in site.boxes+site.tilted:
			tokens.append(str((box.position*100).round())+str((box.end*100).round()))
		tokens.sort()
		site["stamp"] = "|".join(tokens).sha256_text()
	return site.stamp


func draft(id: int) -> Dictionary:
	if not sites.has(id) or id in retired or not is_instance_valid(buildings):
		return {"error":"Здание больше не доступно"}
	var site: Dictionary = sites[id]
	var pieces := []
	var index := -1-id
	if index<buildings.SITES.size():
		var plan = buildings.plans[index]
		var hp: PackedByteArray = buildings.mount_masks[index]
		for i in plan.count:
			if not hp[i]:
				continue
			var pose: Transform3D = plan.pose[i]
			var size: Vector3 = plan.size[i]
			var box := pose*AABB(-size*.5,size)
			box.position += site.origin
			var kind := "box"
			var stock := "concrete"
			var color: String
			if index==0:
				stock = "brick"
				color = MeshBatch.CLAY[(i*19+floori(i/9.0))%MeshBatch.CLAY.size()]
				match plan.kind[i]:
					plan.BEAM,plan.DECK:
						stock = "wood"
						color = "bda88f" if plan.kind[i]==plan.DECK else "e4b574"
					plan.ROOF:
						kind = "roof_s" if pose.origin.z>0 else "roof_n"
						stock = "sheet"
						color = "284859" if i%2 else "345868"
			else:
				color = plan.color_for(i).to_html(false)
			pieces.append(_piece(box,kind,color,stock,index))
	else:
		var material: String = buildings.Row.IDS[index-buildings.SITES.size()]
		var color: String = {"steel":"667d89","stone":"ab9479","concrete":"c1bfb9"}[material]
		for box in site.boxes:
			pieces.append(_piece(box,"box",color,material,index))
	if pieces.is_empty():
		return {"error":"У здания не осталось закреплённых частей"}
	return {"pieces":Plan.normalize(pieces),"site":id,"stamp":signature(id)}


# Snap both edges (not centre and width separately) so adjacent fractional
# courses share exactly the same centimetre boundary.
static func _piece(box: AABB,kind: String,color: String,stock: String,index: int) -> Array:
	var pos := Vector3i((box.position*100).round())
	var size := (Vector3i((box.end*100).round())-pos).max(Vector3i.ONE)
	return [kind,pos.x,pos.y,pos.z,size.x,size.y,size.z,"#"+color,"earth_"+str(index),"xy",stock]


func anchors() -> Array:
	var list := []
	for id in sites:
		if id in retired:
			continue
		list.append({"id":id,"name":sites[id].title,"surfaces":sites[id].boxes.size()})
	return list


func contains(box: AABB) -> bool:
	for site in sites.values():
		if site.area.grow(8.001).encloses(box):
			return true
	return false


func blocked(box: AABB,except_id := 0) -> bool:
	var inside := box.grow(-.0005)
	for id in sites:
		if id==except_id or id in retired:
			continue
		var site: Dictionary = sites[id]
		if not site.extent.intersects(inside):
			continue
		for other in site.boxes:
			if inside.intersects(other):
				return true
		for other in site.tilted:
			if inside.intersects(other):
				return true
	return false


func ray(eye: Vector3,end: Vector3) -> Dictionary:
	var result := {}
	for id in sites:
		if id in retired:
			continue
		var site: Dictionary = sites[id]
		if site.extent.intersects_segment(eye,end)==null:
			continue
		for group in [site.boxes,site.tilted]:
			for box: AABB in group:
				var hit = box.intersects_segment(eye,end)
				if hit==null or eye.distance_squared_to(hit)>=eye.distance_squared_to(end):
					continue
				end = hit
				var relative: Vector3 = (end-box.get_center())/box.size
				var axis := relative.abs().max_axis_index()
				var normal := Vector3.ZERO
				normal[axis] = signf(relative[axis])
				result = {"id":id,"at":end,"normal":normal,"face":box,"tilted":is_same(group,site.tilted)}
	return result
