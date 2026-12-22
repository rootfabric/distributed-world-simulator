extends SceneTree
const Car = preload("res://scripts/research/fabric_planet/sedan_car.gd")
var car: Car
var errors := 0


func check(condition: bool,label: String) -> void:
	if not condition:
		errors += 1
		print("FAIL ",label)


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var start := Time.get_ticks_usec()
	car = Car.new()
	root.add_child(car)
	print("compile_ms=",(Time.get_ticks_usec()-start)/1000.0)
	var m := car.spec
	var id: int = m.doors[-1]
	var door: Car.Door = car.gates[id]
	check(car.bodies.size()==1 and car.main.get_child_count()==43,"compiled")
	check(car.visits==0 and not car.is_physics_processing(),"idle")
	var initial := car.main.mass
	var other: Car.Door = car.gates[m.doors[0]]
	check(other.outer.patches[0].model.mesh==door.outer.patches[0].model.mesh,"shared mesh")
	car.operate(id)
	for i in 130:
		await physics_frame
	check(door.joint.angle==door.OPEN and car.forms[id].global_position.z>1.5,"swing")
	car.operate(id)
	for i in 130:
		await physics_frame
	check(door.latched,"closed")
	var target := Vector3(0.66,0.515,0)
	var world := door.leaf.to_global(target)
	var hit := car.pick(world+Vector3.BACK*2,Vector3.FORWARD)
	check(hit.get("id")==id and hit.get("part")=="outer","outside")
	if hit:
		car.impact(hit,Vector3.FORWARD,1024,0.2)
	var again := car.pick(world+Vector3.BACK*2,Vector3.FORWARD)
	check(again.get("id")!=id,"through")
	check(not other.outer.sheet.lost,"independent damage")
	check(door.outer.sheet.lost>0 and door.inner.sheet.lost>0,"pierce")
	for i in [2,0,1]:
		var p := door.leaf.to_global(door.Parts.PINS[i])
		var h := door.pick(p+Vector3.BACK,Vector3.FORWARD)
		h.id = id
		car.impact(h,Vector3.FORWARD,274,1)
	check(car.bodies.size()==2 and m.owner[id]!=0 and door.released,"detach")
	var mass := car.loose_kg
	for b in car.bodies.values():
		mass += b.mass
	check(is_equal_approx(initial,mass),"mass")
	print("SEDAN_BODY errors=",errors," pieces=",car.bodies.size()," mass=",mass)
	car.free()
	quit(int(errors>0))
