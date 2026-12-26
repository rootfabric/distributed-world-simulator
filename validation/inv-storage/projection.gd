extends "res://tests/characters/test_inv_harvest_visual.gd"

func _run() -> void:
	graph.setup("authority/storage",1,{"playable_sandbox":true,"grip_fixtures":true})
	graph.ensure_player("a")
	for n in 256:
		var id := "item/batch/perf/" + str(n)
		graph._items[id] = {"item_id":id,"definition_id":OAK,"quantity":123,"mounted":false,
			"location":{"kind":"INVENTORY","player_id":"a","slot_index":n+3}}
		graph._add_to_inventory("a",id)
	var snapshot := graph.create_snapshot()
	var versions := []
	if OS.get_environment("DWS_INV_COMPARE") == "1":
		versions.append(load("res://artifacts/inv_previous.gd").PackProjection.new())
	versions.append(Pack.PackProjection.new())
	for p in versions:
		assert(p.accept_snapshot(snapshot).success)
		var times := []
		for j in 21:
			var before := Time.get_ticks_usec()
			var view: Dictionary = p.build_screen("a")
			assert(view.success and view.player.cells.size() >= 256)
			if j > 0:
				times.append(Time.get_ticks_usec()-before)
		times.sort()
		print("projection 256 + starter, median_us=",times[10], " p95_us=",times[18])
	pack.board.free()
	pack.free()
	quit()
