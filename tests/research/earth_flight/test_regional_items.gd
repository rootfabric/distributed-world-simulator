extends SceneTree
const Items = preload("res://scripts/runtime/networked_gameplay/m4/earth_regional_items.gd")
const Export = preload("res://scripts/world/earth/earth_fragment_export.gd")
const Row = preload("res://scripts/world/earth/earth_tower_row.gd")
const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
var failures := 0

class Queue:
	var failed := false
	var messages := []
	func send(packet: Dictionary) -> void:
		messages.append(bytes_to_var(var_to_bytes(packet)))


func check(ok: bool,label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ",label)


func _initialize() -> void:
	call_deferred("run")


func make(role: String):
	var space := Items.Space.new()
	var scene := SubViewport.new()
	scene.own_world_3d = true
	root.add_child(scene)
	scene.add_child(space)
	var ground := Items.Ground.new()
	scene.add_child(ground)
	ground.setup()
	space.setup(Items.Space.Soil.new(),ground)
	space.set_physics_process(false)
	var item := Items.new()
	var link := {"host":{"_service":Seam,"_peer_to_player":{}},"role":role,"generations":{},"ready":true,"wire":Queue.new()}
	item.setup(link,space)
	return item


func run() -> void:
	var b = make("B")
	var a = make("A")
	var item := {"key":"lamp","at":Transform3D(Basis.IDENTITY,Vector3(18,4,19)),"launch":1}
	b.space.reconcile({"lamp":item})
	var lamp: RigidBody3D = b.space.bodies.lamp.body
	lamp.position.z = 20.3
	lamp.linear_velocity = Vector3(1,2,8)
	lamp.angular_velocity = Vector3(1,3,5)
	b.space._physics_process(.016)
	var take: Dictionary = b.regions.wire.messages.pop_front()
	check(lamp.freeze and b.stats().owned==0,"source retired")
	a.accept(take)
	a.accept(take)
	var other: RigidBody3D = a.space.bodies.lamp.body
	check(a.received==1 and not other.freeze and other.transform==lamp.transform,"one active lease")
	check(other.linear_velocity==Vector3(1,2,8) and other.angular_velocity==Vector3(1,3,5),"motion preserved")
	other.position.z = 19.95
	a.space._physics_process(.016)
	check(a.sent==0,"hysteresis")
	var old_view: Dictionary = a.poses()
	other.position.z = 19.6
	a.space._physics_process(.016)
	var back: Dictionary = a.regions.wire.messages.pop_front()
	b.accept(back)
	b.project(old_view)
	check(not lamp.freeze and is_equal_approx(lamp.position.z,19.6) and a.space.bodies.is_empty(),"return without stale rollback")
	lamp.position.z = 21.5
	b.space._physics_process(.016)
	var next: Dictionary = b.regions.wire.messages.pop_front()
	a.accept(next)
	b.space.reconcile({})
	a.accept(b.regions.wire.messages.pop_front())
	a.accept(next)
	b.accept(back)
	check(a.space.bodies.is_empty() and b.space.bodies.is_empty(),"revoke and stale take")
	var tower := Row.Tower.new(1,"stone")
	root.add_child(tower)
	tower.setup({})
	tower.sample_box("stone",Vector3(.5,.25,.8),Vector3(4,7,20.5),false)
	var part: RigidBody3D = tower.debris.active[0].body
	part.linear_velocity = Vector3(0,-3,7)
	var kg := part.mass
	var exporter := Export.new()
	var scene := {"towers":{"models":[tower],"dirty":{}},"houses":[]}
	var rows := exporter.collect(scene)
	check(rows.size()==1 and tower.debris.active.is_empty() and tower._watch.is_empty(),"retire real tower body and monitor")
	b.export_fragments(rows,false)
	var msg: Dictionary = b.regions.wire.messages.pop_front()
	a.accept(msg)
	a.accept(msg)
	var fragment: RigidBody3D = a.fragments.bodies[1].body
	check(fragment.mass==kg and fragment.linear_velocity==Vector3(0,-3,7) and fragment.position.z==20.5,"tower mass and motion on A")
	fragment.position.z = 19.
	a.fragments.step(a,[])
	b.accept(a.regions.wire.messages.pop_front())
	check(a.fragments.bodies.is_empty() and b.fragments.bodies.size()==1,"fragment returns")
	b.export_fragments([],true)
	a.accept(b.regions.wire.messages.pop_front())
	a.accept(msg)
	check(b.fragments.bodies.is_empty() and a.fragments.bodies.is_empty(),"reset fences old fragment")
	var range_row := Row.new()
	var floor_body := Items.Ground.new()
	root.add_child(floor_body)
	floor_body.setup()
	floor_body.set_meta("ground",true)
	tower.sample_box("stone",Vector3.ONE*.1,Vector3(15,.052,3),false)
	tower.sample_box("stone",Vector3.ONE*.1,Vector3(15,5,3),false)
	tower.debris.frames = 400
	for i in 22:
		tower.frames = 600+i*6
		for g in tower.debris.active:
			g.body.angular_velocity = Vector3.RIGHT*(-2. if i%2 else 2.)
		range_row._settle_supported(tower)
	check(tower.debris.parked.size()==1 and tower.debris.active.size()==1 and
		tower.debris.active[0].body.position.y==5.,"only supported oscillation may settle")
	range_row.free()
	tower.free()
	floor_body.free()
	var home := preload("res://scripts/world/earth/earth_fabric_house.gd").new()
	root.add_child(home)
	home.setup(preload("res://scripts/world/earth/earth_building_plan.gd").new(0),false)
	home.hp[0] = 0
	home._spawn([0],Transform3D(Basis.IDENTITY,Vector3(5.,5.,22.)),Vector3.BACK*3)
	var small := exporter.collect({"houses":[home],"_dirty":{},"towers":{"models":[]}})
	check(small.size()==1 and home.moving.is_empty() and home.taken.has(0) and home.snapshot().poses.is_empty(),"export detached brick")
	home.free()
	var client := preload("res://scripts/runtime/networked_gameplay/m3/m3_graphical_client_runtime.gd").new()
	var samples := []
	client.regional_replica_updated.connect(func(s): samples.append([s.authority_epoch,s.server_tick]))
	var tick := {"authority_epoch":1,"server_tick":5400}
	client._region_view(tick,false)
	client.exterior = true
	client.owner_epoch = 1
	client._region_view(tick,false)
	client._region_view({"authority_epoch":1,"server_tick":43},true)
	client.exterior = false
	client.owner_epoch = 2
	client._region_view(tick,false)
	check(samples==[[1,5400],[2,43],[3,5400]] and tick.authority_epoch==1,"presentation clock isolates sessions")
	var view := preload("res://scripts/world/earth/earth_loose_view.gd").new()
	root.add_child(view)
	client.loose_frame.connect(view.receive)
	for i in 3:
		var values := PackedByteArray()
		values.resize(view.Blocks.STRIDE)
		view.Blocks.encode_pose(values,0,1,1 if i==1 else 0,Transform3D(Basis.IDENTITY,Vector3(0,0,20)))
		client._loose_frame("A" if i==1 else "B",{"generation":1,"seq":i+1,"count":1,
			"page":0,"pages":1,"poses":Marshalls.raw_to_base64(values)})
	check(view.poses.size()==1 and view.poses[1].role=="A","late source does not duplicate or rewind")
	client._loose_frame("B",{"generation":2,"seq":4,"count":0,"page":0,"pages":1,"poses":""})
	check(view.poses.is_empty(),"clear projection")
	var first_page := PackedByteArray()
	first_page.resize(view.Blocks.STRIDE*20)
	for i in 20:
		view.Blocks.encode_pose(first_page,i,i,0,Transform3D(Basis.IDENTITY,Vector3(i,-.345,20)))
	var last_page := first_page.slice(0,view.Blocks.STRIDE)
	view.Blocks.encode_pose(last_page,0,20,0,Transform3D(Basis(Vector3.UP,.43),Vector3(-4,2,3)))
	client._loose_frame("A",{"generation":3,"seq":1,"page":0,"pages":2,"count":21,"poses":Marshalls.raw_to_base64(first_page)})
	check(view.poses.is_empty(),"partial frame hidden")
	client._loose_frame("A",{"generation":3,"seq":2,"page":1,"pages":2,"count":21,"poses":Marshalls.raw_to_base64(last_page)})
	client._loose_frame("A",{"generation":3,"seq":1,"page":1,"pages":2,"count":21,"poses":Marshalls.raw_to_base64(last_page)})
	check(view.poses.is_empty(),"late page ignored")
	client._loose_frame("A",{"generation":3,"seq":2,"page":0,"pages":2,"count":21,"poses":Marshalls.raw_to_base64(first_page)})
	check(view.poses.size()==21 and view.poses[20].at.origin==Vector3(-4,2,3) and
		view.poses[20].at.basis.z.distance_to(Basis(Vector3.UP,.43).z)<.001,"out of order pages reassemble")
	view.free()
	client.free()
	b.loose.request(b,{"position":{"x":18,"y":0,"z":10},"orientation_yaw":PI},"throw")
	var first: Dictionary = b.regions.wire.messages.pop_front()
	a.accept(first)
	for i in 70:
		await physics_frame
		b.loose.step(b,[])
		while not b.regions.wire.messages.is_empty():
			var batch: Dictionary = b.regions.wire.messages.pop_front()
			a.accept(batch)
			a.accept(batch)
		a.loose.step(a,[])
		check(b.loose.bodies.size()+a.loose.bodies.size()==192,"block conservation")
	check(a.loose.received==192 and b.loose.sent==192 and b.loose.bodies.is_empty(),"192 individual migrations")
	check(a.loose.bodies[0].body.linear_velocity.y < -5.,"local gravity")
	b.loose.request(b,{"position":Vector3.ZERO,"orientation_yaw":0},"clear")
	a.accept(b.regions.wire.messages.pop_front())
	check(a.loose.bodies.is_empty(),"explicit clear")
	a.regions.generations["a"] = 1
	a.loose.request(a,{"position":{"x":18,"y":0,"z":28},"orientation_yaw":0},"throw")
	b.accept(a.regions.wire.messages.pop_front())
	for i in 45:
		await physics_frame
		a.loose.step(a,[])
		while not a.regions.wire.messages.is_empty():
			b.accept(a.regions.wire.messages.pop_front())
		b.loose.step(b,[])
	check(b.loose.bodies.size()==192 and a.loose.bodies.is_empty(),"A to B")
	b.loose.clear()
	a.close()
	b.close()
	print("REGIONAL_ITEMS failures=",failures)
	quit(int(failures>0))
