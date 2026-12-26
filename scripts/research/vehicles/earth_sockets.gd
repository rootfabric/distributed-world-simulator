extends RefCounted
## Geometry is local to the chassis. Only M4 owns the occupied sockets.
const PREFIX := "grid/earth/buggy/"
const BOX := "container/earth/buggy/"
const MATERIAL := "item/mount-base"
const SLOTS := {
	"chest":[Vector3(-.86,1.09,0),Vector3(.64,.58,.90)],
	"left":[Vector3(.06,.66,-.46),Vector3(.42,.36,.22)],
	"right":[Vector3(.06,.66,.46),Vector3(.42,.36,.22)],
	"front":[Vector3(.95,.81,0),Vector3(.42,.18,.34)]}
const Materials = preload("res://scripts/world/earth/earth_item_materials.gd")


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
	if rig.grid_revision == revision and rig.grid_owner == owner:
		return
	rig.grid_revision = revision
	rig.grid_owner = owner
	rig.mounts.clear()
	for slot in SLOTS:
		var socket: Dictionary = rows.get(root+"/"+slot,{})
		var id: String = socket.get("item_id","")
		if id != "":
			rig.mounts[slot] = {"id":id,"owner":owner,"kind":"chest" if slot=="chest" else "block",
				"at":SLOTS[slot][0],"size":SLOTS[slot][1],"kg":Materials.SIMPLE[MATERIAL].kg+socket.get("cargo_g",0)/1000.0}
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
	var d: Vector3 = part.size
	var chest: bool = part.kind == "chest"
	_box(parent,part.at,d,Color("925328") if chest else Color("52768a"))
	if chest:
		_box(parent,part.at+Vector3.UP*.205,Vector3(.65,.045,.91),Color("362920"))
		for side in [-1,1]:
			_box(parent,part.at+Vector3.BACK*side*.32,Vector3(.655,.59,.055),Color("293743"))
			_box(parent,part.at+Vector3.RIGHT*side*.325+Vector3.UP*.14,Vector3(.04,.15,.12),Color("ecc678"))
	else:
		_box(parent,part.at+Vector3.UP*d.y*.5,Vector3(.31,.012,.09),Color("ffd66e"))
