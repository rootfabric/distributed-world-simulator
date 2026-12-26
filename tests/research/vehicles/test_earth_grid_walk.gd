extends SceneTree

const Server = preload("res://scripts/research/vehicles/earth_kart_server.gd")
const Client = preload("res://scripts/research/vehicles/earth_kart_client.gd")
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Movement = Server.Rig.Movement
var motor := Movement.new()
var failures := 0


func _initialize() -> void:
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


func _run() -> void:
	Movement.earth_floor = Buildings.Excavation.new()
	check(walk() > 1.9, "baseline")
	var server := Server.new()
	root.add_child(server)
	server.start(null)
	var state := server.rig.state
	state.merge({"x":0.0,"z":0.0,"h":0.0},true)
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
	check(walk() == stop, "same stop on client and server")
	client.camera.free()
	client.hud.free()
	client.free()
	check(walk() > 1.9 and Movement.earth_vehicles.is_empty(), "cleanup")
	Movement.earth_floor = null
	print("GRID_0 stop=",stop," failures=",failures)
	quit(int(failures > 0))
