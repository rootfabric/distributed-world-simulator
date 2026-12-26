extends Node3D

## Coordinates in the same tangent frame as the range. The server builds
## contact shapes, both sides use the same padded player obstacles.
const Materials = preload("earth_item_materials.gd")
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const TABLE := Vector3(2.2, 0.84, 1.12)
const TABLES := [Vector3(-1.87, 0, -4.45), Vector3(1.87, 0, -4.45)]
const SIZE := Vector3(1.04, 0.8, 0.82)
const CHESTS := [-2.45, -1.1, 1.1, 2.45]
const DEFINITION := "item/earth/chest"
const PREFIX := "container/earth/station/"
const HITS := 2
const LEGACY_CAPACITY := 6
const CARGO_CAPACITY := 12
const CAPACITY := 24
const INDUSTRIAL_CAPACITY := 48
const INDUSTRIAL_SIZE := Vector3(1.42, 0.8, 1.16)


static func industrial(cid: String) -> bool:
	return cid == container_id(3)


static func capacity_for(cid: String) -> int:
	if cid.begins_with("container/cargo/"):
		return CARGO_CAPACITY
	return INDUSTRIAL_CAPACITY if industrial(cid) else CAPACITY


static func chest_size(i: int) -> Vector3:
	return INDUSTRIAL_SIZE if industrial(container_id(i)) else SIZE


var _solids := {}
var _authority := false
var _active := -1
var fixtures := {}
var damage := {}
var _wall_keys := []
signal lost_support(center: Vector3, radius: float)


static func chest_position(i: int) -> Vector3:
	return Vector3(CHESTS[i], SIZE.y * 0.5, -1.6)


static func container_id(i: int) -> String:
	return PREFIX + str(i + 1)


func setup(authority: bool) -> void:
	_authority = authority
	for i in TABLES.size():
		var p: Vector3 = TABLES[i]
		var key := "table/" + str(i)
		var node: Node3D
		if authority:
			var top := _solid(p + Vector3.UP * (TABLE.y - 0.045), Vector3(TABLE.x, 0.09, TABLE.z))
			node = top
			for x in [-1, 1]:
				for z in [-1, 1]:
					_shape(top, Vector3(x * 0.96, -TABLE.y * 0.5, z * 0.43), Vector3(0.12, TABLE.y - 0.09, 0.12))
		else:
			var table: Node3D = preload("res://assets/earth/station/table.glb").instantiate()
			table.scale = TABLE / Vector3(0.841488, 0.326734, 0.447373)
			table.position = p + Vector3(-TABLE.x, 0, TABLE.z) * 0.5
			add_child(table)
			node = table
		register(key,node,"wood",[_obstacle(p + Vector3.UP * TABLE.y * 0.5, TABLE)])
	sync(0)


func sync(mask: int) -> void:
	if mask == _active:
		return
	var _active_before := maxi(0, _active)
	_active = mask
	var boxes := []
	for key in fixtures:
		var row: Dictionary = fixtures[key]
		if not row.node.visible:
			continue
		for box: AABB in row.boxes:
			boxes.append(box)
	for i in CHESTS.size():
		if not (mask & (1 << i)):
			if not _authority and (_active_before & (1 << i)):
				_splinters(chest_position(i))
			if _solids.has(i):
				_solids[i].free()
				lost_support.emit(chest_position(i),chest_size(i).length()*0.5)
				_solids.erase(i)
			continue
		boxes.append(_obstacle(chest_position(i), chest_size(i)))
		if _authority and not _solids.has(i):
			_solids[i] = _solid(chest_position(i), chest_size(i))
			_solids[i].set_meta("earth_chest",container_id(i))

	# Keep each broad-phase bin inside the movement solver's 6 m search.
	for key in _wall_keys:
		Movement.earth_walls.erase(key)
	_wall_keys.clear()
	for box: AABB in boxes:
		var p := box.get_center()
		var bin := Vector2(p.x,p.z).snapped(Vector2(6,6)) + Vector2(0.013,0.017)
		if not Movement.earth_walls.has(bin):
			Movement.earth_walls[bin] = []
			_wall_keys.append(bin)
		Movement.earth_walls[bin].append(box)


func register(key: String, node: Node3D, material: String, boxes: Array) -> void:
	if _authority:
		node.set_meta("earth_fixture",key)
		node.physics_material_override = Materials.surface(material)
	fixtures[key] = {"node":node, "material":material, "boxes":boxes}


func strike(key: String, amount := 1) -> void:
	var next := damage.duplicate()
	next[key] = mini(int(next.get(key,0)) + amount,Materials.STRENGTH[fixtures[key].material])
	if key.begins_with("post/") and next[key] >= Materials.STRENGTH.wood:
		var index := int(key.get_file())
		next["tape/" + str(index)] = 1
		var count := 0
		for name_key: String in fixtures:
			if name_key.begins_with("post/"):
				count += 1
		next["tape/" + str(index-1 if index > 1 else count)] = 1
	apply_damage(next)


func apply_damage(next: Dictionary) -> void:
	if next == damage:
		return
	damage = next
	var changed := false
	for key in fixtures:
		var row: Dictionary = fixtures[key]
		var node: Node3D = row.node
		var intact: bool = int(damage.get(key,0)) < Materials.STRENGTH[row.material]
		if node.visible == intact:
			continue
		changed = true
		node.visible = intact
		if _authority:
			node.collision_layer = 1 if intact else 0
			node.collision_mask = 1 if intact else 0
			if not intact:
				for box: AABB in row.boxes:
					lost_support.emit(box.get_center(),box.size.length()*0.5)
		elif not intact and not row.boxes.is_empty():
			_splinters(row.boxes[0].get_center())
	if changed:
		refresh()


func refresh() -> void:
	var mask := _active
	_active = -1
	sync(mask)


func exclude_target(id: String, ignored: Array[RID]) -> void:
	var index := int(id.get_file()) - 1
	if _solids.has(index):
		ignored.append(_solids[index].get_rid())


# A short visual cue for both observers. Debris has no inventory identity.
func _splinters(center: Vector3) -> void:
	var chips := CPUParticles3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.12, 0.04, 0.025)
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color("9d542c")
	mesh.material = wood
	chips.mesh = mesh
	chips.position = center
	chips.amount = 24
	chips.lifetime = 0.52
	chips.one_shot = true
	chips.explosiveness = 1.0
	chips.local_coords = true
	chips.direction = Vector3.UP
	chips.spread = 68
	chips.initial_velocity_min = 1.8
	chips.initial_velocity_max = 3.2
	chips.angular_velocity_min = -540
	chips.angular_velocity_max = 540
	chips.finished.connect(chips.queue_free)
	add_child(chips)
	chips.restart()


func _obstacle(center: Vector3, size: Vector3) -> AABB:
	return Movement.walking_box(AABB(center-size*0.5,size))


func _solid(center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.physics_material_override = Materials.surface("wood")
	body.position = center
	_shape(body, Vector3.ZERO, size)
	add_child(body)
	return body


func _shape(body: StaticBody3D, at: Vector3, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.position = at
	collision.shape = shape
	body.add_child(collision)


func _exit_tree() -> void:
	for key in _wall_keys:
		Movement.earth_walls.erase(key)
