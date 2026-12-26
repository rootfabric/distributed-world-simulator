extends SceneTree
const Logging = preload("res://scripts/world/earth/earth_logging.gd")


func _initialize() -> void:
	quit(1)
	OS.set_environment("DWS_PLANET_SURFACE","1")
	var cell := Vector2i(4,-12)
	for version in ["legacy","transitional","current"]:
		var legacy: bool = version == "legacy"
		var book := Logging.new()
		var folder := "user://range-tree-" + str(Time.get_ticks_usec())
		assert(book.open(folder))
		var groups := {}
		cell = Vector2i(4,-12)
		if version == "transitional":
			for x in range(360,374):
				var candidate := Vector2i(x,0)
				var before := {}
				var after := {}
				book.builder._cluster(candidate,Logging.Grove.SIMPLE,before,false,true)
				book.builder._cluster(candidate,Logging.Grove.SIMPLE,after)
				if not before.is_empty() and after.is_empty():
					cell = candidate
					break
			assert(cell.x >= 360)
		book.builder._cluster(cell,Logging.Grove.SIMPLE,groups,legacy,true)
		var tree: Dictionary = groups[Logging.Grove.STAND][0]
		book._saved_range[cell] = tree
		book.timber[cell] = Logging.Timber.new(tree)
		book.timber[cell].graph.bonds[0].damage = 0.25
		book.save()
		if version != "current":
			var reader := FileAccess.open(book.filename,FileAccess.READ)
			var state: Dictionary = reader.get_var(false)
			reader.close()
			state.trees[cell].erase("range_tree")
			var writer := FileAccess.open(book.filename,FileAccess.WRITE)
			writer.store_var(state,false)
			writer.close()
		var restored := Logging.new()
		assert(restored.open(folder))
		assert(restored.tree_at(cell).pose.is_equal_approx(tree.pose))
		assert(restored.timber[cell].graph.bonds[0].damage == 0.25)
		DirAccess.remove_absolute(book.filename)
		DirAccess.remove_absolute(folder)
		restored.free()
		book.free()
	print("RANGE_TREE_SAVE_PASS")
	quit(0)
