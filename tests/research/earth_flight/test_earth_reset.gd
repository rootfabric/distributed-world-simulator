extends SceneTree

const Houses = preload("res://scripts/world/earth/earth_buildings.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Reset = preload("res://scripts/world/earth/earth_reset.gd")
var failed := false


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true


func run() -> void:
	var auth := Reset.new()
	OS.set_environment(Reset.Operator.KEY, Crypto.new().generate_random_bytes(32).hex_encode())
	var packet := {"scope":"all","serial":1,"proof":Reset.proof("a","one",1,"all")}
	check(auth.authorize("b","one",packet) == "DENIED","observer")
	check(auth.authorize("a","other",packet) == "DENIED","session")
	packet.scope = "voxels"
	check(auth.authorize("a","one",packet) == "DENIED","scope")
	packet.scope = "all"
	check(auth.authorize("a","one",packet).is_empty(),"operator")
	check(auth.authorize("a","one",packet) == "STALE","replay")
	OS.unset_environment(Reset.Operator.KEY)

	var folder := ProjectSettings.globalize_path("res://artifacts/reset-test-" + Crypto.new().generate_random_bytes(8).hex_encode())
	var soil := Soil.new()
	check(soil.open(folder),"open")
	var range_server := Houses.new()
	root.add_child(range_server)
	range_server.setup(true)
	range_server.bind_terrain(soil)
	range_server.enable_objects()
	var crate := {"at":Transform3D(Basis.IDENTITY,Vector3(-5,0.9,-6.9)), "key":"crate","launch":1}
	range_server.objects.reconcile({"crate":crate})
	for tick in 320:
		await physics_frame
	var body_at_wall: RigidBody3D = range_server.objects.bodies.crate.body
	var at_wall := body_at_wall.transform
	check(range_server.reset_range("voxels") and body_at_wall.transform == at_wall,"keep crate by wall")
	range_server.objects.reconcile({})
	var row := {"transport_session_id":"one","orientation_yaw":0.0,"position":{"x":-5.0,"y":0.0,"z":-7.98}}
	check(soil.dig("a",row,-1.4,1).has("data"),"undermine")
	check(range_server.reset_range("buildings"),"restore on undermined ground")
	check(soil.revision == 1 and range_server.houses[0].lost > 0,"still lacks bearing")
	for i in 1000:
		await physics_frame
		if range_server.houses[0].phase == 0:
			break
	var house = range_server.houses[0]
	check(house.phase == 0 and house.balanced(),"settled before filling")
	var damage: int = house.hp.count(0)
	check(soil.store.append(Vector3(1500000000,0,0)),"unloaded page")
	check(range_server.reset_range("voxels"),"fill beneath rubble")
	check(house.hp.count(0) >= damage and damage > 0,"damage retained")
	for i in 1200:
		await physics_frame
		if house.phase == 0:
			break
	print("debris after fill ",house.phase," ",range_server.reports[0].lowest_m)
	check(house.phase == 0 and house.balanced() and range_server.reports[0].lowest_m > -0.1,"rubble above new ground")
	check(soil.revision == 0 and soil.field.cuts.is_empty() and soil.tiles.is_empty(),"empty ground")
	var reopened := Soil.new()
	check(reopened.open(folder) and reopened.revision == 0,"restart")
	check(soil.dig("b",row,-1.4,2).has("data"),"new cut")
	var file := FileAccess.open(folder.path_join("not-a-page"),FileAccess.WRITE)
	file.close()
	check(not range_server.reset_range("all") and soil.revision == 1 and house.hp.count(0) > 0,"refuse mixed directory without mutation")
	DirAccess.remove_absolute(folder.path_join("not-a-page"))
	check(range_server.reset_range("all"),"reset during fall")
	var sites := []
	for frame in range_server.join_frames():
		sites.append(int(frame.stats.site))
		check(frame.stats.removed == 0 and frame.stats.hits == 0 and frame.stats.moving == 0,"pristine late join")
	sites.sort()
	check(sites == [0,1,2,3,4,5],"three houses and three five-storey buildings")
	check(soil.dig("c",row,-1.4,3).has("data"),"excavate before mid-air reset")
	var checked_air := false
	for tick in 200:
		await physics_frame
		var below := false
		var airborne := {}
		for group in range_server.houses[0].moving:
			var box: AABB = group.body.transform * AABB(-group.dims*0.5,group.dims)
			if box.position.y < -0.1:
				below = true
			elif box.position.y > 0.2:
				airborne[group.body] = group.body.transform
		if below and not airborne.is_empty():
			check(range_server.reset_range("voxels"),"fill during collapse")
			for body in airborne:
				check(body.transform == airborne[body],"unaffected flight")
			checked_air = true
			break
	check(checked_air,"mixed airborne and submerged sections")
	range_server.free()
	print("EARTH_RESET ", "FAIL" if failed else "PASS")
	quit(int(failed))
