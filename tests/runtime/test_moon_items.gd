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
	for kind in ["item.pickup","item.drop","grip.throw","item.place","item.mount","item.detach","container.open"]:
		server.rejected = ""
		server._handle_item_command("peer","session",{"command_type":kind,"operation_id":"test","payload":{}})
		check(server.rejected == "MOON_WORLD_ITEM_UNAVAILABLE",kind)
	server._waiting_picks["peer"] = {"session":"session","actor":"a","epoch":1,"yaw":0.,
		"until":Time.get_ticks_msec()+580,"payload":{}}
	server._resume_picks()
	check(not server.swung and server._waiting_picks.is_empty(), "cancel delayed Earth strike")
	server._service = null
	server.free()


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
	print("MOON ITEM ISOLATION failures=",failures)
	quit(int(failures != 0))
