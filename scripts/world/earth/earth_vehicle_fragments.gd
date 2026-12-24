extends "earth_regional_fragments.gd"
## Detached groups keep their original tangent frame for the vehicle render
## protocol. Ownership of each physical group follows its own centre.
const Export = preload("earth_fragment_export.gd")


func _init() -> void:
	channel_name = "vehicle_parts"


func _crosses(owner,point: Vector3) -> bool:
	return owner.crosses(owner.space.soil.map.inverse(point))


func publish(_owner,_rows: Array,_reliable: bool,_peer := "") -> void:
	# The kart stream already carries group transforms and damage history.
	pass


func _retire(key: String,epoch: int) -> void:
	if leases.get(key,0)>=epoch:
		return
	leases[key] = epoch
	if bodies.has(key):
		bodies[key].body.free()
		bodies.erase(key)


func accept(owner,data: Dictionary) -> void:
	if data.has("retire"):
		_retire(data.retire,data.epoch)
	else:
		super.accept(owner,data)


func fracture(owner,car,old: Array,struck: int,aim: Vector3,joules: float) -> void:
	var rig = car.rig
	# Reserve low bits for seam crossings before the next fracture.
	var revision: int = rig.impacts.size()<<32
	if struck!=0:
		var key: String = rig.vehicle+"/"+str(struck)
		_retire(key,revision)
		owner.send(channel_name,{"retire":key,"epoch":revision})
	var rows := []
	for uid in rig.bodies:
		if uid==0 or (uid in old and uid!=struck):
			continue
		var body: RigidBody3D = rig.bodies[uid]
		var origin: Array = rig.origins[uid]
		var site := {"x":origin[0],"z":origin[1]}
		var anchor: Transform3D = rig.Road.surface(owner.space.soil.map,site).translated_local(-Vector3(site.x,0,site.z))
		var v := aim*minf(6,sqrt(joules)/40)+Vector3.UP*2
		var speed: Vector2 = rig.velocity(rig.state)
		if struck==0:
			v += Vector3(speed.x,0,speed.y)
		var shapes := Export.shapes_of(body)
		assert(not shapes.is_empty())
		rows.append({"id":rig.vehicle+"/"+str(uid),"vehicle":rig.vehicle,"uid":uid,
			"epoch":revision+1,"at":anchor*body.transform,"anchor":anchor,
			"shapes":shapes,"tint":Color.WHITE,"kg":body.mass,"linear":body.linear_damp,
			"angular":body.angular_damp,"sleeping":false,"velocity":anchor.basis*v,"spin":anchor.basis.y*2})
		car.flying[uid] = {"v":v}
	accept(owner,{"generation":generation,"rows":rows})


func poses() -> Dictionary:
	var rows := {}
	for key in bodies:
		var entry: Dictionary = bodies[key]
		var state: Dictionary = entry.state
		var body: RigidBody3D = entry.body
		rows[key] = {"vehicle":state.vehicle,"uid":state.uid,"epoch":state.epoch,
			"at":state.anchor.affine_inverse()*body.transform,"sleeping":body.sleeping}
	return rows


func step(owner,points: Array) -> void:
	project(owner,poses())
	super.step(owner,points)


func project(owner,rows: Dictionary) -> void:
	if rows.is_empty():
		return
	for car in owner.regions._cars():
		if not owner.regions.owns_car(car):
			continue
		var rig = car.rig
		for key in rows:
			var row: Dictionary = rows[key]
			if row.vehicle!=rig.vehicle or not rig.bodies.has(row.uid) or row.epoch<leases.get(key,0):
				continue
			rig.bodies[row.uid].transform = row.at
			rig.settled[row.uid] = row.at
			if row.sleeping:
				car.flying.erase(row.uid)
			else:
				car.flying[row.uid] = {"v":Vector3.ZERO}
			var landed: int = rig.bodies.size()-1-car.flying.size()
			if landed!=car.landed:
				car.landed = landed
				car.dirty = true
