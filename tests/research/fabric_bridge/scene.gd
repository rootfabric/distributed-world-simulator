extends SceneTree
const Lab = preload("res://scenes/research/fabric_bridge/bridge.tscn")


func _initialize() -> void:
	call_deferred("_exercise")


func _exercise() -> void:
	var scene := Lab.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	if not scene.warning.is_empty() or not scene.frame.get("supported", false):
		quit(1)
		return
	scene.game.command("cargo", 0)
	for i in 180:
		if not scene.game.step([1, 0]).success:
			quit(1)
			return
	await physics_frame
	await process_frame
	await process_frame
	if scene.game.view().supported or scene.game.view().revision < 2:
		quit(1)
		return
	print("TRUSS_SCENE_PASS")
	quit(0)
