extends SceneTree
## Shared authority/client range and inventory-independent seat selection.
const View = preload("res://scripts/research/vehicles/earth_kart_client.gd")

class Client:
	var position := {"x":-8.6,"y":0.0,"z":3.0}
	var packets := []

	func get_local_player_record() -> Dictionary:
		return {"position":position}

	func get_local_player_id() -> String:
		return "b"

	func send_vehicle(kind: String, payload: Dictionary) -> void:
		packets.append({"kind":kind,"payload":payload})


class App:
	func _carry_for(_actor: String) -> Dictionary:
		return {"held":true}


var failures := 0


func check(value: bool, label: String) -> void:
	if not value:
		failures += 1
		push_error(label)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view := View.new()
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.net = Client.new()
	view.app = App.new()
	view.epoch = 4
	view.driver = "a"
	view.rig.mounts = {"p1":{"kind":"seat","at":Vector3(-1,1.24,0),"turn":2,"size":Vector3(.64,.88,.56)}}
	root.add_child(view)
	var observer := Camera3D.new()
	root.add_child(observer)
	observer.current = true
	observer.position = Vector3(-7.6,1.6,3)
	observer.look_at(Vector3(-6,1.2,3))
	var person: Dictionary = view.net.position
	check(not view.rig.can_board(person,view.shown,false),"outside driver reach")
	check(view._near(),"passenger reached from the side at 2.6 m")
	check(view.rig.can_board({"x":-6.0,"y":1.68,"z":3.0},view.shown,true),"on mounted seat")
	check(not view.rig.can_board({"x":-6.0,"y":3.6,"z":3.0},view.shown,true),"too high above seat")
	check(not view.rig.can_board({"x":-6.0,"y":0.0,"z":6.2},view.shown,true),"far from actual seat")
	var event := InputEventKey.new()
	event.keycode = KEY_E
	event.pressed = true
	check(view.key(event),"consume E")
	check(view.net.packets.size()==1 and view.net.packets[0].payload.seat=="passenger","enter with hands full")
	event.echo = true
	view.key(event)
	check(view.net.packets.size()==1,"ignore repeat")
	event.echo = false
	person.x = -12.0
	check(not view.key(event) and view.net.packets.size()==1,"out of reach")
	person.x = -7.6
	view.driver = ""
	check(view._aims_at_passenger(),"camera hits passenger seat")
	view.key(event)
	check(view.net.packets.back().payload.seat=="passenger","aimed E chooses passenger even when driver free")
	observer.look_at(Vector3(-6,.8,4))
	view.key(event)
	check(view.net.packets.back().payload.seat=="driver","normal E chooses driver")
	event.shift_pressed = true
	view.key(event)
	check(view.net.packets.back().payload.seat=="passenger","Shift+E always targets passenger")
	view.rig.free()
	view.camera.free()
	view.hud.free()
	view.free()
	observer.free()
	print("EARTH_KART_BOARDING failures=",failures)
	quit(int(failures>0))
