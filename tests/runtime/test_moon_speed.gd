extends SceneTree

const Camera = preload("res://scripts/world/earth/earth_mvp_free_camera.gd")
const Site = preload("res://scripts/world/moon_range/site.gd")
const C := 149_597_870_700.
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
	var base := camera.position
	Input.action_press("move_forward")
	for i in 60:
		camera.fly(1./60.)
	Input.action_release("move_forward")
	var travelled := camera.position.distance_to(base)
	print("Manual distance in 1 s: ", travelled, " m")
	check(absf(travelled-9.)<.00001,"default distance in 1s")
	camera.position = base
	check(camera.speed_mps()==9.,"default")
	for i in 10:
		camera.adjust_speed(1.)
		check(camera.speed_mps()==9.*pow(2.,i+1),"wheel "+str(i+1))
	for i in 7:
		camera.adjust_speed(1.)
		check(camera.speed_mps()==9216.*pow(8.,i+1),"fast wheel "+str(i+1))
	camera.adjust_speed(1.)
	check(camera.speed_mps()==C,"18 steps without Shift")
	Input.action_press("boost")
	check(camera.speed_mps()==C,"Shift cap")
	Input.action_release("boost")
	camera.adjust_speed(100.)
	camera.adjust_speed(-1.)
	check(camera.speed_mps()==19327352832.,"immediate slowdown")
	camera.adjust_speed(.5)
	camera.adjust_speed(.5)
	check(camera.speed_mps()==C,"fractional wheel")
	Input.action_press("move_forward")
	for i in 60:
		camera.fly(1./60.)
	Input.action_release("move_forward")
	check(absf(camera.position.distance_to(base)-C)<.001,"one AU in one second")
	camera.position = base
	for value in [.28125, 9., 18., 36., 288., 9215., 9216., 9217., 1.e6, 1.e11, C]:
		camera.set_speed_mps(value)
		check(is_equal_approx(camera.speed_mps(),value),"speed command %s" % value)
	var clock = preload("res://scripts/simulation/time/simulation_clock.gd").new()
	clock.setup({"initial_time_s":23667042.900366, "time_scale":600.})
	rig.simulation_clock = clock
	var system = preload("res://scripts/world/planetary/celestial_system.gd").new()
	var ids: Array[String] = ["earth"]
	check(system.setup(ids,clock,"persistent",{}), "frame graph")
	var env = preload("res://scripts/simulation/celestial/celestial_environment.gd").new()
	check(env.setup(system), "ephemeris")
	var orbit = rig._orbit
	var solar = preload("res://scripts/simulation/celestial/solar_environment.gd")
	orbit.update(env,camera._anchor,rig.chart.datum)
	var start: Vector3 = orbit.earth_chart.affine_inverse()*orbit.frames.moon.origin
	var sample: Dictionary = env.sample_for_body("earth",camera._anchor.origin,Vector3.UP,["moon"])
	check(start.normalized().angle_to(sample.targets.moon.direction) < .000001, "disk and chart agree")
	var arrival := Vector3.ZERO
	for id in ["moon","sun"]:
		camera.position = Vector3.UP*3.
		rig._camera_moon = false
		orbit.space = false
		rig._aim_body(id,true)
		var entered := false
		for i in 6000:
			clock.advance(1./60.)
			orbit.update(env,camera._anchor,rig.chart.datum)
			rig._advance_cruise(1./60.)
			entered = entered or orbit.space
			if not rig._cruising:
				break
		check(entered and not rig._cruising, id+" cruise completes")
		if id == "moon":
			arrival = camera.position
			check(rig._camera_moon and arrival.distance_to(rig.MOON_ARRIVAL)<.001,"moving pad")
			check(start.distance_to(orbit.earth_chart.affine_inverse()*orbit.frames.moon.origin)>1.e7,"moving Moon")
			clock.advance(10.)
			orbit.update(env,camera._anchor,rig.chart.datum)
			rig._cross_space()
			check(camera.position == arrival,"stable surface")
		else:
			var r := camera.position.length()
			check(absf(r-orbit.radii.sun-1500000.)<.01,"solar approach")
			var state: Dictionary = solar.sample(r,orbit.radii.sun)
			check(state.layer=="chromosphere" and state.flux_w_m2>6.e7,"solar flux")
			solar.heat_step(orbit.probe,state,10.)
			check(orbit.probe.overheated and orbit.probe.damage_j>0.,"thermal damage")
			var hit: Vector3 = orbit.clip_sun(camera.position,-camera.position)
			check(absf(hit.length()-orbit.radii.sun-1.)<.01,"swept photosphere")
	# Uninterrupted return from the chromosphere to the moving lunar site.
	rig._aim_body("moon",true)
	for i in 14400:
		clock.advance(1./60.)
		orbit.update(env,camera._anchor,rig.chart.datum)
		rig._advance_cruise(1./60.)
		if not rig._cruising:
			break
	print("return ",rig._cruising," lunar ",rig._camera_moon, " pos ", camera.position," speed ",rig._cruise_speed)
	check(not rig._cruising and rig._camera_moon and camera.position.distance_to(rig.MOON_ARRIVAL)<.001, "solar return")
	# A continuous manual crossing preserves the inertial pose in both directions.
	var local := camera.transform
	var before: Transform3D = rig._flight_frame_root() * local
	rig._manual_flight(0., Vector3(0.,30000000.,0.))
	var after: Transform3D = rig._flight_frame_root() * camera.transform
	check(orbit.space and after.origin.distance_to(before * Vector3(0.,30000000.,0.)) < .001, "manual departure")
	check(after.basis.is_equal_approx(before.basis), "inertial attitude")
	rig._manual_flight(0., Vector3(0.,-30000000.,0.))
	check(rig._camera_moon and camera.position.distance_to(local.origin)<.001, "manual return")
	system.free()
	camera.adjust_speed(-18.)
	check(camera.speed_mps()==9.,"back to default")
	camera.adjust_speed(-100.)
	check(camera.speed_mps()==9./32.,"minimum")
	check(Camera.CRUISE_LIMIT==7800000.,"cruise unchanged")
	print("speed=",C," arrival=",arrival," failures=",failures)
	camera.free()
	rig.free()
	quit(int(failures>0))
