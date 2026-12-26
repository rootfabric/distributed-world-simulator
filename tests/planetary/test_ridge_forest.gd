extends SceneTree
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Plants = preload("res://scripts/world/planetary/generation/planting.gd")


func _initialize() -> void:
	var body := Layers.create(Layers.earth_overlay("drain 20260726"))
	var level := Plants.level(body)
	var cell := Layers.Generator.address(Layers.Generator.direction(46.64609951335,7.98639524957),level)
	var heights := []
	for kind in ["spruce","pine","birch","oak"]:
		print(kind," ",load(body.forest.models[kind].mesh).get_aabb())
	for x in range(-3,4):
		for y in range(-3,4):
			for tree in Plants.page(body,cell+Vector3i(0,x,y)):
				if tree.mode == "trunk":
					heights.append(tree.size.y)
	heights.sort()
	print("RIDGE trees=",heights.size()," p10=",heights[heights.size()/10]," median=",heights[heights.size()/2]," p90=",heights[heights.size()*9/10])
	# Original profile produced 206 stems with a median of 11.57 m.
	var median: float = heights[heights.size()/2]
	if heights.size() < 400 or median < 18 or median > 25 or heights.back() > 32:
		push_error("Ridge canopy distribution outside target")
		quit(1)
		return
	print("RIDGE_FOREST_PASS")
	quit()
