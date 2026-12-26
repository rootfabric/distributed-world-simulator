extends SceneTree
const Items = preload("res://scripts/runtime/networked_gameplay/m4/earth_regional_items.gd")
const Export = preload("res://scripts/world/earth/earth_fragment_export.gd")
const Row = preload("res://scripts/world/earth/earth_tower_row.gd")
const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
var failures := 0

class CargoGraph:
	var world := {}
	func earth_world_items() -> Dictionary:
		return world


class Observer:
	const RealtimeChannelPolicy = preload("res://scripts/network/realtime/realtime_channel_policy.gd")
	var _peer_to_player := {"peer":"b"}
	var _service
	var client
	var eye := Vector3.ZERO
	var pose_packets := 0
	var reliable_poses := 0
	func get_player(_actor):
		return {"position":eye}
	func _send_on_channel(_peer,kind,packet,_channel,_delivery):
		if not packet.poses.is_empty():
			pose_packets += 1
			if _delivery=="RELIABLE_ORDERED":
				reliable_poses += 1
		client._loose_frame("B",packet)
		return kind=="EARTH_LOOSE"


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


class ViewWire extends "res://scripts/world/earth/earth_building_channel.gd":
	func poll() -> void:
		pass

	func deliver(receiver) -> Dictionary:
		var payload: PackedByteArray = _queue.pop_front()
		_bytes -= payload.size()
		var view: Dictionary = bytes_to_var(payload.slice(4))
		receiver._dispatch(view)
		return view


func _check_timber() -> void:
	const Regions = preload("res://scripts/world/earth/earth_regions.gd")
	var a := Regions.new()
	var b := Regions.new()
	a.role = "A"
	b.role = "B"
	b.ready = true
	var pipe := ViewWire.new()
	b.wire = pipe
	a.host = {"_earth_soil":Items.Space.Soil.new()}
	b.host = {"_earth_soil":Items.Space.Soil.new(),"_kart_server":null}
	var previous = Regions.Move.earth_floor
	Regions.Move.earth_floor = a.host._earth_soil
	var from := Vector3(4.95,0,-152)
	var to := Vector3(5.05,0,-152)
	var box := AABB(Vector3(5,0,-153),Vector3(1,2,2))
	b.host._earth_soil.timber_obstacles = [box]
	b.after_tick(1)
	pipe.deliver(a)
	check(Regions.Move.slide_items(from,to).x==5.,"A respects timber projected by B")
	b.waiting = 0
	b.due = 0
	b.after_tick(2)
	check(not pipe.deliver(a).has("timber") and Regions.Move.slide_items(from,to).x==5.,
		"unchanged timber stays on A without retransmission")
	b.host._earth_soil.timber_obstacles = []
	b.waiting = 0
	b.due = 0
	b.after_tick(3)
	pipe.deliver(a)
	check(Regions.Move.slide_items(from,to)==to,"removed timber no longer blocks A")
	Regions.Move.earth_floor = previous


func _check_profiles() -> void:
	const Terrain = preload("res://scripts/world/earth/earth_regional_terrain.gd")
	var path := ProjectSettings.globalize_path("res://artifacts/region-surface-%d-%d" % [OS.get_process_id(),Time.get_ticks_usec()])
	var a := Terrain.new()
	var b := Terrain.new()
	check(a.start(path,"A","base 0"),"open exterior store")
	check(a.store.append(Vector3(300000,0,0)),"exterior cut outside pad")
	check(b.start(path,"B","base 0"),"open range store")
	check(b.store.projection.root==a.store.root and b.outside_count==1,"exterior projection")
	for key in ["rock 871","base 0","rock 871"]:
		check(b.switch_surface(key)=="","profile switch")
		for packet in b.join_frames():
			check(a.receive(packet),"A receives profile")
		check(a.map.relief.key==key and a.store.root==b.store.projection.root,"same active profile")
		check(a.store.root!=b.store.root and a.store.revision==b.outside_count,"separate stores")
		check(b.revision==(1 if key=="base 0" else 0),"restore profile revisions")
	_check_profile_barrier(a,b)
	check(a.store.append(Vector3.ZERO),"edit protected pad on A")
	var restored := Terrain.new()
	check(restored.start(path,"B","base 0"),"restart B")
	check(restored.switch_surface("rock 871")=="PAD_EDITED","reject edited A destination")
	check(restored.map.relief.key=="base 0","failed switch retains profile")


func _check_profile_barrier(outside,inside) -> void:
	const Regions = preload("res://scripts/world/earth/earth_regions.gd")
	var a := Regions.new()
	var b := Regions.new()
	a.role = "A"
	b.role = "B"
	b.ready = true
	var updates := ViewWire.new()
	var replies := ViewWire.new()
	a.wire = replies
	b.wire = updates
	a.host = {"_earth_soil":outside}
	b.host = {"_earth_soil":inside,"_kart_server":null}
	b.after_tick(1)
	updates.deliver(a)
	replies.deliver(b)
	check(b.surface_confirmed(),"matching region profile")
	b.due = 0
	b.after_tick(2)
	check(inside.switch_surface("base 0")=="","switch with view in flight")
	b.refresh_ground()
	check(not b.surface_confirmed(),"queued profile holds reset")
	for tick in [3,4]:
		updates.deliver(a)
		replies.deliver(b)
		check(not b.surface_confirmed(),"old view and begin cannot unlock reset")
		b.due = 0
		b.after_tick(tick)
	updates.deliver(a)
	replies.deliver(b)
	check(b.surface_confirmed() and outside.store.revision==1,"end confirms correct store")
	a._dispatch({"op":"terrain_reset","surface":"rock 871"})
	check(a.wire.failed and outside.store.revision==1,"wrong profile cannot rotate store")
	# Leave the caller on the same profile.
	check(inside.switch_surface("rock 871")=="","restore rock profile")
	for packet in inside.join_frames():
		check(outside.receive(packet),"restore A profile")


func run() -> void:
	_check_profiles()
	_check_timber()
	var b = make("B")
	var a = make("A")
	var item := {"key":"lamp","at":Transform3D(Basis.IDENTITY,Vector3(18,4,19)),"launch":1}
	b.space.reconcile({"lamp":item})
	var lamp: RigidBody3D = b.space.bodies.lamp.body
	var cargo := CargoGraph.new()
	b.regions.graph = {"graph":cargo}
	cargo.world = {"lamp":item.duplicate()}
	cargo.world.lamp["extra_kg"] = 8.0
	b.graph_changed({"lamp":true}, true, {})
	b.space.reconcile(cargo.world)
	check(is_equal_approx(lamp.mass,8.38),"regional mass after release update")
	lamp.position.z = 20.3
	lamp.linear_velocity = Vector3(1,2,8)
	lamp.angular_velocity = Vector3(1,3,5)
	b.space._physics_process(.016)
	var take: Dictionary = b.regions.wire.messages.pop_front()
	check(lamp.freeze and b.stats().owned==0,"source retired")
	a.accept(take)
	a.accept(take)
	var other: RigidBody3D = a.space.bodies.lamp.body
	check(is_equal_approx(other.mass,8.38),"regional mass after handoff")
	check(a.received==1 and not other.freeze and other.transform==lamp.transform,"one active lease")
	check(other.linear_velocity==Vector3(1,2,8) and other.angular_velocity==Vector3(1,3,5),"motion preserved")
	a.regions.graph = {"graph":cargo}
	cargo.world = {"lamp":item}
	a.graph_changed({"lamp":true}, true, {})
	check(is_equal_approx(other.mass,0.38),"unload on A")
	other.position.z = 19.95
	a.space._physics_process(.016)
	check(a.sent==0,"hysteresis")
	var old_view: Dictionary = a.poses()
	other.position.z = 19.6
	a.space._physics_process(.016)
	var back: Dictionary = a.regions.wire.messages.pop_front()
	b.accept(back)
	check(is_equal_approx(lamp.mass,0.38),"unloaded mass restored on B")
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
	var stale := PackedByteArray()
	stale.resize(view.Blocks.STRIDE)
	view.Blocks.encode_pose(stale,0,1,0,Transform3D.IDENTITY)
	client._loose_frame("B",{"generation":1,"seq":12,"count":1,"page":0,"pages":1,
		"poses":Marshalls.raw_to_base64(stale)})
	check(view.poses.is_empty(),"late reliable bootstrap cannot undo clear")
	var first_page := PackedByteArray()
	first_page.resize(view.Blocks.STRIDE*20)
	for i in 20:
		view.Blocks.encode_pose(first_page,i,i,0,Transform3D(Basis.IDENTITY,Vector3(i,-.345,20)))
	var last_page := first_page.slice(0,view.Blocks.STRIDE)
	view.Blocks.encode_pose(last_page,0,20,0,Transform3D(Basis(Vector3.UP,.43),Vector3(-4,2,3)))
	client._loose_frame("A",{"generation":3,"seq":1,"page":0,"pages":2,"count":21,"poses":Marshalls.raw_to_base64(first_page)})
	view._process(.016)
	check(view.multimesh.visible_instance_count==20,"a missing datagram must not hide the other cubes")
	client._loose_frame("A",{"generation":3,"seq":2,"page":1,"pages":2,"count":21,"poses":Marshalls.raw_to_base64(last_page)})
	client._loose_frame("A",{"generation":3,"seq":1,"page":1,"pages":2,"count":21,"poses":Marshalls.raw_to_base64(last_page)})
	view._process(.016)
	check(view.multimesh.visible_instance_count==21 and view.poses.get(20,{}).get("serial")==2 and
		not view.poses.get(0,{}).has("retired"),"no retirement on partial refresh or rewind by late page")
	client._loose_frame("A",{"generation":3,"seq":2,"page":0,"pages":2,"count":21,"poses":Marshalls.raw_to_base64(first_page)})
	check(view.poses.size()==21 and view.poses[20].at.origin==Vector3(-4,2,3) and
		view.poses[20].at.basis.z.distance_to(Basis(Vector3.UP,.43).z)<.001,"out of order pages reassemble")
	view.free()
	client.free()
	_check_batches()
	b.loose.request(b,{"position":{"x":18,"y":8,"z":10},"orientation_yaw":PI},"throw")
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
	a.loose.request(a,{"position":{"x":18,"y":8,"z":28},"orientation_yaw":0},"throw")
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


func _check_batches() -> void:
	var ground := Items.Ground.new()
	root.add_child(ground)
	ground.setup(true)
	var key := Vector3i(8,-1,3)
	var tile := {"cuts":[Vector3.ZERO],"indices":[],"vertices":[]}
	check(not ground._flat.disabled and ground._shapes[Vector2i(1,0)].disabled,"continuous floor across x=15.875")
	ground.rebuild({key:tile},{key:tile})
	check(ground._flat.disabled and not ground._shapes[Vector2i(1,0)].disabled,"keep excavations open")
	var strip: CollisionShape3D = ground._shapes[Vector2i(-4,1)]
	check(not strip.disabled and strip.shape.size.x==ground._flat.shape.size.x,"distant excavation leaves continuous support")
	ground.rebuild({key:{}},{})
	check(not ground._flat.disabled,"restore continuous floor")
	ground.free()
	var b = make("B")
	var a = make("A")
	var o := Observer.new()
	o._service = o
	o.client = preload("res://scripts/runtime/networked_gameplay/m3/m3_graphical_client_runtime.gd").new()
	var view := preload("res://scripts/world/earth/earth_loose_view.gd").new()
	root.add_child(view)
	o.client.loose_frame.connect(view.receive)
	check(b.loose.request(b,{"position":Vector3(0,0,53)},"drop")=="OUT_OF_RANGE" and
		b.loose.bodies.is_empty() and b.loose.next_batch==0,"explain out of range without allocating a batch")
	var row := {"position":Vector3(0,5,4),"orientation_yaw":0.0}
	b.loose.request(b,row,"drop")
	var first = b.loose.bodies[0].body
	row.position.x = 10.0
	b.loose.request(b,row,"throw",0.4)
	check(b.loose.bodies.size()==384 and b.loose.bodies[0].body==first,"keep earlier bodies")
	var launch: Vector3 = b.loose.bodies[192].body.linear_velocity
	check(launch.is_equal_approx(Vector3(0,sin(.4),-cos(.4))*16.),"pitch determines velocity")
	while not b.regions.wire.messages.is_empty():
		a.accept(b.regions.wire.messages.pop_front())
	a.loose.request(a,{"position":Vector3(0,0,25),"orientation_yaw":PI/2},"throw",-.3)
	b.accept(a.regions.wire.messages.pop_front())
	check(a.loose.bodies.has(384) and a.loose.bodies[384].body.linear_velocity.y<0 and
			a.loose.bodies[384].body.linear_velocity.x<0,"operator migration and downward throw")
	b.regions.host = o
	b.loose._publish(b)
	view._process(.016)
	check(view.poses.size()==384 and view.multimesh.visible_instance_count==384,"both batches drawn")
	check(o.reliable_poses==20,"first appearance of both batches is reliable")
	for prior in b.loose.views.peer.groups.values():
		prior.due = 0
	b.loose._publish(b)
	check(o.reliable_poses==20 and o.pose_packets==40,"continuous motion stays on the snapshot channel")
	# One group remains close while the other is culled. No centroid culling.
	for id in b.loose.bodies:
		b.loose.bodies[id].body.position.x = 100. if id>=192 else 0.
	b.loose._publish(b)
	check(o.client.loose_stats.B.shown==192,"per-block cutoff")
	for pose in view.poses.values():
		pose.ms -= 250
	view._process(.016)
	check(view.pending.is_empty() and view.slots.size()==192,"no repeated writes for stationary projections")
	for i in view.slots.size():
		check(view.poses[view.slots[i]].slot==i,"stable dense rendering slots")
	o.eye = Vector3(-60,0,0)
	b.loose._publish(b)
	check(o.client.loose_stats.B.shown==20,"far budget")
	o.eye.x = -100.
	o.pose_packets = 0
	b.loose._publish(b)
	for pose in view.poses.values():
		pose.ms -= 250
	view._process(.016)
	check(o.pose_packets==0 and view.multimesh.visible_instance_count==0,"no poses or rendering at 100 m")
	o.eye.x = 50.
	b.loose._publish(b)
	view._process(.016)
	check(view.multimesh.visible_instance_count==384,"all blocks visible on return")
	a.loose.request(a,row,"clear")
	b.accept(a.regions.wire.messages.pop_front())
	b.loose._publish(b)
	check(a.loose.bodies.is_empty() and b.loose.bodies.is_empty() and view.poses.is_empty(),"clear all batches on both servers")
	b.loose.accept(b,"loose",{"generation":0,"rows":[{"id":1,"epoch":2}]})
	check(b.loose.bodies.is_empty(),"late handoff after clear")
	# A large stationary set must get through the per-update packet budget.
	for batch in 10:
		row.position.x = batch*4.
		b.loose.request(b,row,"drop")
		b.loose._publish(b)
	view._process(.016)
	check(view.multimesh.visible_instance_count==1920 and b.loose.bodies.size()==1920,"ten batches")
	b.loose.request(b,row,"clear")
	b.loose._publish(b)
	check(view.multimesh.visible_instance_count==0 and b.loose.bodies.is_empty(),"clear ten batches")
	view.free()
	o.client.free()
	o._service = null
	a.close()
	b.close()
