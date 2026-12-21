extends SceneTree
## Additional acceptance probe after the mirrored repair finding.
const World = preload("res://scripts/research/fabric_bridge/world.gd")


func _initialize() -> void:
	quit(1)
	for i in 2:
		var scene = World.new()
		var direction := [1,0] if i == 0 else [0,-1]
		if not scene.start().success or not scene.command("cargo", i).success:
			return
		for step in 180:
			if not scene.step(direction).success:
				return
		if scene.players[i].y >= 0 or scene.view().supported:
			return
		var checkpoint := scene.save()
		var resumed = World.new()
		if not resumed.start(bytes_to_var(var_to_bytes(checkpoint))).success:
			return
		for action in ["cargo", "upgrade", "bank"]:
			if not resumed.command(action, i).success:
				return
		for step in 360:
			if not resumed.step(direction).success or not resumed.view().supported:
				return
		var x: float = resumed.players[i].x
		if absf(x - (17.0 if i == 0 else -1.0)) > 1e-6 or resumed.players[i].y != 0:
			return
		print("side=", i, " x=", x, " y=", resumed.players[i].y, " revision=", resumed.last_revision)
	print("TRUSS_REWALK_PASS")
	quit(0)
