extends SceneTree
const Lab = preload("res://scripts/research/vehicles/kart_range.tscn")
var errors := 0
var checks := 0


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func ticks(n: int) -> void:
	for i in n:
		await physics_frame


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var lab := Lab.instantiate()
	root.add_child(lab)
	await ticks(90)
	var car = lab.car
	var m = car.model
	check(car.bodies.size()==1 and car.rebuilds==1 and m.wheels_live.size()==4,"single assembly")
	check(car.parked and car.visits==0 and not car.is_physics_processing(),"sleep")
	lab.interact = true
	await ticks(2)
	check(not lab.seated,"no remote entry")
	lab.held[KEY_W] = true
	await ticks(14)
	check(lab._beside(),"approach")
	lab.interact = true
	await ticks(12)
	check(lab.seated and lab.pilot.get_parent()==car.main and lab.pilot.collider.disabled,"take seat")
	check(car.parked and car.throttle==0,"walking input does not start car")
	lab.held[KEY_S] = true
	await ticks(3)
	lab.held.erase(KEY_S)
	await ticks(3)
	check(lab.locked and car.parked,"opposing inputs do not unlock seat")
	var column_axis: Vector3 = car.helm.basis.x
	lab.held.clear()
	await ticks(2)
	lab.held[KEY_W] = true
	await ticks(52)
	check(car.speed()>2 and car.main.position.x>1 and m.reserve(m.battery)<m.PACK_J,"electric drive")
	lab.held[KEY_A] = true
	await ticks(14)
	check(car.steering>.65 and car.main.angular_velocity.y>0,"steering")
	check(car.helm.basis.y.z<0,"steering wheel follows left turn")
	check(column_axis.is_equal_approx(car.helm.basis.x),"fixed steering axis")
	check(lab.pilot.global_position.distance_to(car.frame(0)*car.SEAT)<.001,"anchored")
	for i in 2:
		check(lab.pilot.limbs[i][7].global_position.distance_to(car.grips[i].global_position)<.001,"hand follows wheel")
	lab.interact = true
	await ticks(2)
	check(lab.seated,"moving exit refused")
	lab.held = {KEY_SPACE:true}
	await ticks(160)
	lab.held.clear()
	check(car.parked and absf(car.speed())<.01,"stop")
	print("drive x=",car.main.position.x," z=",car.main.position.z," used_j=",m.PACK_J-m.reserve(m.battery)," bodies=",car.bodies.size())
	lab.interact = true
	await ticks(3)
	check(not lab.seated and lab.pilot.get_parent()==lab and not lab.pilot.collider.disabled,"exit")
	var rest: Vector3 = car.main.position
	lab.held[KEY_W] = true
	await ticks(20)
	check(car.parked and car.main.position.distance_to(rest)<.001 and m.watts==0,"input returned")
	lab.reset()
	lab.pilot.position = Vector3(0,.02,-1.35)
	await ticks(2)
	lab.interact = true
	await ticks(4)
	check(lab.seated,"board from left")
	lab.held[KEY_S] = true
	await ticks(21)
	check(lab.car.speed() < -1,"reverse")
	lab.held.clear()
	lab.reset()
	lab.pilot.position = Vector3(0,.02,-1.35)
	lab.interact = true
	await ticks(4)
	lab.track.obstacle(Vector3(0,.6,1.45),Vector3(1.3,1.2,.18),"345566")
	await ticks(3)
	lab.interact = true
	await ticks(3)
	check(not lab.seated and lab.pilot.position.z<0,"blocked right exit")
	lab.interact = true
	await ticks(3)
	lab.track.obstacle(Vector3(0,.6,-1.45),Vector3(1.3,1.2,.18),"345566")
	await ticks(3)
	lab.interact = true
	await ticks(3)
	check(lab.seated and lab.pilot.collider.disabled,"blocked both exits")
	lab.restart = true
	await ticks(3)
	check(not lab.seated and lab.car.parked and lab.car.bodies.size()==1,"reset occupied")
	lab.pilot.position = Vector3(0,.01,1.77)
	lab.interact = true
	await ticks(3)
	check(not lab.seated and not lab.nearby,"no boarding through divider")
	lab.free()
	print("KART checks=",checks," errors=",errors)
	quit(int(errors>0))
