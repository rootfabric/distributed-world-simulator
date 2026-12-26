extends SceneTree

const Graph = preload("res://scripts/runtime/networked_gameplay/m4/canonical_multiplayer_item_graph_service.gd")
const CRATE := "item/shared/crate/1"
var failures := 0


class ServerRig extends "res://scripts/runtime/networked_gameplay/m3/m3_dedicated_server_runtime.gd":
	var rejected := ""
	var swung := false

	func get_player(_id: String) -> Dictionary:
		return {"position":{"x":MoonSite.X}, "ownership_epoch":1, "orientation_yaw":0.}

	func _reject_uncommitted_command(_peer: String, _id: String, _kind: String, code: String) -> void:
		rejected = code

	func _pick_busy() -> bool:
		return false

	func _earth_strike(_peer: String, _session: String, _payload: Dictionary) -> void:
		swung = true


class ItemRig extends "res://scripts/app/earth_char1_avatar_app.gd":
	var eye := Camera3D.new()

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		set_process(false)
		set_physics_process(false)
		add_child(eye)
		earth_world = self
		earth_explorer = self
		_mvp_surface_anchor_direction = Vector3.UP
		_mvp_free_camera = true

	func get_camera() -> Camera3D:
		return eye

	func get_local_player_id() -> String:
		return "a"

	func get_surface_point(direction: Vector3) -> Vector3:
		return direction * 6371000.

	func get_render_origin() -> Vector3:
		return Vector3.UP * 6371000.


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAILED ",label)


func _initialize() -> void:
	call_deferred("run")


func check_server_transfer() -> void:
	var server := ServerRig.new()
	server._service = server
	server._peer_to_player["peer"] = "a"
	server._peer_to_session["peer"] = "session"
	server._moon_soil = true
	for kind in ["item.place","item.mount","item.detach","container.open"]:
		server.rejected = ""
		server._handle_item_command("peer","session",{"command_type":kind,"operation_id":"test","payload":{}})
		check(server.rejected == "MOON_WORLD_ITEM_UNAVAILABLE",kind)
	server._waiting_picks["peer"] = {"session":"session","actor":"a","epoch":1,"yaw":0.,
		"until":Time.get_ticks_msec()+580,"payload":{}}
	server._resume_picks()
	check(not server.swung and server._waiting_picks.is_empty(), "cancel delayed Earth strike")
	server._service = null
	server.free()


func check_release_wire() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 592
	var bad := 0
	for i in 2048:
		var q := Quaternion.from_euler(Vector3(rng.randf_range(-PI,PI),rng.randf_range(-PI,PI),rng.randf_range(-PI,PI)))
		var p := Vector3(rng.randf_range(-14e6,30e6),rng.randf_range(-100.,100.),rng.randf_range(-16e6,16e6))
		var dto := Graph.Support.release_dto(Transform3D(Basis(q),p))
		if Graph.Utils.canonical_json(JSON.parse_string(JSON.stringify(dto))) != Graph.Utils.canonical_json(dto) or Graph.Utils.json_round_trip(dto).value != dto:
			bad += 1
	check(bad==0,"stable release DTOs "+str(bad))


# Exercise committed release and pickup through M4 with the actual FABRIC space.
func check_body_items() -> void:
	const Move = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
	const Moon = Move.MoonSite
	const Space = preload("res://scripts/world/earth/earth_fabric_space.gd")
	const Ground = preload("res://scripts/world/earth/earth_terrain_collider.gd")
	const EarthMap = preload("res://scripts/world/earth/earth_voxel_map.gd")
	const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
	const ID := "item/player/a/shovel"
	OS.set_environment("DWS_EARTH_MVP","1")
	Move.earth_floor = Space.Soil.new()
	Move.moon_floor = preload("res://scripts/world/moon_range/terrain.gd").new()
	var chart := Moon.Chart.new()
	Move.moon_floor.map = chart
	Move.moon_floor.field.lunar_chart = chart
	var graph := Graph.new()
	check(graph.setup("authority/test",1,{"playable_sandbox":true,"grip_fixtures":true}).success,"M4 setup")
	graph.ensure_player("a")
	var operation := 0
	for lunar: bool in [false,true]:
		var soil = Move.moon_floor if lunar else Move.earth_floor
		var space := Space.new()
		var ground := Ground.new()
		root.add_child(ground)
		ground.setup()
		root.add_child(space)
		space.setup(soil,ground)
		var sites := [Vector2(-16.,-6.),Vector2(EarthMap.PARALLEL*PI,2.*EarthMap.LAT*EarthMap.SEA_R)]
		if lunar:
			sites = [Vector2(Moon.X-16.,-6.),Vector2(Moon.X+PI*chart.datum,0.)]
		for site: Vector2 in sites:
			var p := Vector3(site.x,0.,site.y)
			var yaw := -PI*.5
			var frame := Basis(Vector3.UP,yaw)
			var ctx := {"player_position":{"x":p.x,"y":0.,"z":p.z},
				"interaction_origin":{"x":p.x,"y":.9,"z":p.z},
				"view_direction":{"x":1.,"y":0.,"z":0.},"orientation_yaw":yaw}
			if lunar:
				check(Seam.range_distance(p.x,p.z)<-Seam.RANGE_MARGIN,"Moon stays on lunar authority")
			operation += 1
			var drop := graph.execute("a",1,"op/%d"%operation,"item.drop",{"item_id":ID},ctx)
			check(drop.success,"drop at "+str(site)+" "+str(drop.get("error_code","")))
			if not drop.success: continue
			const Outpost = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_outpost.gd")
			var mining := Outpost.Mining.new()
			var resolver := Outpost.Resolver.new()
			check(resolver.setup().success,"resolver")
			check(mining.setup("authority/test",1,graph,resolver).success,"mining")
			var state := Outpost.unpack(Outpost.pack(Outpost.capture(graph,mining,{},{})))
			var copy := Graph.new()
			var replica := Outpost.Mining.new()
			check(copy.setup("authority/test",1,{"playable_sandbox":true}).success,"copy setup")
			check(replica.setup("authority/test",1,copy,resolver).success,"mining copy")
			check(Outpost.restore(copy,replica,state),"outpost round trip")
			check(copy.create_snapshot().checksum == graph.create_snapshot().checksum,"live checksum")
			var durable: Dictionary = state.items
			var valid := graph.validate_durable_state(durable)
			check(valid.success, "outpost restore "+valid.error_code)
			var wire: Dictionary = JSON.parse_string(JSON.stringify(durable))
			var wire_valid := graph.validate_durable_state(wire)
			check(wire_valid.success,"wire restore "+wire_valid.error_code)
			var items := graph.earth_world_items(lunar)
			check(items.has(ID) and not graph.earth_world_items(not lunar).has(ID),"unique solver")
			if not items.has(ID): continue
			var start := p + Vector3.UP*.9
			var shift := Graph.Support.relative_target(start,items[ID].at.origin)
			check(shift.distance_to(-frame.z*Graph.SANDBOX_DROP_DISTANCE_M)<.0001,"tangent release")
			space.reconcile({ID:items[ID]})
			for i in 280:
				await physics_frame
			var row: Dictionary = space.snapshot().objects[ID]
			print("ITEM_BODY lunar=",lunar," site=",site," mm=",row.mm," ground=",row.ground," rest=",row.rest)
			check(row.ground>0 and absf(row.mm[1])<500,"physical support")
			if site == sites[0]:
				# Replay the 32 N, 102 E failure on level soil. The centre
				# is 29 mm below the analytic surface, one grip is exposed.
				var saved: Transform3D = soil.item_poses[ID]
				var tilted := saved
				tilted.origin.y = -.029
				tilted.basis = Basis(Vector3.FORWARD,.26)
				soil.item_poses[ID] = tilted
				var sight := graph._earth_grip_context("a","item.pickup",{"item_id":ID},ctx)
				check(not sight.terrain_blocked,"exposed grip on tilted shovel")
				tilted.origin.y = -.3
				soil.item_poses[ID] = tilted
				sight = graph._earth_grip_context("a","item.pickup",{"item_id":ID},ctx)
				check(sight.terrain_blocked,"buried shovel remains occluded")
				soil.item_poses[ID] = saved
			operation += 1
			var pickup := graph.execute("a",1,"op/%d"%operation,"item.pickup",{"item_id":ID},ctx)
			check(pickup.success,"pickup at "+str(site)+" "+str(pickup.get("error_code","")))
			space.reconcile({})
			check(space.bodies.is_empty() and soil.item_poses.is_empty(),"no ghost after pickup")
		space.free()
		ground.free()
	Move.earth_floor = null
	Move.moon_floor = null


func run() -> void:
	check_server_transfer()
	const Road = preload("res://scripts/research/vehicles/earth_road.gd")
	var parked := {"x":-5., "z":1.85}
	var alias_position := {"x":parked.x + TAU * Road.Map.PARALLEL, "z":parked.z}
	check(Road.distance(parked,parked) == 0., "Earth vehicle range")
	check(is_inf(Road.distance(alias_position,parked)), "no boarding from Moon")
	check(is_inf(Road.distance(parked,alias_position)), "Moon cannot block Earth exit")
	var graph := Graph.new()
	check(graph.setup("authority/v0-p1", 1, {"playable_sandbox":true}).success,"graph")
	graph.ensure_player("a")
	var rig := ItemRig.new()
	root.add_child(rig)
	rig._m4_item_graph_snapshot = graph.create_snapshot()
	check(rig._ensure_i2s_runtime(rig).success,"runtime")
	var items = rig._i2s_world_runtime
	var crate = items.get_presentation(CRATE)
	rig.eye.position = crate.position + Vector3.BACK * 1.5
	var ray := PhysicsRayQueryParameters3D.create(rig.eye.position,crate.position,rig.I2S_INTERACTION_COLLISION_LAYER)
	ray.collide_with_areas = true
	ray.collide_with_bodies = false
	for state in [[false,false,false],[false,true,true],[true,false,false],[true,true,false],[true,false,false],[false,false,false]]:
		rig._m3_local_planar_position.x = rig.MoonSite.X if state[0] else 0.
		rig._mvp_spectator_enabled = state[1]
		rig._camera_moon = state[2]
		rig._update_i2s_projection()
		await physics_frame
		await physics_frame
		var visible := not bool(state[2] if state[1] else state[0])
		var usable := visible and not bool(state[1])
		check(crate.is_visible_in_tree() == visible,"visibility "+str(state))
		var hit := rig.get_world_3d().direct_space_state.intersect_ray(ray)
		check(hit.is_empty() != visible,"physics "+str(state))
		var target = rig._resolve_i2s_focus_target()
		check((target != null) == usable,"focus "+str(state))
		if usable:
			rig._set_i2s_focus_target(target)
		else:
			check(not rig._command_i2s_player_interact([]).success,"interaction "+str(state))
		check(rig._i2s_prompt_label.visible == usable,"prompt "+str(state))
		check(items.get_presentation(CRATE) == crate,"stable identity")
	rig.free()
	check_release_wire()
	await check_body_items()
	print("MOON ITEM ISOLATION failures=",failures)
	quit(int(failures != 0))
