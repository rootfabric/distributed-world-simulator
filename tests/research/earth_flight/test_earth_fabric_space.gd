extends SceneTree

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const CRATE := "item/grip/crate/1"
const LAMP := "item/grip/lamp/1"
var failed := false
var server := Buildings.new()
var soil := Soil.new()


func check(value: bool, label: String) -> void:
	if not value:
		push_error(label)
		failed = true


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	root.add_child(server)
	server.setup(true)
	server.bind_terrain(soil)
	server.enable_objects()
	Buildings.Movement.earth_floor = soil
	var space = server.objects
	var crate := {"at":Transform3D(Basis.IDENTITY,Vector3(-5,0.9,-6.9)), "key":"crate","launch":1}
	var items := {CRATE:crate}
	space.reconcile(items)
	for frame in 320:
		await physics_frame
	var before: Dictionary = space.snapshot().objects[CRATE]
	print("thrown ",before)
	check(before.wall > 0 and before.ground > 0 and before.rest,"crate rests after wall impact")
	check(not space.line_clear(Vector3(-5,1,-6.5),Vector3(-5,1,-9),""),"solid wall blocks release")
	check(space.line_clear(Vector3(-5,1,-6.5),soil.item_poses[CRATE].origin,CRATE),"visible object selectable")
	var client := Soil.new()
	client.receive_objects(space.snapshot().objects)
	check(client.item_poses[CRATE].origin.distance_to(soil.item_poses[CRATE].origin)<0.001,"late join pose")
	var row := {"position":{"x":-5,"y":0,"z":-5.45},"orientation_yaw":0.0,"transport_session_id":"a"}
	check(soil.dig("a",row,-0.54,1).has("data"),"dig")
	for frame in 900:
		await physics_frame
	var after: Dictionary = space.snapshot().objects[CRATE]
	print("after ",after)
	check(after.debris>0 and after.mm!=before.mm and after.rest,"debris contacts in shared pit")
	print("mortar fractures ",server.houses[0].broken_joints)
	check(server.houses[0].broken_joints>0,"impact fractured a mortar joint")
	check(server.houses[0].phase==0 and server.houses[0].balanced(),"undercut stable")
	space.reconcile({})
	await physics_frame
	check(space.bodies.is_empty() and soil.item_poses.is_empty(),"no collision ghost after pickup")
	for frame in 600:
		await physics_frame
	check(server.houses[0].phase==0,"stack recomputed after pickup")
	var bottom := {"at":Transform3D(Basis.IDENTITY,Vector3(-5,0.16,-1.8)), "key":"crate","launch":0}
	var top := {"at":Transform3D(Basis.IDENTITY,Vector3(-5,0.45,-1.8)), "key":"lamp","launch":0}
	space.reconcile({CRATE:bottom,LAMP:top})
	for frame in 350:
		await physics_frame
	var supported: Dictionary = space.snapshot().objects[LAMP]
	check(supported.rest and supported.other>0 and supported.mm[1]>300,"lamp rests on box")
	space.reconcile({LAMP:top})
	for frame in 350:
		await physics_frame
	var dropped: Dictionary = space.snapshot().objects[LAMP]
	print("removed support ",supported.mm," -> ",dropped.mm)
	check(dropped.rest and dropped.ground>0 and dropped.mm[1]<60,"pickup removes support")
	# A single component can leave a sleeping pile without removing the
	# parent. Retain all other colliders while checking this support.
	var pile: StaticBody3D = server.houses[0].pile
	var slab := CollisionShape3D.new()
	slab.shape = BoxShape3D.new()
	slab.shape.size = Vector3(1,0.32,1)
	slab.position = pile.to_local(Vector3(-5,0.16,-1.8))
	pile.add_child(slab)
	space.reconcile({})
	space.reconcile({LAMP:top})
	for frame in 350:
		await physics_frame
	var on_slab: Dictionary = space.snapshot().objects[LAMP]
	check(on_slab.rest and on_slab.debris>0 and on_slab.mm[1]>310,"rest on compacted slab")
	slab.free()
	for frame in 350:
		await physics_frame
	dropped = space.snapshot().objects[LAMP]
	print("removed pile shape ",on_slab.mm," -> ",dropped.mm)
	check(dropped.rest and dropped.ground>0 and dropped.mm[1]<60,"wake after partial pile removal")
	var far := Vector3(12000000,0.6,1000)
	space.reconcile({LAMP:{"at":Transform3D(Basis.IDENTITY,far),"key":"lamp","launch":0}})
	for frame in 240:
		await physics_frame
	var far_pose: Vector3 = soil.item_poses[LAMP].origin
	print("far ",far_pose," ",space.snapshot().objects[LAMP])
	check(absf(far_pose.y)<0.15 and space.snapshot().objects[LAMP].ground>0,"remote surface collision")
	space.reconcile({CRATE:crate})
	var original: RigidBody3D = space.bodies[CRATE].body
	var loaded := crate.duplicate()
	loaded["extra_kg"] = 24.0
	var initial_force := original.constant_force
	space.reconcile({CRATE:loaded})
	check(space.bodies[CRATE].body == original and is_equal_approx(original.mass,28.0),"same body with cargo")
	check(original.constant_force.is_equal_approx(initial_force * 7.0),"loaded weight")
	space.reconcile({CRATE:crate})
	check(is_equal_approx(original.mass,4.0) and original.constant_force.is_equal_approx(initial_force),"unloaded")
	space.reconcile({})
	server.free()
	print("EARTH_FABRIC_SPACE ", "FAIL" if failed else "PASS")
	quit(int(failed))
