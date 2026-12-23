extends SceneTree

const Bootstrap = preload("res://scripts/characters/runtime/production_avatar_bootstrap.gd")
const Host = preload("res://scripts/characters/avatar/player_avatar_host.gd")
const Local = preload("res://scripts/characters/runtime/earth_local_avatar_presenter.gd")
const Remote = preload("res://scripts/characters/runtime/earth_network_avatar_presenter.gd")
const EDGE := Vector3(0.65, -0.016, 0.0)
var failed := false


func _initialize() -> void:
	_test.call_deferred()


func check(valid: bool, label: String) -> void:
	if not valid and not failed:
		push_error(label)
		failed = true


func _test() -> void:
	var runtime: Dictionary = Bootstrap.create_runtime().details
	var local := Local.new()
	root.add_child(local)
	var host := Host.new()
	local.add_child(host)
	local._host = host
	check(host.setup(runtime.catalog, runtime.providers, "", true).success, "real avatar")
	var remote := Remote.new()
	var grip := {"grip": "shovel", "pitch": -1.1}
	local.swing_shovel(240)
	local.set_body_pose(grip)
	check(host._body_pose.get("shovel_ms", -1) >= 240, "local impact")
	check(not grip.has("shovel_ms") and not remote._shovel.apply(grip).has("shovel_ms"), "isolated pose")
	remote.swing_shovel()
	check(remote._shovel.apply(grip).has("shovel_ms"), "remote stroke")
	remote._shovel.apply({"grip": "crate"})
	check(not remote._shovel.apply(grip).has("shovel_ms"), "handoff cancels stroke")
	remote.free()
	local.swing_shovel(650)
	local.set_body_pose(grip)
	check(not host._body_pose.has("shovel_ms"), "finished")
	for i in 3:
		await process_frame

	var engine = host._active_presenter._engine
	check(engine.asset_mode == "QUATERNIUS_RETARGET", "Quaternius rig")
	var body = engine.body_pose
	for mode in ["idle", "walk", "run", "crouch_idle", "crouch_walk"]:
		engine._locomotion = mode.trim_prefix("crouch_")
		grip.crouch = mode.begins_with("crouch")
		host.set_body_pose(grip)
		engine._animation_player.advance(0.32)
		for i in 30:
			engine._process(0.016)
		var visual: Node3D = body._visuals.shovel
		check(visual.get_parent() == host.get_socket(&"hand_right"), "original shovel")
		var error := 0.0
		var clearance := INF
		var depth := INF
		for phase in 6:
			grip["steady_view"] = phase < 3
			host.set_first_person_mode(phase < 3)
			engine._animation_player.advance(0.11)
			var start := Transform3D.IDENTITY
			var foot := Vector3.ZERO
			var raised := 0.0
			for ms in range(0, 651, 10):
				grip.shovel_ms = ms
				host.set_body_pose(grip)
				engine._process(0.01)
				var palm: Transform3D = body.skeleton.get_bone_global_pose(body.bones.hand_r)
				var tool: Transform3D = body.skeleton.global_transform * palm * visual.transform
				var ankle: Vector3 = body.skeleton.to_global(body._joint("foot_l"))
				var edge := tool * EDGE
				error = maxf(error, maxf(body._contacts.r, body._contacts.l))
				check(visual.visible and body._finger_count == 10, "both grips")
				match ms:
					0:
						start = tool
						foot = ankle
					100:
						raised = edge.y
					240:
						check(raised - edge.y > 0.45, "stroke " + mode)
						check(ankle.distance_to(foot) < 0.005, "planted foot " + mode)
						depth = minf(depth, edge.y)
					650:
						check(start.is_equal_approx(tool), "recovery " + mode)
				# Test the line of sight against the handle and blade half-width.
				var eye: Vector3 = body.view_offset + Vector3(0, 1.75, 0.24)
				for pitch in [-0.56, -0.85, -1.15, -1.45]:
					var sight := Vector3(0, sin(pitch), cos(pitch))
					for x in [-0.63, -0.25, 0.0, 0.225, 0.4, 0.52, 0.65]:
						var distance := (tool * Vector3(x, 0, 0) - eye).cross(sight).length()
						clearance = minf(clearance, distance - (0.12 if x >= 0.4 else 0.02))
		print("%s wrist %.5f m, blade y %.3f m, clearance %.3f m" % [mode, error, depth, clearance])
		check(error < 0.015, "wrist target " + mode)
		check(clearance > 0.0, "clear reticle " + mode)
		check(absf(depth) < 0.12, "surface contact " + mode)
	print("EARTH_SHOVEL ", "FAIL" if failed else "PASS")
	quit(int(failed))
