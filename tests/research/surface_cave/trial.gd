extends SceneTree
const Lab = preload("res://scripts/research/surface_cave/expedition.gd")
const Field = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
var lab := Lab.new()
var failures := 0
var checks := 0


func _initialize() -> void:
	call_deferred("_run")


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAILED ", label)


func ray(a: Vector3, b: Vector3) -> Dictionary:
	return lab.get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(a, b, 1))


func solid_count() -> int:
	var count := 0
	var field := lab.terrain.field
	for q in field.changes:
		count += int(field.changes[q] < 0) - int(field.original(q) < 0)
	return count


func _run() -> void:
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	if not lab.active:
		quit(1)
		return
	var field := lab.terrain.field
	var repeat := Field.new()
	check(repeat.generate() and repeat.values == field.values, "stable seed")
	check(repeat.generate(1) and repeat.values != field.values, "variant")
	check(repeat.generate(0, false) and repeat.cave_samples == 0, "uncarved control")
	var opened := 0
	for i in field.values.size():
		if field.values[i] >= 0.0 and repeat.values[i] < 0.0:
			opened += 1
	check(opened == field.cave_samples, "voxel difference from solid hillside")
	check(field.cave_samples > 1000 and field.stock == 0, "generated cavity has no reward")
	var hall := Vector3(0, 0, -7)
	var ground := ray(hall, hall + Vector3.DOWN * 8)
	var roof := ray(hall, hall + Vector3.UP * 12)
	var hill := ray(hall + Vector3.UP * 13, hall)
	check(not ground.is_empty() and not roof.is_empty() and not hill.is_empty(), "floor and roof exist")
	if failures:
		quit(1)
		return
	check(hill.position.y > roof.position.y + 0.5, "solid overburden")
	check(roof.position.y - ground.position.y > 2.5, "walkable headroom")
	check(ray(Vector3(0, 1.4, 9), Vector3(0, 0.1, -7)).is_empty(), "no entrance cap")
	print("HALL floor=", ground.position.y, " ceiling=", roof.position.y, " surface=", hill.position.y)
	for frame in 70:
		await physics_frame
		lab.walk(Vector2.ZERO, 1.0 / 60)
	check(lab.player.is_on_floor(), "settled at start")
	for frame in 315:
		await physics_frame
		lab.walk(Vector2.UP, 1.0 / 60)
	print("IN ", lab.player.position)
	check(lab.player.position.z < -6.5 and lab.player.is_on_floor(), "enter chamber")
	for frame in 265:
		await physics_frame
		lab.walk(Vector2.DOWN, 1.0 / 60)
	print("OUT ", lab.player.position)
	check(lab.player.position.z > 8 and lab.player.position.z < 12 and lab.player.is_on_floor(), "exit chamber")
	var initial := solid_count()
	lab.eye.rotation.x = -0.74
	var first := lab.aim()
	check(not first.is_empty(), "aim at path")
	check(lab.use_tool(true).has("error") and field.revision == 0, "empty stock")
	var dug := lab.use_tool(false)
	await physics_frame
	await physics_frame
	var depth := lab.aim()
	check(dug.get("changed", 0) > 0 and dug.get("tiles", []).size() > 1, "dig tile seam")
	check(field.stock == initial - solid_count() and field.stock > 0, "debit field")
	check(not depth.is_empty() and depth.position.y < first.position.y - 0.12, "collision recedes")
	var stored := field.stock
	var saved := field.changes.duplicate()
	var player_hit := lab.player.position - Vector3.UP * 0.02
	check(field.edit(player_hit, Vector3.UP, lab.player.position, true).has("error"), "self burial rejected")
	check(field.edit(hall, Vector3.UP, lab.player.position, false).has("error"), "range rejected")
	var outside := field.edit(Vector3(Field.HALF_WIDTH - 0.6, 0, 0), Vector3.UP,
		Vector3(Field.HALF_WIDTH - 2, 0, 0), false)
	check(outside.get("error") == "Граница участка", "border rejected")
	check(saved == field.changes and stored == field.stock and field.revision == 1, "rejected edits atomic")
	var filled := lab.use_tool(true)
	await physics_frame
	await physics_frame
	var raised := lab.aim()
	check(filled.get("changed", 0) > 0 and field.stock < stored, "fill from stock")
	check(field.stock >= 0 and field.stock + solid_count() == initial, "discrete conservation")
	check(not raised.is_empty() and raised.position.y > depth.position.y + 0.08, "collision returns")
	print("PATH y=", first.position.y, " -> ", depth.position.y, " -> ", raised.position.y,
		" dug=", stored, " put=", filled.get("changed"), " stock=", field.stock)
	check(lab.terrain.field.revision == 2, "two edits")
	lab.player.position = Vector3(0, -1.7, -9)
	lab.player.velocity = Vector3.ZERO
	lab.eye.rotation.x = 0.0
	for frame in 30:
		await physics_frame
		lab.walk(Vector2.ZERO, 1.0 / 60)
	var wall := lab.aim()
	var wall_cut := lab.use_tool(false)
	await physics_frame
	await physics_frame
	var deeper := lab.aim()
	check(wall_cut.get("changed", 0) > 0 and not deeper.is_empty() and
		deeper.position.z < wall.position.z - 0.4, "dig wall inside")
	var wall_fill := lab.use_tool(true)
	await physics_frame
	await physics_frame
	var closer := lab.aim()
	check(wall_fill.get("changed", 0) > 0 and not closer.is_empty() and
		closer.position.z > deeper.position.z + 0.1, "fill wall inside")
	check(solid_count() + field.stock == initial and field.stock >= 0, "final balance")
	print("WALL z=", wall.position.z, " -> ", deeper.position.z, " -> ", closer.position.z,
		" stock=", field.stock)
	if failures == 0:
		print("SURFACE_CAVE_PASS checks=", checks)
	quit(1 if failures else 0)
