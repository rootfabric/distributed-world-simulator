extends SceneTree

const Graph = preload("res://scripts/runtime/networked_gameplay/m4/canonical_multiplayer_item_graph_service.gd")
const Runtime = preload("res://scripts/runtime/networked_gameplay/i2s/canonical_world_item_runtime.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const LAMP := "item/grip/lamp/1"
const CONTEXT := {
	"player_position": {"x": -5, "y": 0, "z": 0},
	"interaction_origin": {"x": -5, "y": 0.9, "z": 0},
	"view_direction": {"x": 0, "y": 0, "z": -1},
	"orientation_yaw": 0,
}

# Run a second M4 graph without the server terrain, like the outpost worker.
class Worker:
	var owner := Graph.new()

	func execute(actor, epoch, operation, kind, payload, context) -> Dictionary:
		var terrain = Movement.earth_floor
		Movement.earth_floor = null
		var result := owner.execute(actor, epoch, operation, kind, payload, context)
		Movement.earth_floor = terrain
		return result


var soil := Soil.new()
var failures := 0


func _check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _cut(y: float, z := -1.8, x := -5.0) -> void:
	var cell: Vector3 = (soil.map.point(x, y, z) * 1000).round()
	var dirty := {}
	soil.field.add_cut(cell, dirty)
	soil.revision += 1
	soil.rebuilt.emit(dirty)


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	OS.unset_environment("DWS_EARTH_TEST_START")
	Movement.earth_floor = soil
	var graph := Graph.new()
	var runtime := Runtime.new()
	var world := Node3D.new()
	_check(graph.setup("authority/test", 1, {"playable_sandbox": true, "grip_fixtures": true}).success, "graph")
	graph.ensure_player("a")
	var snapshot := graph.create_snapshot()
	_check(runtime.setup(world, "a", _check).success, "runtime")
	_check(runtime.accept_snapshot(snapshot).success, "snapshot")
	var target = runtime.get_presentation(LAMP)
	_check(runtime.refresh_spatial_projection().success, "initial projection")
	_check(is_equal_approx(target.position.y, 0.05), "lamp starts on surface")
	_cut(0)
	for frame in 4:
		target._process(0.05)
	runtime.refresh_spatial_projection()
	_check(target.position.y < 0.0 and target.terrain_status().falling, "pickup Area3D follows gravity")
	target._process(0.5)
	runtime.refresh_spatial_projection()
	_check(absf(target.position.y + 0.938) < 0.005 and not target.terrain_status().falling, "footprint contact")
	for depth in range(1, 7):
		_cut(-depth)
	target._process(2.0)
	runtime.refresh_spatial_projection()
	_check(target.position.y < -6.9, "repeated undercut")
	var payload := {"item_id": LAMP, "terrain_y": 0}
	var worker := Worker.new()
	worker.owner.setup("authority/test", 1)
	_check(worker.owner.restore_durable_state(graph.export_durable_state()).success, "worker graph")
	var worker_before := worker.owner.create_snapshot()
	_check(worker_before.checksum == snapshot.checksum, "worker restored the authority state")
	graph.spatial_executor = worker
	var denied := graph.execute("a", 1, "op/1", "item.pickup", payload, CONTEXT)
	_check(worker.owner.create_snapshot() == worker_before, "worker rejection preserves graph")
	graph.spatial_executor = null
	_check(denied.error_code == "ITEM_INTERACTION_OUT_OF_RANGE" and graph.create_snapshot() == snapshot, "no stale pickup")
	var underground := CONTEXT.duplicate(true)
	underground.player_position.y = -7.0
	underground.interaction_origin.y = -6.1
	underground.player_position.z = -1.4
	underground.interaction_origin.z = -1.4
	_check(graph.execute("a", 1, "op/2", "item.pickup", payload, underground).success, "reachable underground")
	var blocked := graph.execute("a", 1, "op/3", "grip.throw", payload, underground)
	_check(blocked.error_code == "ITEM_INTERACTION_OCCLUDED", "cannot throw through rock")
	graph.ensure_player("b")
	var give := underground.duplicate(true)
	give.recipient = "b"
	give.recipient_position = {"x":-5.0,"y":-7.0,"z":-3.85}
	_cut(-6.0, -3.85)
	var handoff := graph.execute("a", 1, "op/blocked", "grip.give",
		{"item_id":LAMP,"recipient":"b"},give)
	_check(handoff.error_code == "ITEM_INTERACTION_OCCLUDED","no transfer through a rock pillar")
	_cut(-6.0, -2.75)
	var dropped := graph.execute("a", 1, "op/4", "item.drop", payload, underground)
	_check(dropped.success, "lower floor placement")
	_check(runtime.accept_snapshot(graph.create_snapshot()).success, "drop snapshot")
	runtime.refresh_spatial_projection()
	_check(absf(target.position.y + 6.938) < 0.005, "canonical placement in tunnel")
	_check(graph.validate_durable_state(graph.export_durable_state()).success, "durable graph")
	_cut(0.0, -1.8, -4.0)
	_cut(0.0, -1.8, -6.0)
	for id in ["item/grip/crate/1", "item/grip/shovel/1"]:
		var prop = runtime.get_presentation(id)
		prop._process(1.0)
		runtime.refresh_spatial_projection()
		_check(prop.position.y < -0.6 and not prop.terrain_status().falling, id)
	_check(runtime.accept_snapshot(graph.create_snapshot()).success, "repeat snapshot")
	_check(runtime.get_presentation("item/grip/crate/1").position.y < -0.6, "no rebase pop")
	for depth in range(1, 38):
		_cut(-depth,-1.8,-6.0)
	var focuses := []
	graph.add_earth_item_focus(focuses)
	var deepest := 0.0
	for point: Vector3 in focuses:
		deepest = minf(deepest,point.y)
	_check(deepest < -37.0,"keep item shaft loaded across page boundaries")
	_check_sight()
	print("EARTH_GRIP height=", target.position.y, " failures=", failures)
	world.free()
	runtime.free()
	Movement.earth_floor = null
	quit(int(failures > 0))


func _check_sight() -> void:
	var graph := Graph.new()
	graph.setup("authority/sight",1,{"playable_sandbox":true,"grip_fixtures":true})
	graph.ensure_player("a")
	var ground := Soil.new()
	Movement.earth_floor = ground
	ground.rigid_items = true
	ground.item_line_clear = func(_a,_b,_id): return true
	var mount := {"item_id":"item/player/a/mount-bases"}
	var battery := {"item_id":"item/player/a/battery"}
	_check(graph.execute("a",1,"drop/battery","item.drop",battery,CONTEXT).success,"release battery")
	ground.item_poses[mount.item_id] = Transform3D(Basis.IDENTITY,Vector3(-5,0.09,-1.35))
	ground.item_poses[battery.item_id] = Transform3D(Basis.IDENTITY,Vector3(-5,0.9,-4.4))
	var worker := Worker.new()
	worker.owner.setup("authority/sight",1)
	_check(worker.owner.restore_durable_state(graph.export_durable_state()).success,"restore releases")
	graph.spatial_executor = worker
	ground.item_line_clear = func(_a,_b,_id): return false
	var hidden := graph.execute("a",1,"hidden","item.pickup",battery,CONTEXT)
	_check(hidden.error_code == "ITEM_INTERACTION_OCCLUDED","physical blocker at 4.4 m")
	graph.spatial_executor = null
	ground.item_line_clear = func(_a,_b,_id): return true
	_check(graph.execute("a",1,"drop/base","item.drop",mount,CONTEXT).success,"release mount")
	_check(worker.owner.restore_durable_state(graph.export_durable_state()).success,"restore after drop")
	graph.spatial_executor = worker
	var clear := graph.execute("a",1,"clear","item.pickup",battery,CONTEXT)
	_check(clear.success,"fallen base does not block old release position")
