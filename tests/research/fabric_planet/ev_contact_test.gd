extends SceneTree
const RangeScene = preload("res://scripts/research/fabric_planet/ev_range.tscn")
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,tag: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",tag)


func run() -> void:
	var scene = RangeScene.instantiate()
	root.add_child(scene)
	await physics_frame
	var c = scene.car
	var m = c.model
	var roof: int = m.ids.roof
	var count := 0
	for edge in m.graph.bonds:
		var a: Dictionary = m.parts[edge.a]
		var b: Dictionary = m.parts[edge.b]
		var gap: Vector3 = (a.center-b.center).abs()-(a.size+b.size)*0.5
		check(gap[gap.max_axis_index()]<=0.00001,"gap %s -> %s %s"%[a.key,b.key,gap])
		if edge.a==roof or edge.b==roof:
			count += 1
	check(count==4,"roof supports")
	var edges: int = m.graph.bonds.size()
	m.join_parts(m.ids.core,roof,m.Stock.STEEL,1.0)
	check(m.graph.bonds.size()==edges,"reject remote weld")
	var height: float = c.forms[roof].global_position.y
	var original: float = c.main.mass
	for key in ["front_glass","rear_glass","glass_1","glass_-1"]:
		var id: int = m.ids[key]
		var ray: Vector3 = c.main.basis * -Vector3(m.parts[id].center.x,0,m.parts[id].center.z).normalized()
		var point: Vector3 = c.forms[id].global_position+Vector3.UP*0.12
		var hit: Dictionary = c.pick(point-ray*2.0,ray)
		check(hit and hit.id==id,"ray "+key)
		c.impact(hit,ray,3072,1)
		check(m.owner[id]!=0,"detached "+key)
		if key!="glass_-1":
			check(m.owner[roof]==0,"remaining support after "+key)
			for i in 36:
				await physics_frame
	print("roof owner=",m.owner[roof]," bodies=",c.bodies.size()," y0=",height)
	check(m.owner[roof]!=0 and c.forms[roof].get_parent()!=c.main,"released roof")
	for i in 180:
		await physics_frame
	var end: float = c.forms[roof].global_position.y
	print("roof y=",end," drop=",height-end)
	check(height-end>0.28,"falls without a direct hit")
	var kg := 0.0
	for body in c.bodies.values():
		kg += body.mass
	check(absf(kg-original)<0.01,"mass after collapse")
	check(c.bodies.size()==m.groups.size(),"one body per group")
	scene.held = {KEY_W:true}
	for i in 180:
		await physics_frame
	var support: RigidBody3D = c.forms[roof].get_parent()
	print("drive away roof_y=",support.position.y," contacts=",support.get_contact_count()," car_x=",c.main.position.x)
	check(c.main.position.x>5,"car leaves debris")
	check(support.get_contact_count()>0 or not support.sleeping,"loose roof never sleeps in air")
	check(support.position.y<0.25,"roof reaches track when car leaves")
	scene.reset()
	c = scene.car
	m = c.model
	# A different cut removes the roots of both load paths. The intact
	# roof and cabin must descend together, not spawn a body per panel.
	for key in ["front_support","rear_support"]:
		var id: int = m.ids[key]
		var at: Vector3 = c.forms[id].global_position
		var hit := {"id":id,"world":at,"point":m.parts[id].center,"normal":Vector3.DOWN,"rubber":false}
		c.impact(hit,Vector3.DOWN,43008,1)
	check(m.owner[roof]!=0 and m.owner[roof]==m.owner[m.ids.glass_1],"cab falls as one island")
	check(m.owner[m.ids.door_1]==m.owner[roof],"door moves with cab")
	for i in 120:
		await physics_frame
	print("cab drop=",height-c.forms[roof].global_position.y," groups=",c.bodies.size())
	# The battery sits just 12 mm under the lower door edge.
	var cab: RigidBody3D = c.forms[roof].get_parent()
	check(cab!=c.main and cab.get_contact_count()>0 and c.forms[roof].global_position.y<height-0.01,"cab rests on physical contacts")
	scene.reset()
	m = scene.car.model
	# Lift one end of the roof below the fracture-work threshold.
	var hit_point: Vector3 = m.parts[roof].center+Vector3(0.75,-0.045,0)
	m.damage(roof,hit_point,Vector3.UP,2200)
	print("deformed seams=",m.graph.broken," work=",m.damage_j[roof]," tear=",m.cells[roof].material.tear*m.parts[roof].kg)
	check(m.damage_j[roof]<m.cells[roof].material.tear*m.parts[roof].kg and m.graph.broken>0,"separation by deformation")
	check(m.owner[roof]==0,"other seams still hold")
	scene.queue_free()
	await process_frame
	await process_frame
	print("EV_CONTACT_TEST checks=",checks," errors=",errors)
	quit(int(errors!=0))
