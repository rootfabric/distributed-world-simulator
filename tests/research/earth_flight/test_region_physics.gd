extends SceneTree
## A real solver step, no fabricated collision events. Bodies start separated.
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Solver = preload("res://scripts/world/earth/earth_region_solver.gd")
var failures := 0

class Wire:
	var failed := false
	var frames := []
	func send(msg: Dictionary) -> void:
		frames.append(bytes_to_var(var_to_bytes(msg)))


class Region:
	var wire := Wire.new()
	var host := {"_service":Solver.Seam}
	func _cars() -> Array:
		return []


func check(ok: bool,label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ",label)


func _initialize() -> void:
	call_deferred("run")


func item(token: int,at: Vector3) -> Dictionary:
	var pose := Transform3D(Basis.IDENTITY,at)
	return {"op":"insert","kind":"item","token":token,"id":str(token),"epoch":1,
		"at":pose,"velocity":Vector3.ZERO,"spin":Vector3.ZERO,"sleeping":false,
		"release":{"key":"crate","at":pose,"launch":0},"anchor":at,
		"terrain":0,"wall":0,"debris":0,"other":0,"quiet":0,"stack":false,"strikes":0}


func run() -> void:
	var buildings := Buildings.new()
	root.add_child(buildings)
	buildings.setup(true,true)
	var soil := Buildings.Excavation.new()
	buildings.bind_terrain(soil)
	buildings.enable_objects()
	var solver := Solver.new()
	var wire := Wire.new()
	solver.setup("B",wire,buildings.objects,buildings)
	var box := Vector3(18,5,5)
	solver.command(item(1,box))
	var crate: RigidBody3D = solver.live[1].body
	solver.loose._spawn(solver,{"id":0,"epoch":0,"at":Transform3D(Basis.IDENTITY,box+Vector3.LEFT*1.4),
		"velocity":Vector3.RIGHT*9,"spin":Vector3.ZERO})
	var cube: RigidBody3D = solver.loose.bodies[0].body
	var at := Transform3D(Basis.IDENTITY,box+Vector3.RIGHT*1.0)
	var debris := {"op":"insert","kind":"fragment","id":25,"epoch":3,"token":2,"at":at,
		"state":{"shapes":[[Transform3D.IDENTITY,Vector3.ONE*.5]],"kg":6.0,"linear":0.1,
			"angular":0.1,"at":at,"velocity":Vector3.ZERO,"spin":Vector3.ZERO,"sleeping":false},
		"velocity":Vector3.ZERO,"spin":Vector3.ZERO,"sleeping":false}
	solver.command(debris)
	var fragment: RigidBody3D = solver.live[2].body
	var world: RID = buildings.houses[0].shell.get_world_3d().space
	for body in [crate,cube,fragment,buildings.objects.ground,buildings.houses[0].pile]:
		check(body.get_world_3d().space==world,"one physics space")
	var max_crate := 0.
	var max_fragment := 0.
	for i in 29:
		await physics_frame
		max_crate = maxf(max_crate,crate.linear_velocity.x)
		max_fragment = maxf(max_fragment,fragment.linear_velocity.x)
		solver.command({"op":"motion_ack"})
	check(max_crate>.5 and cube.linear_velocity.x<8.5,"cube transfers momentum to M4 crate")
	check(max_fragment>.5 and buildings.objects.bodies["1"].debris>0,"M4 crate transfers momentum to fragment")
	print("IMPACT crate=",max_crate," fragment=",max_fragment," cube=",cube.linear_velocity.x)
	solver.command({"op":"withdraw","token":1,"epoch":0})
	check(solver.live.has(1),"ignore stale withdrawal")
	solver.command({"op":"withdraw","token":1,"epoch":1})
	check(not solver.live.has(1) and not is_instance_valid(crate),"withdraw removes actual body")
	solver.command({"op":"clear","data":{"generation":1}})
	check(not is_instance_valid(cube) and is_instance_valid(fragment),"clear leaves rubble alone")
	var shot := item(3,Vector3(14,5,19.8))
	shot.velocity = Vector3.BACK*6.
	solver.command(shot)
	for i in 12:
		await physics_frame
		solver.command({"op":"motion_ack"})
	check(solver.live[3].has("leaving") and solver.live[3].body.freeze,"retire at seam")
	if solver.live[3].has("leaving"):
		check(solver.live[3].leaving.velocity.z>5 and solver.live[3].leaving.pose.origin.z>20.12,"exact outgoing momentum")
	var home = buildings.houses[0]
	var site := Vector3(14,5,9)
	home._spawn([0],Transform3D(Basis.IDENTITY,home.to_local(site)),Vector3.ZERO)
	var slab: RigidBody3D = home.moving.back().body
	solver.loose._spawn(solver,{"id":4,"epoch":0,"at":Transform3D(Basis.IDENTITY,site+Vector3.LEFT*1.4),
		"velocity":Vector3.RIGHT*10,"spin":Vector3.ZERO})
	var origin := Vector3(14,5,14)
	var actor := {"key":[1,"p"],"at":Transform3D(Basis.IDENTITY,origin),"kg":80.,
		"velocity":Vector3.ZERO,"axes":Basis.IDENTITY}
	var car := {"key":[0,0,0],"at":Transform3D(Basis.IDENTITY,origin+Vector3.LEFT*2),
		"kg":420.,"velocity":Vector3.RIGHT*7.,"axes":Basis.IDENTITY,"vehicle":true,"shapes":[[Transform3D.IDENTITY,Vector3.ONE*.6]]}
	solver.command({"op":"context","stamp":11,"eyes":{},"actors":{"a":actor,"car":car}})
	solver.command(item(5,origin+Vector3.LEFT))
	var slab_speed := 0.
	var crate_speed := 0.
	for i in 17:
		await physics_frame
		solver.command({"op":"motion_ack"})
		slab_speed = maxf(slab_speed,slab.linear_velocity.x)
		crate_speed = maxf(crate_speed,solver.live[5].body.linear_velocity.x)
	var changes := {}
	for frame in wire.frames:
		for key in frame.get("impacts",{}):
			changes[key] = changes.get(key,0.)+frame.impacts[key].delta.x
	print("CONTACT house=",slab_speed," crate=",crate_speed," feedback=",changes)
	check(slab_speed>.01,"cube pushes actual building section")
	check(crate_speed>.1 and changes.get("car",0)<0 and changes.get("a",0)>0,"car pushes crate into player and both controllers receive reaction")
	solver.command({"op":"context","stamp":12,"eyes":{},"actors":{}})
	await physics_frame
	await physics_frame
	check(solver.controlled.bodies.is_empty(),"no departed player collider")
	check(not wire.failed,"worker protocol")
	_vehicle_test(solver)
	await _pile_test(solver)
	print("REGION_PHYSICS failures=",failures)
	quit(int(failures>0))


func _vehicle_test(solver) -> void:
	var car := preload("res://scripts/research/vehicles/earth_kart_server.gd").new()
	root.add_child(car)
	car.start(null)
	var rig := car.rig
	var items := Solver.Items.new()
	var mirror := Solver.Items.Space.new()
	root.add_child(mirror)
	mirror.set_physics_process(false)
	mirror.soil = solver.space.soil
	mirror.query_only = true
	items.space = mirror
	items.physics = true
	car.regions = {"items":items}
	var s := rig.pose(rig.state)
	var hit := rig.pick(s*Vector3(.87,.435,-3),s.basis.z)
	for i in 3:
		car.break_part(hit.id,hit.point,hit.normal,hit.rubber,67600,s.basis.z)
		if not items.parts.bodies.is_empty():
			break
	check(items.parts.bodies.size()==1,"one detached wheel")
	if not items.parts.bodies.is_empty():
		var entry: Dictionary = items.parts.bodies.values()[0]
		var state: Dictionary = entry.state
		var msg := state.duplicate()
		msg.merge({"op":"insert","token":7,"kind":"vehicle","state":state})
		solver.command(bytes_to_var(var_to_bytes(msg)))
		var wheel: RigidBody3D = solver.live[7].body
		check(entry.body.freeze and not wheel.freeze and wheel.get_world_3d()==solver.space.get_world_3d(),"only worker integrates wheel")
		check(wheel.get_child_count()>0 and wheel.linear_velocity.length()>1,"wheel retains hull and velocity")
		check(items.parts.poses()[state.id].at.is_equal_approx(rig.bodies[state.uid].transform),"kart tangent transform roundtrip")
		solver.command({"op":"withdraw","token":7,"epoch":state.epoch})
		items.role = "B"
		items.regions = Region.new()
		var neighbor := Solver.Items.new()
		neighbor.space = mirror
		neighbor.role = "A"
		entry.body.position = mirror.soil.map.point(8.,2.,20.5)
		var velocity: Vector3 = entry.body.linear_velocity
		items.parts.step(items,[])
		var take: Dictionary = items.regions.wire.frames.front()
		neighbor.accept(take)
		neighbor.accept(take)
		check(items.parts.bodies.is_empty() and neighbor.parts.bodies.size()==1,"wheel crosses once independently of chassis")
		check(neighbor.parts.bodies[state.id].body.linear_velocity==velocity,"wheel velocity survives transfer")
	car.regions = null
	car.free()
	mirror.free()


func _pile_test(solver) -> void:
	var loose = solver.loose
	loose.clear()
	var p := Vector3(10,.18,10)
	for i in 2:
		loose._spawn(solver,{"id":i,"epoch":0,"at":Transform3D(Basis.IDENTITY,p+Vector3.UP*.34*i),
			"velocity":Vector3.ZERO,"spin":Vector3.ZERO})
	for tick in 65:
		await physics_frame
	var bottom: RigidBody3D = loose.bodies[0].body
	var top: RigidBody3D = loose.bodies[1].body
	check(bottom.freeze and top.freeze and loose.rest.parked.size()==2,"rest on terrain and a second cube")
	solver.space.soil.rebuilt.emit({Vector3i(-1,-1,-1):{}})
	await physics_frame
	await physics_frame
	check(bottom.freeze,"distant edit leaves pile asleep")
	var soil = solver.space.soil
	var row := {"transport_session_id":"pile","orientation_yaw":0.,
		"position":{"x":p.x,"y":0.,"z":p.z}}
	check(soil.dig("pile",row,-1.4,1).get("mode")=="cut","excavate pile footing")
	for i in 12:
		await physics_frame
	check(not bottom.freeze and not top.freeze and top.position.y<.45,"upper cube falls after excavation")
	loose.clear()
	p.x += 5
	for i in 2:
		loose._spawn(solver,{"id":i,"epoch":0,"at":Transform3D(Basis.IDENTITY,p+Vector3.UP*.34*i),
			"velocity":Vector3.ZERO,"spin":Vector3.ZERO})
	for tick in 65:
		await physics_frame
	top = loose.bodies[1].body
	check(top.freeze,"second stack must rest before impact")
	var incoming := item(6,p+Vector3.LEFT*1.7+Vector3.UP*.34)
	incoming.velocity = Vector3.RIGHT*14
	solver.command(incoming)
	var released := false
	var peak := 0.
	for i in 22:
		await physics_frame
		released = released or not top.freeze
		peak = maxf(peak,top.linear_velocity.x)
	check(released and peak>.05,"M4 impact wakes a parked cube and transfers momentum")
	print("PILE impact=",peak," released=",released)
	loose.clear()
	check(loose.rest.parked.is_empty() and loose.rest.above.is_empty(),"clear forgets support links")
