extends RefCounted

## Compile the portable assembly once per release. Its intact joints constrain
## all parts to a single body. The origin remains the M4 grip and drawing origin.
const Materials = preload("earth_item_materials.gd")
const Part = preload("res://scripts/construction/contracts/construction_part_record.gd")
const Bond = preload("res://scripts/construction/contracts/construction_bond_record.gd")
const Snapshot = preload("res://scripts/construction/contracts/construct_snapshot.gd")
const Composition = preload("res://scripts/simulation/matter/contracts/matter_composition.gd")
const Batch = preload("res://scripts/simulation/matter/contracts/matter_material_batch.gd")
const R2 = preload("res://scripts/research/fabric_bake0/fabric_physics_r2_compiler_v1.gd")

# Contact envelopes follow grip_visual.gd and hand_lamp.gd. The masses are
# gameplay estimates for hollow parts. R2 uses one equivalent frame material
# per assembly. Every joint area is the load-bearing section in square metres.
const RECIPES := {
	"crate": {"material":"aluminum", "density":2700.0, "friction":0.82, "parts":[
		{"id":"shell", "kg":3.20, "at":Vector3(0,-0.018,0), "size":Vector3(0.404,0.278,0.352)},
		{"id":"lid", "kg":0.56, "at":Vector3(0,0.140,0), "size":Vector3(0.402,0.038,0.346),
			"parent":"shell", "area":0.00016},
		{"id":"left", "kg":0.12, "at":Vector3(-0.244,0.05,0), "size":Vector3(0.084,0.035,0.256),
			"parent":"shell", "area":0.00008},
		{"id":"right", "kg":0.12, "at":Vector3(0.244,0.05,0), "size":Vector3(0.084,0.035,0.256),
			"parent":"shell", "area":0.00008}]},
	"shovel": {"material":"steel", "density":7850.0, "friction":0.74, "parts":[
		{"id":"shaft", "kg":0.68, "at":Vector3(-0.11,0,0), "size":Vector3(0.992,0.038,0.038)},
		{"id":"grip", "kg":0.16, "at":Vector3(-0.627,0,0), "size":Vector3(0.042,0.042,0.192),
			"parent":"shaft", "area":0.00004},
		{"id":"blade", "kg":0.80, "at":Vector3(0.518,-0.004,0), "size":Vector3(0.264,0.038,0.23),
			"parent":"shaft", "area":0.00010}]},
	"lamp": {"material":"aluminum", "density":2700.0, "friction":0.63, "parts":[
		{"id":"barrel", "kg":0.24, "at":Vector3(0,0,-0.034), "size":Vector3(0.06,0.06,0.178)},
		{"id":"collar", "kg":0.04, "at":Vector3(0,0,0.0775), "size":Vector3(0.076,0.076,0.045),
			"parent":"barrel", "area":0.00007},
		{"id":"lens", "kg":0.10, "at":Vector3(0,0,0.1325), "size":Vector3(0.096,0.096,0.065),
			"parent":"collar", "area":0.00009}]},
}


static func _compile(key: String, recipe: Dictionary) -> Dictionary:
	var parts := []
	var bonds := []
	var total := 0.0
	for p: Dictionary in recipe.parts:
		var at: Vector3 = p.at
		var size: Vector3 = p.size
		parts.append(Part.create("part/"+p.id, "item/"+key+"/"+p.id, "MEMBER", p.id, p.kg,
			[at.x,at.y,at.z], {"size_m":[size.x,size.y,size.z]}))
		total += p.kg
		if p.has("parent"):
			bonds.append(Bond.create("bond/"+p.id, "part/"+p.parent, "part/"+p.id,
				R2.MECHANICAL_BOND_KIND, p.area*120.0e6, "INTACT",
				{"area_m2":p.area, "damping_ns_per_m":0.0}))
	var snapshot := Snapshot.create("construct/"+key,"item/grip/"+key+"/1",0,"OPERATIONAL",parts,bonds,{})
	var batch := Batch.create({"batch_id":"batch/"+key, "container_id":"container/"+key,
		"source_body_id":"body/earth", "source_operation_id":"operation/"+key,
		"total_mass_kg":total, "bulk_volume_m3":total/recipe.density, "temperature_k":293.15,
		"composition":Composition.create([{"material_id":"material/"+recipe.material,"mass_fraction":1.0}])})
	return R2.compile_mechanical(snapshot,batch)


# External envelope, not material density. One M4 quantity is one unit.
static func measure(item: Dictionary) -> Dictionary:
	var key := Materials.key(item)
	if key.is_empty():
		return {}
	var count := int(item.get("quantity", 1))
	var size := Materials.bounds(key)
	var litres := size.x * size.y * size.z * 1000.0
	var kg := 0.0
	if Materials.SIMPLE.has(key):
		var simple: Dictionary = Materials.SIMPLE[key]
		kg = simple.kg
		if simple.has("litres"):
			return {"kg":kg * count, "litres":simple.litres * count}
		match simple.shape:
			"sphere": litres *= PI / 6.0
			"cylinder": litres *= PI / 4.0
	else:
		for part in RECIPES[key].parts:
			kg += float(part.kg)
	return {"kg":kg * count, "litres":litres * count}


static func cargo_masses(items: Dictionary, containers: Dictionary) -> Dictionary:
	var cargo := {}
	for id in items:
		var location: Dictionary = items[id].location
		if location.kind != "CONTAINER":
			continue
		var kg := float(measure(items[id]).get("kg", 0.0))
		var seen := {id:true}
		while location.kind == "CONTAINER":
			var owner: String = containers.get(location.container_id, {}).get("owner_item_id", "")
			if not items.has(owner) or seen.has(owner):
				break
			seen[owner] = true
			cargo[owner] = cargo.get(owner, 0.0) + kg
			location = items[owner].location
	return cargo


static func build(key: String, body: RigidBody3D) -> Dictionary:
	if Materials.SIMPLE.has(key) and body != null and body.get_shape_owners().is_empty():
		var simple: Dictionary = Materials.SIMPLE[key]
		body.mass = simple.kg
		body.physics_material_override = Materials.surface(simple.material)
		var shape := CollisionShape3D.new()
		shape.shape = Materials.shape(key)
		body.add_child(shape)
		return {"success":true, "kg":simple.kg, "parts":1, "bonds":0, "material":simple.material}
	if not RECIPES.has(key) or body == null or not body.get_shape_owners().is_empty():
		return {"success":false,"error_code":"INVALID_PORTABLE_ASSEMBLY"}
	var recipe: Dictionary = RECIPES[key]
	var compiled := _compile(key,recipe)
	if not compiled.success:
		return compiled
	var model: Dictionary = compiled.details.model
	var mass := 0.0
	var moment := Vector3.ZERO
	var weakest := INF
	for bond: Dictionary in model.elements:
		weakest = minf(weakest,bond.stiffness_n_per_m)
	for node: Dictionary in model.nodes:
		var xyz: Array = node.local_position_m
		var at := Vector3(xyz[0], xyz[1], xyz[2])
		mass += node.mass_kg
		moment += at*node.mass_kg
	var surface := PhysicsMaterial.new()
	surface.friction = recipe.friction
	surface.bounce = 0.035
	body.physics_material_override = surface
	body.mass = mass
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = moment/mass
	for p: Dictionary in recipe.parts:
		var collision := CollisionShape3D.new()
		collision.name = p.id
		collision.position = p.at
		if key == "lamp":
			var cylinder := CylinderShape3D.new()
			cylinder.radius = p.size.x*0.5
			cylinder.height = p.size.z
			collision.rotation.x = PI*0.5
			collision.shape = cylinder
		else:
			var box := BoxShape3D.new()
			box.size = p.size
			collision.shape = box
		body.add_child(collision)
	return {"success":true, "kg":mass, "material":recipe.material, "parts":model.nodes.size(), "bonds":model.elements.size(),
		"min_stiffness_n_per_m":weakest, "checksum":model.checksum}
