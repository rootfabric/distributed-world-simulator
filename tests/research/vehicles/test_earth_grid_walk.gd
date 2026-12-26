extends SceneTree

const Server = preload("res://scripts/research/vehicles/earth_kart_server.gd")
const Client = preload("res://scripts/research/vehicles/earth_kart_client.gd")
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Movement = Server.Rig.Movement
var motor := Movement.new()
var failures := 0


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP","1")
	motor = Movement.new()
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func walk(actor := "walker") -> float:
	var old := {"logical_player_id":actor, "position":{"x":0.0,"y":0.0,"z":-2.0},
		"velocity":{"x":0.0,"y":0.0,"z":6.0}}
	for tick in 40:
		var next := old.duplicate(true)
		next.position.z += .1
		motor.project_excavation(old, next, {}, 1.0/60)
		old = next
	return old.position.z


func tick(row: Dictionary, jump := false, forward := 0.0) -> Dictionary:
	var intent := {"jump_pressed":jump,"move_z":forward,"sprint":false}
	var result := motor.apply_fixed_tick(row,row.get("last_input_sequence",0)+1,intent,1.0/60.0)
	check(result.success,"fixed tick accepted")
	return result.details.player


func moving_contacts(state: Dictionary) -> void:
	state.merge({"x":0.0,"z":0.0,"h":0.0},true)
	var walker := tick({"logical_player_id":"pedestrian","position":{"x":0.0,"y":0.0,"z":-.83}})
	for i in 10:
		state.z -= .15
		walker = tick(walker)
		check(walker.position.z <= state.z-.75, "moving chassis pushes an idle pedestrian")
	check(walker.position.z > -2.26, "correction stops at the nearest clear edge")
	var after := tick(walker)
	check(after.position == walker.position, "no drift after the car stops")
	state.z = 0.0
	var rider := {"logical_player_id":"passenger","position":{"x":.87,"y":0.0,"z":-1.6}}
	var peak := 0.0
	for i in 90:
		rider = tick(rider,i == 0,-.22 if i < 39 else 0.0)
		peak = maxf(peak,rider.position.y)
	check(peak > 1.0 and absf(rider.position.y-.87) < .001,"jump and land on wheel")
	var start := Vector3(rider.position.x,rider.position.y,rider.position.z)
	for i in 20:
		state.x += .12
		state.h += .025
		rider = tick(rider)
		var current := Vector3(rider.position.x,rider.position.y,rider.position.z)
		check(current.distance_to(Server.Rig.pose(state)*start) < .001,"moving and turning deck")
	rider = tick(rider,true)
	var airborne: float = rider.position.x
	state.x += .15
	rider = tick(rider)
	check(rider.position.y > .95 and absf(rider.position.x-airborne) < .001,"jump releases support")
	state.merge({"x":0.0,"z":0.0,"h":0.0},true)


func mounted_platform(rig, state: Dictionary) -> void:
	# Same local bounds contract as a mounted building block.
	rig.mounts["test"] = {"at":Vector3(0,1.5,0),"size":Vector3(.5,.4,.5)}
	var row := tick({"logical_player_id":"builder","position":{"x":0.0,"y":1.7,"z":0.0}})
	state.x += .15
	row = tick(row)
	check(absf(row.position.x-.15) < .00001,"mounted block carries a rider")
	var key := Vector2.ZERO
	Movement.earth_walls[key] = [AABB(Vector3(.21,1.7,-1),Vector3(.04,2,2))]
	state.x += .15
	row = tick(row)
	check(row.position.x < .21,"a platform must not carry through a wall")
	Movement.earth_walls.erase(key)
	rig.mounts.erase("test")
	state.x += .15
	var falling := tick(row)
	check(falling.position.y < row.position.y and falling.position.x == row.position.x,
		"removing the support releases the rider")
	state.x = 0.0


func deck_recovery(server) -> void:
	var state: Dictionary = server.rig.state
	var actor := "standing"
	var local := Vector3(.87,.87,-.8)
	var row := {"logical_player_id":actor,"transport_session_id":"first",
		"position":{"x":local.x,"y":local.y,"z":local.z}}
	# A fixed input sequence also runs on a neutral server tick.
	for step in 100:
		var before := row.duplicate(true)
		var result := motor.apply_fixed_tick(before,1,{"jump_pressed":false,"sprint":false},1.0/60.0)
		row = result.details.player
		server.project(actor,before,row)
		var expected: Vector3 = Server.Rig.pose(state)*local
		var point := Vector3(row.position.x,row.position.y,row.position.z)
		check(point.distance_to(expected)<.001,"neutral turn keeps exact local contact %d" % step)
		check(server.deck_local.has(actor),"server records support %d" % step)
		if step == 25:
			motor = Movement.new()
		if step == 51:
			# Reconciliation rewound by one vehicle snapshot.
			row.position.x -= .36
		row.position.x = snappedf(row.position.x,.001)
		row.position.z = snappedf(row.position.z,.001)
		state.x += .12
		state.h += .034
		state.lift = -.28*sin(step*.03)
		state.pitch = -.26*sin(step*.03)
		state.bank = .08*sin(step*.04)
	var previous: float = row.position.x
	row.transport_session_id = "second"
	motor = Movement.new()
	var fresh := tick(row)
	check(absf(fresh.position.x-previous)<.001,"a new session cannot inherit a previous seatless anchor")
	server.set_deck(actor,"first",null)
	state.merge({"lift":0.0,"pitch":0.0,"bank":0.0},true)
	state.merge({"x":0.0,"z":0.0,"h":0.0},true)
	motor = Movement.new()


func _run() -> void:
	Movement.earth_floor = Buildings.Excavation.new()
	check(walk() > 1.9, "baseline")
	var server := Server.new()
	root.add_child(server)
	server.start(null)
	var state := server.rig.state
	state.merge({"x":0.0,"z":0.0,"h":0.0},true)
	moving_contacts(state)
	deck_recovery(server)
	mounted_platform(server.rig,state)
	var stop := walk()
	check(stop < -.7 and stop > -1.5, "chassis stops pedestrian")
	check(not server.rig.blocked(state), "kart does not block itself")
	server.driver = "driver"
	check(walk("driver") > 1.9 and walk() == stop, "only the driver bypasses this body")
	state.h = PI/2
	check(walk() < -1.4, "rotation")
	state.x = 6.0
	check(walk() > 1.9, "no stale box after moving")
	state.x = 0.0
	state.h = 0.0
	var car := server.rig
	car.show_state(state)
	var hit := car.pick(Vector3(.87,.435,-3),Vector3.BACK)
	var event := {"i":hit.id,"p":car.pack(hit.point),"n":car.pack(hit.normal),"j":67600,"t":hit.rubber}
	for i in 3:
		car.fracture(event)
		if car.bodies.size() > 1:
			break
	var uid: int = car.model.owner[hit.id]
	check(uid != 0, "wheel detached")
	if uid != 0:
		state.x = 6.0
		car.bodies[uid].position = Vector3(0,.44,0)
		check(walk() < -.3, "detached wheel remains after car moves")
		car.bodies[uid].position.x = 6.0
		check(walk() > 1.9, "wheel leaves no stale obstacle")
	server.free()
	var client := Client.new()
	root.add_child(client)
	client.add_child(client.rig)
	client.shown.merge({"x":0.0,"z":0.0,"h":0.0},true)
	check(walk() > 1.9, "before first snapshot")
	client.serial = 1
	moving_contacts(client.shown)
	mounted_platform(client.rig,client.shown)
	check(walk() == stop, "same stop on client and server")
	client.camera.free()
	client.hud.free()
	client.free()
	check(walk() > 1.9 and Movement.earth_vehicles.is_empty(), "cleanup")
	Movement.earth_floor = null
	print("GRID_0 stop=",stop," failures=",failures)
	quit(int(failures > 0))
