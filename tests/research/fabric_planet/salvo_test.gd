extends SceneTree
const Wall = preload("res://scripts/research/fabric_planet/masonry_range.tscn")
const Plate = preload("res://scripts/research/fabric_planet/breach_range.tscn")
var scene
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",scene.name," ",label)


func key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	scene._unhandled_input(event)


func settle() -> void:
	for i in 1500:
		if not scene.world.busy() and not scene.flights.active and not scene.burst:
			break
		await physics_frame
	for g in scene.world.debris.active:
		var b: RigidBody3D = g.body
		print("stuck ",g.stable," ",g.kg," ",b.get_contact_count()," ",b.position," a ",b.angular_velocity.length())
	check(not scene.world.busy() and not scene.schedule.active,"asleep")
	check(absf(scene.world.accounted()-12960.0)<0.001,"conservation")
	check(scene.flights.fired==scene.world.shots+scene.flights.misses,"accounting")


func trial() -> void:
	var shots = scene.flights
	key(KEY_2)
	key(KEY_SPACE)
	key(KEY_7)
	key(KEY_SPACE)
	check(shots.active.size()==2,"two concurrent launches")
	check(shots.active[0].speed==10 and shots.active[0].energy==1200,"slow snapshot")
	check(shots.active[1].speed==260 and shots.active[1].energy==67600,"compact snapshot")
	await physics_frame
	check(scene.world.shots==1 and shots.active.size()==1,"fast round overtook slow")
	check(scene.world.busy(),"debris active")
	var compact_loss: float = 12960.0-scene.world.total()
	key(KEY_SPACE)
	check(shots.fired==3,"input during debris")
	await settle()
	check(scene.world.shots==1 and shots.misses==2,"open bore passes both later rounds")
	key(KEY_H)
	key(KEY_3)
	key(KEY_SPACE)
	await settle()
	var heavy_loss: float = 12960.0-scene.world.total()
	check(compact_loss>0 and compact_loss<heavy_loss,"localized damage")
	print(scene.name," compact_kg=",compact_loss," heavy_kg=",heavy_loss)

	key(KEY_H)
	key(KEY_7)
	for x in [1.0,3.0,5.0,5.0]:
		scene._act({"world":Vector3(x,1.5,0.3)})
	await physics_frame
	check(scene.world.shots==3,"same tick hits")
	await physics_frame
	check(scene.world.shots==3 and shots.misses==1,"same tick rebuilt targets and miss")
	key(KEY_H)
	key(KEY_2)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.pressed = true
	scene._unhandled_input(wheel)
	key(KEY_B)
	check(scene.speed==9 and shots.active.front().speed==9,"burst retains wheel speed")
	for i in 20:
		await physics_frame
	check(shots.peak>=2 and scene.burst>0,"burst overlaps")
	key(KEY_H)
	check(not shots.active and shots.get_child_count()==0 and not scene.burst,"reset mid-burst")
	for i in 60:
		await physics_frame
	check(not shots.fired and not scene.world.shots,"no late hit")
	key(KEY_2)
	key(KEY_B)
	await settle()
	check(scene.world.shots==6 and shots.peak>=2,"six hits with overlap")
	print(scene.name," slow_peak=",shots.peak," shots=",scene.world.shots)
	key(KEY_H)
	key(KEY_7)
	key(KEY_B)
	var timings := []
	var previous := 0
	for i in 90:
		await physics_frame
		if scene.world.shots!=previous:
			previous = scene.world.shots
			timings.append(scene.world.elapsed)
	await settle()
	check(scene.world.shots==6 and timings.size()==6,"compact burst")
	var idle: int = scene.schedule.visits
	for i in 120:
		await physics_frame
	check(idle==scene.schedule.visits,"idle visits")
	print(scene.name," compact_us=",timings," idle_visits=",scene.schedule.visits-idle," kg=",scene.world.accounted())
	key(KEY_H)
	key(KEY_2)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = scene.camera.unproject_position(Vector3(2,1.5,0.3))
	press.pressed = true
	scene._unhandled_input(press)
	for i in 23:
		await physics_frame
	check(shots.fired>=3,"hold")
	scene._notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	var n: int = shots.fired
	await settle()
	check(n==shots.fired and not scene.held,"focus loss")
	key(KEY_H)
	key(KEY_7)
	scene.yaw = 0.9
	scene._orbit()
	var pixel: Vector2 = scene.camera.unproject_position(Vector3(2,1.5,0.30))
	scene._aim(pixel)
	scene._aim(pixel)
	await settle()
	check(scene.world.shots==2 and shots.misses==0,"steep ray hits the inner rim")
	key(KEY_H)
	key(KEY_7)
	scene.yaw = 0.45
	scene._orbit()
	pixel = scene.camera.unproject_position(Vector3(2,1.5,0.30))
	scene._aim(pixel)
	scene._aim(pixel)
	await settle()
	check(scene.world.shots==1 and shots.misses==1,"shallow ray clears the bore")


func run() -> void:
	for packed in [Wall,Plate]:
		scene = packed.instantiate()
		root.add_child(scene)
		await physics_frame
		await trial()
		scene.free()
	print("SALVO_TEST checks ",checks," errors ",errors)
	quit(int(errors>0))
