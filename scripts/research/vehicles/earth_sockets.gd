extends RefCounted
## The placement packet names a face and a point on it. Geometry, mass and
## contact are always reconstructed from the authoritative chassis in M4.
const PREFIX := "grid/earth/buggy/"
const Modules = preload("earth_modules.gd")
const PANEL = Modules.PANEL
const BEAM = Modules.BEAM
const BOX := "container/earth/buggy/"
const MATERIAL := "item/mount-base"
const SEAT := "item/earth/passenger-seat"
const WRENCH := "item/earth/wrench"
const CUSHION_Y := .27
const MAX_MOUNTS := 32
const HALF_EXTENT := 3.0
const MAX_HEIGHT := 4.0
const SIZE := {"panel":Vector3(.8,.08,.55),"beam":Vector3(1.2,.14,.14),"block":Vector3(.42,.18,.34),"chest":Vector3(1.04,.8,.82),"seat":Vector3(.64,.88,.56)}
const MASS := {"panel":3.2,"beam":4.5,"block":1.6,"chest":12.0,"seat":9.0}
# Save compatibility only. New attachments do not use predetermined positions.
const SLOTS := {
	"chest":[Vector3(-.86,1.09,0),Vector3(.64,.58,.90)],
	"left":[Vector3(.06,.66,-.46),Vector3(.42,.36,.22)],
	"right":[Vector3(.06,.66,.46),Vector3(.42,.36,.22)],
	"front":[Vector3(.95,.81,0),Vector3(.42,.18,.34)]}
const Materials = preload("res://scripts/world/earth/earth_item_materials.gd")


static func module_key(part: String) -> String:
	return Modules.key(part)


static func module_part(definition: String) -> String:
	return Modules.part_for(definition)


static func module_definition(key: String) -> String:
	return Modules.definition(key)


static func module_id(vehicle: String,key: String) -> String:
	return "item/"+vehicle+"/stock_"+module_key(key)


static func mm(v: Vector3) -> Array[int]:
	return [roundi(v.x*1000),roundi(v.y*1000),roundi(v.z*1000)]


static func metres(values: Array) -> Vector3:
	return Vector3(values[0],values[1],values[2])*.001


static func _integer(value, limit: int) -> bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and is_finite(value) and value >= -limit and value <= limit and value == int(value)


static func valid_mm(values) -> bool:
	if not values is Array or values.size() != 3:
		return false
	for value in values:
		if not _integer(value,4000):
			return false
	return true


static func dimensions(kind: String, turn: int) -> Vector3:
	var size: Vector3 = SIZE[kind]
	return Vector3(size.z,size.y,size.x) if turn % 2 else size


# Positive face values are the positive X/Y/Z sides (1,2,3); negatives are
# the opposite sides. The two tangent coordinates are free, in millimetres.
static func candidate(kind: String, data: Dictionary) -> Dictionary:
	if not SIZE.has(kind) or not valid_mm(data.get("hit_mm")):
		return {}
	if not _integer(data.get("face"),3) or data.face == 0:
		return {}
	if not _integer(data.get("turn"),3) or data.turn < 0:
		return {}
	var size := dimensions(kind,int(data.turn))
	var at := metres(data.hit_mm)
	var axis := absi(int(data.face))-1
	at[axis] += signi(int(data.face))*size[axis]*.5
	return {"at":at,"size":size}


static func placement(rig, kind: String, data: Dictionary) -> Dictionary:
	var result := candidate(kind,data)
	if result.is_empty() or not data.get("support") is String or rig.mounts.size() >= MAX_MOUNTS:
		return {}
	if kind == "seat" and data.face != 2:
		return {}
	var box := AABB(result.at-result.size*.5,result.size)
	var extent := box.get_center().abs()+box.size*.5
	if extent.x > HALF_EXTENT+.000001 or extent.z > HALF_EXTENT+.000001 or box.position.y < -.000001 or box.end.y > MAX_HEIGHT+.000001:
		return {}
	var support := AABB()
	# Face contact is legal. Do not let a millimetre packet round through
	# another part: rack geometry is exact to mm, chassis faces to 0.5 mm.
	var inside := box.grow(-.000501)
	var missing: Dictionary = rig.get("missing",{}) if rig is Dictionary else rig.missing
	for index in rig.model.parts.size():
		var part: Dictionary = rig.model.parts[index]
		var body := AABB(part.center-part.size*.5,part.size)
		if inside.intersects(body):
			return {}
		# Reserve detached chassis volumes for repairs and snapshot replay.
		if rig.model.owner[index] == 0 and part.key == data.support and not missing.has(module_key(part.key)):
			support = body
	for slot in rig.mounts:
		var part: Dictionary = rig.mounts[slot]
		if kind == "seat" and part.get("kind") == "seat":
			return {}
		var body := AABB(part.at-part.size*.5,part.size)
		if inside.intersects(body):
			return {}
		if slot == data.support:
			support = body
	if not support.has_volume():
		return {}
	var axis := absi(int(data.face))-1
	var hit := metres(data.hit_mm)
	var plane: float = support.end[axis] if data.face > 0 else support.position[axis]
	if absf(hit[axis]-plane) > .000501 or not support.grow(.000501).has_point(hit):
		return {}
	return result


static func cargo_kg(item: Dictionary) -> float:
	var key := Materials.key(item)
	if Materials.SIMPLE.has(key):
		return Materials.SIMPLE[key].kg * item.quantity
	var total := 0.0
	for part in preload("res://scripts/world/earth/earth_fabric_compiler.gd").RECIPES.get(key,{}).get("parts",[]):
		total += part.kg
	return total * item.quantity


static func part_id(vehicle: String, slot: String) -> String:
	return "item/earth/%s/buggy/%s/%s" % ["chest" if slot=="chest" else "block",vehicle.get_file(),slot]


static func project(rig, rows: Dictionary) -> void:
	var root: String = "grid/"+rig.vehicle
	var header: Dictionary = rows.get(root,{})
	var revision := int(header.get("revision",0))
	var owner: String = header.get("owner","")
	var title: String = header.get("grid_name","")
	var enabled: bool = header.get("grid_enabled",true)
	if rig.grid_revision == revision and rig.grid_owner == owner and rig.grid_name == title and rig.grid_enabled == enabled:
		return
	var removed: Dictionary = header.get("missing",{})
	if removed != rig.missing:
		var restored: bool = rig.missing.has("battery") and not removed.has("battery")
		rig.apply_modules(removed.duplicate(),header.get("battery_charge_j",-1.0) if restored else -1.0)
	rig.grid_revision = revision
	rig.grid_owner = owner
	rig.grid_name = title
	rig.grid_enabled = enabled
	rig.mounts.clear()
	for mid: String in rows:
		if mid.get_base_dir() != root:
			continue
		var slot := mid.get_file()
		var socket: Dictionary = rows[mid]
		var id: String = socket.get("item_id","")
		if id == "":
			continue
		var legacy := SLOTS.has(slot)
		var kind: String = ("chest" if slot=="chest" else "block") if legacy else socket.get("kind","")
		if not legacy and (not SIZE.has(kind) or not valid_mm(socket.get("at_mm")) or not valid_mm(socket.get("size_mm"))):
			continue
		var kg: float = Materials.SIMPLE[MATERIAL].kg if legacy else MASS[kind]
		rig.mounts[slot] = {"id":id,"owner":owner,"kind":kind,
			"at":SLOTS[slot][0] if legacy else metres(socket.at_mm),
			"size":SLOTS[slot][1] if legacy else metres(socket.size_mm),
			"turn":int(socket.get("turn",0)),"support":socket.get("support",""),
			"container_id":socket.get("container_id",BOX+rig.vehicle.get_file() if slot=="chest" else ""),
			"kg":kg+socket.get("cargo_g",0)/1000.0}
	rig.refresh_mounts()


static func _box(parent: Node3D, at: Vector3, size: Vector3, color: Color) -> void:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	var paint := StandardMaterial3D.new()
	paint.albedo_color = color
	paint.metallic = .32
	paint.roughness = .6
	mesh.material = paint
	node.mesh = mesh
	node.position = at
	parent.add_child(node)


static func draw(parent: Node3D, part: Dictionary) -> void:
	var turn := int(part.get("turn",0))
	var d: Vector3 = part.size
	if turn % 2:
		d = Vector3(d.z,d.y,d.x)
	var node := Node3D.new()
	parent.add_child(node)
	node.position = part.at
	node.rotate_y(turn*PI*.5)
	if part.kind == "seat":
		# +X is forward, the seat transform is at the top of the cushion.
		var base := -d.y*.5
		_box(node,Vector3(0,base+.065,0),Vector3(.48,.13,.4),Color("425464"))
		_box(node,Vector3(0,base+CUSHION_Y-.07,0),Vector3(.62,.14,.54),Color("1d303e"))
		_box(node,Vector3(-.26,base+.53,0),Vector3(.12,.68,.54),Color("20323d"))
		_box(node,Vector3(-.19,base+.62,0),Vector3(.04,.35,.40),Color("436878"))
		for side in [-1,1]:
			_box(node,Vector3(-.26,base+.53,.27*side),Vector3(.115,.68,.02),Color("e1a043"))
			_box(node,Vector3(.035,base+.27,.248*side),Vector3(.48,.09,.06),Color("445e70"))
		_box(node,Vector3(.31,base+.19,0),Vector3(.02,.045,.32),Color("ffba4a"))
	elif part.kind == "chest":
		_box(node,Vector3.ZERO,d-Vector3(.02,.02,.02),Color("925328"))
		_box(node,Vector3.UP*d.y*.31,Vector3(d.x,.04,d.z),Color("362920"))
		for side in [-1,1]:
			_box(node,Vector3.RIGHT*side*d.x*.35,Vector3(.05,d.y,d.z),Color("293743"))
		_box(node,Vector3(0,d.y*.24,d.z*.5-.013),Vector3(.11,.15,.026),Color("ecc678"))
	elif part.kind == "panel":
		_box(node,Vector3.ZERO,d,Color("ef8c29"))
		for side in [-1,1]:
			_box(node,Vector3(0,.041,side*.215),Vector3(.75,.002,.024),Color("384d62"))
	elif part.kind == "beam":
		for side in [-1,1]:
			_box(node,Vector3(0,side*.055,0),Vector3(1.2,.03,.14),Color("708b9b"))
		_box(node,Vector3.ZERO,Vector3(1.2,.08,.045),Color("384d62"))
	else:
		_box(node,Vector3.ZERO,d,Color("52768a"))
		_box(node,Vector3.UP*d.y*.5,Vector3(d.x*.74,.004,.09),Color("ffd66e"))
