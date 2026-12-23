extends SceneTree

const Camera = preload("res://scripts/world/earth/earth_mvp_free_camera.gd")
const Site = preload("res://scripts/world/moon_range/site.gd")
const C := 299_792_458.
var failures := 0


class FlightRig extends "res://scripts/app/earth_char1_avatar_app.gd":
	var chart := MoonSite.Chart.new()

	func _moon_datum() -> float:
		return chart.datum

	func _lunar_anchor() -> Transform3D:
		return Transform3D.IDENTITY


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAILED ",label)


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	for key in ["move_left","move_right","move_forward","move_back","move_up","move_down","boost","roll_left","roll_right"]:
		if not InputMap.has_action(key):
			InputMap.add_action(key)
	var rig := FlightRig.new()
	var camera := Camera.new()
	rig._flight = camera
	rig._mvp_spectator_enabled = true
	camera._anchor = Transform3D(Basis.IDENTITY,Vector3.UP*Site.EARTH_SITE_RADIUS)
	camera._radius = Site.EARTH_SITE_RADIUS
	camera._height = func(_direction): return 0.
	check(camera.speed_mps()==9.,"default")
	for i in 24:
		camera.adjust_speed(1.)
		check(camera.speed_mps()==9.*pow(2.,i+1),"wheel "+str(i+1))
	camera.adjust_speed(1.)
	check(camera.speed_mps()==C,"25 steps without Shift")
	Input.action_press("boost")
	check(camera.speed_mps()==C,"Shift cap")
	Input.action_release("boost")
	camera.adjust_speed(100.)
	camera.adjust_speed(-1.)
	check(camera.speed_mps()==150994944.,"immediate slowdown")
	camera.adjust_speed(.5)
	camera.adjust_speed(.5)
	check(camera.speed_mps()==C,"fractional wheel")
	rig._aim_moon(false)
	var start := camera.position
	var vector := Site.opposite(rig.MOON_ARRIVAL,rig.chart.datum)-start
	var seconds := vector.length()/C
	Input.action_press("move_forward")
	var elapsed := 0.
	var crossings := 0
	while elapsed < seconds:
		var dt := minf(1./60.,seconds-elapsed)
		var was := rig._camera_moon
		camera.fly(dt)
		rig._cross_space()
		elapsed += dt
		crossings += int(was != rig._camera_moon)
		var current := Site.opposite(camera.position,rig.chart.datum) if rig._camera_moon else camera.position
		check(current.distance_to(start+vector.normalized()*C*elapsed)<.001,"trajectory")
	Input.action_release("move_forward")
	check(rig._camera_moon and crossings==1 and camera.position.distance_to(rig.MOON_ARRIVAL)<.001,"crossing")
	var arrived := camera.position
	camera.fly(1./60.)
	check(camera.position == arrived,"stop")
	camera.adjust_speed(-25.)
	check(camera.speed_mps()==9.,"back to default")
	camera.adjust_speed(-100.)
	check(camera.speed_mps()==9./32.,"minimum")
	check(Camera.CRUISE_LIMIT==7800000.,"cruise unchanged")
	print("speed=",C," time=",seconds," crossings=",crossings," arrival=",arrived," failures=",failures)
	camera.free()
	rig.free()
	quit(int(failures>0))
