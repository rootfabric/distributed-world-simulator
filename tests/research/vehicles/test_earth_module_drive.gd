extends SceneTree
const Car = preload("res://scripts/research/vehicles/earth_kart.gd")
const Export = preload("res://scripts/world/earth/earth_fragment_export.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _run() -> void:
	var car := Car.new()
	root.add_child(car)
	var ids: Dictionary = car.model.ids
	var initial := car.driving_mass()
	var count := Export.shapes_of(car.main).size()
	var pos := {"x":car.state.x,"y":0.0,"z":car.state.z}
	car.state.q = 731.0
	car.apply_modules({"wheel_front_l":true},-1)
	check(car.state.q == 731.0 and car.model.wheels_live.size() == 3,"wheel and charge")
	check(is_equal_approx(initial-car.driving_mass(),18.0),"wheel mass")
	check(car.forms[ids.wheel_front_l].disabled and not car.skins[ids.wheel_front_l].visible,"wheel shape")
	check(Export.shapes_of(car.main).size() == count-1,"worker contact geometry")
	var boxes: Array[AABB] = []
	car.append_walking_boxes(car.state,AABB(Vector3(pos.x-3,-1,pos.z-3),Vector3(6,5,6)),boxes,false)
	check(boxes.size() == count-1,"walking geometry")
	car.step(5)
	check(car.state.s > 0 and car.state.w == 10800,"three driving wheels")
	var charge: float = car.state.q
	car.apply_modules({"wheel_front_l":true,"motor_front_l":true,"seat":true},-1)
	check(car.state.q == charge and not car.part_installed("back"),"seat assembly")
	check(is_equal_approx(initial-car.driving_mass(),54.0),"assembly mass")
	car.mounts["guest"] = {"kind":"seat","at":Vector3(0,1,1),"size":Car.Sockets.SIZE.seat,"turn":0,"kg":9}
	check(not car.can_board(pos,car.state,false) and car.can_board(pos,car.state,true),"guest without driver seat")
	car.apply_modules({"battery":true},-1)
	check(car.can_board(pos,car.state,false) and car.can_board(pos,car.state,true),"boarding without battery")
	car.state.s = 0.0
	car.step(8)
	check(car.state.q == 0 and car.state.w == 0 and car.state.s == 0 and car.state.r == 0,"no pack")
	car.apply_modules({},charge)
	check(car.state.q == charge and car.model.stores[ids.battery].joules == charge,"restore exact charge")
	car.step(8)
	check(car.state.w == 14400 and car.state.r > 0 and car.state.s > 0,"restore drive")
	car.apply_modules({"wheel_rear_l":true,"wheel_rear_r":true},-1)
	check(not car.usable(),"insufficient wheel support")
	car.apply_modules({},-1)
	car.model.owner[ids.nose] = 1
	check(not car.part_installed("nose"),"detached by damage")
	car.free()
	print("EARTH_MODULE_DRIVE failures=",failures)
	quit(1 if failures else 0)
