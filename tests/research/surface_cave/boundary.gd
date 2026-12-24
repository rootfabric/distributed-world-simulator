extends "res://tests/research/surface_cave/seams.gd"
## Aim the player's real tool across the old limit, including four-way joins.
func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		printerr("FAILED ", label)


func ground(p: Vector3) -> Dictionary:
	return lab.get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(p + Vector3.UP * 10, p + Vector3.DOWN * 9, 1))


func aim_at(p: Vector3) -> void:
	var delta := p - lab.eye.global_position
	lab.player.rotation.y = atan2(-delta.x, -delta.z)
	lab.eye.rotation.x = atan2(delta.y, Vector2(delta.x, delta.z).length())


func balance() -> int:
	var total := lab.terrain.field.stock
	var field := lab.terrain.field
	for q in field.changes:
		total += int(field.changes[q] < 0) - int(field.original(q) < 0)
	return total


func _run() -> void:
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	check(lab.active, "ready")
	var initial := balance()
	var original := lab.terrain.proxies.size()
	check(original > 0 and lab.terrain.resident.size() == 64, "initial patch count")
	lab.player.position = Vector3(13.5, 1, 10)
	for i in 100:
		await physics_frame
		lab.walk(Vector2.RIGHT, 1.0 / 60)
	print("walk=", lab.player.position)
	check(lab.player.is_on_floor() and lab.player.position.x > 19, "walk across x=16")
	lab.terrain.follow(Vector3.ZERO)
	await physics_frame
	for p in [Vector3(16,0,9), Vector3(-16,0,9), Vector3(8,0,16), Vector3(8,0,-16),
			Vector3(16,0,16), Vector3(-16,0,16), Vector3(16,0,-16), Vector3(-16,0,-16)]:
		var outward: Vector3 = Vector3(p.x if absf(p.x) == 16 else 0, 0,
			p.z if absf(p.z) == 16 else 0).normalized()
		var before := ground(p)
		var beyond := ground(p + outward * 0.2)
		if before.is_empty() or beyond.is_empty():
			check(false, "missing floor " + str(p))
			continue
		var stand := ground(p + outward * 1.85)
		if stand.is_empty():
			check(false, "no standing surface " + str(p))
			continue
		lab.player.position = stand.position
		aim_at(before.position)
		var dug := lab.use_tool(false)
		await physics_frame
		await physics_frame
		var depth := ground(p)
		if depth.is_empty() or not dug.has("changed"):
			check(false, "cut " + str(p) + str(dug))
			continue
		var profile := {}
		for side in [-0.2, 0.2]:
			var cut := ground(p + outward * side)
			if not cut.is_empty():
				profile[side] = cut.position.y
			check(not cut.is_empty() and cut.position.y < before.position.y - 0.15, "both sides " + str(p))
		if p == Vector3(16, 0, 16):
			audit("open corner")
		aim_at(depth.position)
		var fill := lab.use_tool(true)
		await physics_frame
		await physics_frame
		var raised := ground(p)
		for side in profile:
			var refilled := ground(p + outward * side)
			check(not refilled.is_empty() and refilled.position.y > profile[side] + 0.05,
				"refill both sides " + str(p))
		print("boundary ", p, " y=", before.position.y, " -> ", depth.position.y, " -> ",
			raised.get("position"), " cut=", dug.changed, " fill=", fill.get("changed", 0))
		check(fill.has("changed") and not raised.is_empty() and raised.position.y > depth.position.y + 0.1,
			"refill " + str(p))
	check(lab.terrain.proxies.size() < original and balance() == initial, "promotion preserves balance")
	# Place material on untouched low-detail ground, then dig through the new join.
	var mound := Vector3(24, 0, -4)
	var level := ground(mound)
	var previous := lab.terrain.proxies.size()
	var right := ground(mound + Vector3.RIGHT * 2.6)
	var left := ground(mound + Vector3.LEFT * 1.9)
	if right.is_empty() or left.is_empty() or level.is_empty():
		printerr("FAILED outer floor")
		quit(1)
		return
	lab.player.position = right.position
	aim_at(level.position)
	var deposited := lab.use_tool(true)
	await physics_frame
	await physics_frame
	var top := ground(mound)
	if top.is_empty():
		printerr("FAILED missing mound")
		quit(1)
		return
	print("mound ", level.position, " -> ", top.position, " promoted=", previous - lab.terrain.proxies.size())
	check(deposited.has("changed") and lab.terrain.proxies.size() == previous - 2 and
		top.position.y > level.position.y + 0.1, "deposit across two untouched columns")
	lab.player.position = left.position
	aim_at(top.position)
	var mined := lab.use_tool(false)
	check(mined.has("changed"), "excavate mound")
	await physics_frame
	await physics_frame
	var cleared := ground(mound)
	check(not cleared.is_empty() and cleared.position.y < top.position.y - 0.1, "no stale mound")
	check(balance() == initial and lab.terrain.field.stock >= 0, "final balance")
	print("proxies ", original, " -> ", lab.terrain.proxies.size(), " stock=", lab.terrain.field.stock)
	audit("after boundary edits")
	if not failed:
		print("CAVE_BOUNDARY_PASS")
	quit(1 if failed else 0)
