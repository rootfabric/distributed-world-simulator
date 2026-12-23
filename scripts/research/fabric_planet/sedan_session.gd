extends RefCounted
## Local authoritative session. Driver and observer have separate command streams.
const Car = preload("sedan_car.gd")
const FILE := "user://fabric_sedan_v1.bin"
var car: Car
var actors := {}
var revision := 0


func _init(vehicle: Car) -> void:
	car = vehicle
	join("driver")
	join("observer")


func join(actor: String) -> Dictionary:
	if actor not in ["driver","observer"]:
		return {}
	actors[actor] = true
	return {"revision":revision,"cells":car.spec.pack.recipe.n,"bodies":car.bodies.size(),
		"joules":car.spec.reserve(car.spec.battery),"wire":car.spec.wire_ok,"damage":car.impact_count}


func leave(actor: String) -> void:
	actors.erase(actor)
	if actor=="driver":
		car.controls(0,0,true)


func drive(demand: float,turn: float,stop: bool) -> void:
	if actors.has("driver"):
		car.controls(demand,turn,stop)


func command(actor: String,action: String,id := -1) -> bool:
	if not actors.has(actor):
		return false
	if action in ["door","lock"] and car.gates.has(id):
		car.operate(id,action=="lock")
	elif actor!="observer" or not car.service(action):
		return false
	return true


func fire(actor: String,flights: Node3D,at: Vector3,ray: Vector3,round_data: Array,compact: bool) -> bool:
	if actor!="observer" or not actors.has(actor):
		return false
	return flights.launch(at,ray,round_data[0],round_data[1],compact)


func delta() -> Dictionary:
	var result := {}
	for id in car.delta_ids:
		var row := {"owner":car.spec.owner[id],"mass":car.spec.parts[id].kg}
		if car.gates.has(id):
			var d: Car.Door = car.gates[id]
			row.merge({"hinge":car.hinge_state(id),"pins":d.hinges(),"glass":d.shards_kg,"holes":d.outer.sheet.lost})
		if id==car.spec.cable:
			row.wire = car.spec.wire_ok
		if id in car.spec.lamps:
			row.on = id in car.spec.lit
		result[id] = row
	car.delta_ids.clear()
	if result:
		revision += 1
	return {"revision":revision,"parts":result}


func save_file(path := FILE) -> bool:
	var m := car.spec
	var data := {"schema":1,"body_hash":car.body_hash(),"count":m.pack.recipe.n,"heavy":m.reinforced,"events":car.history,
		"steps":Engine.get_physics_frames()-car.tick_origin,"joules":m.reserve(m.battery),
		"isolated":m.pack.isolated_j,"failed":m.pack.failed,"wire":m.wire_ok,"lights":m.lights,
		"parked":car.parked,"hinges":{},"bodies":{},"scrap":[],"revision":revision,
		"crash":{"pending":car.crash.pending,"cooldown":car.crash.cooldown,"age":car.crash.age,
			"count":car.crash.count,"joules":car.crash.joules,"assigned":car.crash.assigned,
			"normal_speed":car.crash.normal_speed,"spent":car.crash.spent,"order":car.crash.order}}
	for id in car.gates:
		data.hinges[id] = car.hinge_state(id)
	for uid in car.bodies:
		var b: RigidBody3D = car.bodies[uid]
		data.bodies[uid] = [b.transform,b.linear_velocity,b.angular_velocity,b.sleeping]
	for b in car.scrap:
		data.scrap.append([b.transform,b.linear_velocity,b.angular_velocity,b.sleeping])
	var file := FileAccess.open(path,FileAccess.WRITE)
	if not file:
		return false
	file.store_var(data)
	file.flush()
	return file.get_error()==OK


static func read_file(path := FILE) -> Dictionary:
	var file := FileAccess.open(path,FileAccess.READ)
	if not file:
		return {}
	var data = file.get_var(false)
	if data is Dictionary and data.get("schema")==1 and data.get("count") in [1000,10000,100000]:
		return data
	return {}


func _relax(frames: int) -> void:
	if frames<=0:
		return
	for d in car.gates.values():
		for p in [d.outer,d.inner]:
			if p.sheet.spring:
				p.sheet.relax(frames/60.0)
				p.flush()
	for id in car.relaxing:
		var p: Car.BodySheet = car.panels[id]
		p.sheet.relax(frames/60.0)
		p.flush()


func restore(data: Dictionary) -> bool:
	# Replay material-local strikes, then restore transforms independently
	# of frame rate and solver order. Only called for a fresh matching car.
	if not data or data.get("body_hash","")!=car.body_hash() or car.history or car.spec.pack.recipe.n!=data.count or car.spec.reinforced!=data.heavy:
		return false
	var m := car.spec
	car.replaying = true
	var previous := 0
	for e in data.events:
		_relax(e[0]-previous)
		previous = e[0]
		var id: int = e[1].id
		if e[5]:
			car.set_hinge(id,e[5])
		m.stores[m.battery].joules = e[6]
		var axes: Basis = car.gates[id].leaf.global_basis if e[5] else car.skins[id].global_basis
		if not car.impact(e[1],axes*e[2],e[3],e[4]):
			return false
	_relax(data.steps-previous)
	car.history = data.events
	car.tick_origin = Engine.get_physics_frames()-data.steps
	car.replaying = false
	for id in data.hinges:
		car.set_hinge(id,data.hinges[id])
	if data.bodies.has(m.cargo) and m.owner[m.cargo]==0:
		car.release(m.cargo)
	if data.bodies.size()!=car.bodies.size() or data.scrap.size()!=car.scrap.size():
		return false
	for uid in data.bodies:
		if not car.bodies.has(uid):
			return false
		_restore_pose(car.bodies[uid],data.bodies[uid])
	for i in car.scrap.size():
		_restore_pose(car.scrap[i],data.scrap[i])
	for key in data.crash:
		car.crash.set(key,data.crash[key])
	car.parked = data.parked
	car.main.freeze = data.parked
	m.stores[m.battery].joules = data.joules
	m.pack.isolated_j = data.isolated
	m.pack.failed = data.failed
	m.circuit(data.wire)
	m.headlamps(data.lights)
	car.set_physics_process(not car.parked or not car.debris.is_empty() or not car.relaxing.is_empty() or not car.crash.pending.is_empty())
	car.power_changed()
	revision = data.revision
	return true


func _restore_pose(b: RigidBody3D,row: Array) -> void:
	b.transform = row[0]
	b.linear_velocity = row[1]
	b.angular_velocity = row[2]
	b.sleeping = row[3]
