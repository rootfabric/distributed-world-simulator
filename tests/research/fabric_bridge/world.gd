extends SceneTree
const World = preload("res://scripts/research/fabric_bridge/world.gd")


func _initialize() -> void:
	quit(1)
	var game = World.new()
	if not game.start().success:
		return
	for i in 180:
		if not game.step([1,0]).success:
			return
	if not game.command("cut", 0).success or not game.view().supported:
		return
	print("single peak ", game.view().peak, " x ", game.players[0].x)
	for i in 240:
		if not game.step([0,-1]).success:
			return
	var fallen := game.view()
	print("after second ", fallen.revision, " ", fallen.players, " ", fallen.events)
	if fallen.supported or fallen.players[0].y >= 0 or fallen.players[1].y >= 0:
		return
	var restored = World.new()
	if not restored.start(bytes_to_var(var_to_bytes(game.save()))).success:
		return
	if restored.view().checksum != fallen.checksum or restored.view().supported:
		return
	for index in 2:
		if not restored.command("bank", index).success:
			return
	if not restored.command("upgrade", 1).success:
		return
	for i in 180:
		if not restored.step([1,-1]).success:
			return
	if not restored.view().supported or restored.view().revision != 3:
		return
	for i in 2:
		if not restored.command("transfer", 0).success:
			return
	for i in 180:
		if not restored.step([1,-1]).success:
			return
	print("after repair ", restored.view().revision, " ", restored.players)
	if restored.players[0].x < 16 or restored.players[1].x > 0 or restored.view().epoch != 3:
		return
	print("TRUSS_WORLD_PASS")
	quit(0)
