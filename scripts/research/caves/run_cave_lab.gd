extends SceneTree
## Standalone main-loop runner for the cave stand (works in headless tests and
## graphical capture runs without touching project autoloads).

const Scene = preload("res://scenes/research/caves/cave_lab.tscn")

func _initialize() -> void:
	call_deferred("_boot")

func _boot() -> void:
	print("CAVE_RUNNER boot user_args=", OS.get_cmdline_user_args())
	var s = Scene.instantiate()
	root.add_child(s)
	print("CAVE_RUNNER scene added")
