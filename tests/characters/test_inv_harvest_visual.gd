extends "res://tests/characters/test_avatar_grip_graph.gd"

const World = preload("res://scripts/runtime/networked_gameplay/i2s/canonical_world_item_runtime.gd")
const Pack = preload("res://scripts/ui/inventory/networked/earth_pack_shell.gd")
const Harvest = preload("res://scripts/world/earth/earth_harvest.gd")
const OAK := "item/harvest/wood/oak"
const IRON := "item/harvest/mineral/iron-ore"
var pack := Pack.new()


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	_run.call_deferred()


func _dispatch(kind: String, payload: Dictionary, _op := "") -> Dictionary:
	var answer := _act("a", kind, payload)
	pack.accept_snapshot(graph.create_snapshot())
	return answer


func _run() -> void:
	_check(graph.setup("authority/pack", 1, {"playable_sandbox":true, "grip_fixtures":true}).success, "setup")
	graph.ensure_player("a")
	root.add_child(pack)
	pack.add_child(pack.board)
	pack._actor = "a"
	pack.dispatch = _dispatch
	pack.accept_snapshot(graph.create_snapshot())
	pack.set_inventory_visible(true)
	var initial: Dictionary = pack.board.totals()
	var delta := {OAK:4000, IRON:3}
	_check(Harvest.apply_receipt(graph, "a", {"source":"test","op":"initial","delta":delta}), "grant")
	pack.accept_snapshot(graph.create_snapshot())
	var details: Dictionary = pack.command(["status"]).details
	_check(details.batches.size() == 2 and details.harvest.size() == 2, "two batches")
	_check(is_equal_approx(details.totals.kg - initial.kg, 195.1875), "mass including oak and iron")
	_check(is_equal_approx(details.totals.litres - initial.litres, 50.875), "total litres")
	var oak := ""
	var iron := ""
	for row in details.batches:
		if row.definition_id == OAK:
			oak = str(row.slot)
		else:
			iron = str(row.slot)
	await process_frame
	_check(pack.command(["split","player",oak,"1000"]).success, "split")
	var split_slot := ""
	for row in pack.command(["status"]).details.batches:
		if row.quantity == 1000:
			split_slot = str(row.slot)
	_check(pack.command(["move","player",split_slot,"player",oak]).success,"drag to stack")
	_check(pack.command(["drop","player",oak,"500"]).success, "drop wood")
	_check(pack.command(["drop","player",iron,"2"]).success, "drop ore")
	var dropped := 0
	for item in pack.command(["status"]).details.harvest:
		if item.location.kind != "WORLD":
			continue
		var target := Target.new()
		_check(target.setup(self,item).success, "create I2S target")
		_check(target._mesh_instance.mesh != null and target._collision_shape.shape != null, "mesh and selector")
		_check(target.canonical_quantity == (500 if item.definition_id == OAK else 2), "world amount")
		target.free()
		dropped += 1
	_check(dropped == 2, "both dropped")
	var id: String = pack.board.slot("player", int(oak) - 1).item_id
	_dispatch("inventory.move_slot", {"source":"player","from_index":int(oak) - 1,"item_id":id,
		"target":"player","to_index":35,"expected":""})
	_check(pack.board.bag.size() == 64 and pack.board.bag[35].item_id == id, "sparse page")
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_WHEEL_DOWN
	button.pressed = true
	pack.board._gui_input(button)
	var position := pack.board.rect_for(pack.board.bag[35]).get_center()
	_check(pack.board.page == 1 and pack.board._at(position).item_id == id, "hit test on page two")
	_check(not pack.command(["drop","player","36","4000"]).success, "oversized amount")
	pack.board.split_requested.connect(pack.split_item)
	pack.board.partial_drop_requested.connect(pack.drop_item)
	button.position = position
	button.button_index = MOUSE_BUTTON_RIGHT
	button.shift_pressed = true
	pack.board._gui_input(button)
	_check(pack.board.bag[35].quantity == 1750, "shift-right on second page")
	var half := InputEventKey.new()
	half.keycode = KEY_G
	half.pressed = true
	half.shift_pressed = true
	pack.board._input(half)
	_check(pack.board.bag[35].quantity == 875, "shift-G on second page")
	_dispatch("item.pickup", {"item_id":CRATE})
	var unloaded: Dictionary = pack.command(["status"]).details
	_check(unloaded.crates.size() == 1, "one carried crate")
	if unloaded.crates.size() == 1:
		var crate: Dictionary = unloaded.crates[0]
		var args: Array[String] = ["crate", crate.area, str(crate.slot)]
		_check(pack.command(args).success and pack.board.external.size() == 12, "open portable crate")
		_check(pack.command(["move","player","36","external","1"]).success, "pack oak")
		var loaded: Dictionary = pack.command(["status"]).details
		_check(is_equal_approx(loaded.crates[0].cargo_kg, 0.65625), "875 ml oak cargo")
		_check(is_equal_approx(loaded.crates[0].kg, 4.65625), "loaded crate")
		_check(is_equal_approx(loaded.totals.kg, unloaded.totals.kg), "no double counting")
		_check(is_equal_approx(unloaded.totals.litres - loaded.totals.litres, 0.875), "outer volume")
		_check(pack.command(args).success and pack.is_inventory_visible() and pack.board.external.is_empty(), "close crate only")
		pack.board.crate_requested.connect(pack.toggle_crate)
		button.button_index = MOUSE_BUTTON_LEFT
		button.double_click = true
		button.shift_pressed = false
		button.position = pack.board.rect_for(pack.board.slot(crate.area, crate.slot - 1)).get_center()
		pack.board._gui_input(button)
		_check(pack.board.chest_id == "container/cargo/" + CRATE, "double-click reopens crate")
		_check(pack.command(["move","external","1","player","36"]).success, "unload")
		_check(pack.command(["status"]).details.crates[0].kg == 4.0, "dry mass restored")
		_check(pack.command(["move","player","36","external","1"]).success, "reload")
		_check(pack.command(["drop",crate.area,str(crate.slot)]).success, "drop loaded crate")
		var world := World.new()
		root.add_child(world)
		_check(world.setup(world,"a",_dispatch).success, "I2S setup")
		_check(world.accept_snapshot(graph.create_snapshot()).success, "I2S cargo snapshot")
		var crate_target = world.get_presentation(CRATE)
		_check(crate_target.get_interaction_descriptor(null).type == "world_item", "portable crate remains a pickup")
		_check(world.interact_world_item(CRATE).success, "pickup loaded crate")
		_check(is_equal_approx(pack.command(["status"]).details.crates[0].kg, 4.65625), "cargo survived pickup")
		world.free()
	pack.free()
	print("INV_HARVEST_VISUAL failures=", failures)
	quit(int(failures > 0))
