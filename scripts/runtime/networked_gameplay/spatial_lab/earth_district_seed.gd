extends SceneTree

const District = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_district.gd")

func _initialize() -> void:
	var pages := {}
	for key in ["1-1", "2-1", "3-1"]:
		pages[key] = {}
		for n in 8:
			var page := str(n)
			var result := District.seed(key, page)
			if not result.get("success", false):
				print(result)
				quit(1)
				return
			var prefix: String = key + "/" + page
			var view := District.inspect_page(result.blob, prefix)
			if not view.get("success", false) or view.items.size() != 100 or view.buildings.size() != 10:
				print(view)
				quit(2)
				return
			pages[key][page] = result.blob
			if n == 0:
				var repair := District.repair(result.blob, prefix, "a", "operation/district/probe", 0)
				if not repair.get("success", false) or not District.inspect_page(repair.blob, prefix).get("success", false):
					print(repair.get("error", repair.get("reject", "DISTRICT_REPAIR")))
					quit(3)
					return
	var file := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	file.store_string(JSON.stringify(pages))
	file.close()
	quit()
