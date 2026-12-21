extends SceneTree

const Bootstrap = preload("res://scripts/characters/runtime/production_avatar_bootstrap.gd")
const Host = preload("res://scripts/characters/avatar/player_avatar_host.gd")
const Pickaxe = preload("res://scripts/world/earth/earth_pickaxe.gd")
var failed := false


func _initialize() -> void:
	_test.call_deferred()


func check(valid: bool, label: String) -> void:
	if not valid:
		push_error(label)
		failed = true


func _test() -> void:
	var presenter := Node3D.new()
	root.add_child(presenter)
	var runtime: Dictionary = Bootstrap.create_runtime().details
	var host := Host.new()
	host.name = "PlayerAvatarHost"
	presenter.add_child(host)
	check(host.setup(runtime.catalog, runtime.providers, "", true).success, "real avatar")
	for i in 12:
		await process_frame
	var hand := host.get_socket(&"hand_right")
	var rig := hand.get_parent() as Skeleton3D
	var eye := Camera3D.new()
	host.add_child(eye)
	eye.position = Vector3(0.0, 1.75, 0.24)
	eye.rotation.y = PI
	eye.near = 0.18
	var pick := Pickaxe.new()
	eye.add_child(pick)
	pick.setup(true, presenter)
	for pitch in [0.0, -0.65, -1.45, 0.65, 1.45]:
		eye.rotation.x = pitch
		pick.swing()
		pick._process(0.065)
		var raised := pick.transform * Pickaxe.TIP
		pick._process(0.085)
		var impact := pick.transform * Pickaxe.TIP
		check(raised.y > 0.08, "backswing")
		check(impact.z < -eye.near and Vector2(impact.x, impact.y).length() < 0.001, "aim")
		pick._process(0.43)
		check(pick.position.x > 0.20 and pick.position.y < 0.0, "ready on right")
	pick.visible = false
	for node_name in ["PlayerAvatarHost", "RemoteAvatarHost"]:
		host.name = node_name
		presenter.rotation.y += 0.8
		var external := Pickaxe.new()
		presenter.add_child(external)
		external.setup(false)
		var resting := external.global_transform * Pickaxe.TIP
		external.swing()
		external._process(0.065)
		var raised := external.global_transform * Pickaxe.TIP
		external._process(0.085)
		var impact := external.global_transform * Pickaxe.TIP
		var wrist := rig.to_global(rig.get_bone_global_pose(rig.find_bone("hand_r")).origin)
		check(absf(wrist.distance_to(external.global_position) - 0.105) < 0.002, "right hand")
		check(raised.y - impact.y > 0.30, "visible stroke")
		external._process(0.43)
		check(resting.distance_to(external.global_transform * Pickaxe.TIP) < 0.001, "recovery")
		external.free()
	print("EARTH_PICKAXE ", "FAIL" if failed else "PASS")
	quit(int(failed))
