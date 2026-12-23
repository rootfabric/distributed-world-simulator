extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/blender_workbench.tscn")


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var scene := Scene.instantiate()
	root.add_child(scene)
	var m = scene.model
	var plate: Dictionary = m.graph.parts[m.names["Экран"]]
	print(scene.status, " kg=",m.total," glass=",plate.kg)
	var ok: bool = is_equal_approx(plate.kg,9.96) and m.bodies.size()==1 and m.names.size()==2
	ok = ok and m.graph.bonds.size()==1 and m.names.has("Ступица")
	var hit: Dictionary = m.pick(Vector3.UP*2,Vector3.DOWN)
	ok = ok and hit.get("id")==m.names["Экран"]
	m.strike(hit,3600)
	ok = ok and m.bodies.size()==2
	print("second model split=",m.bodies.size()," ok=",ok)
	scene.free()
	quit(0 if ok else 1)
