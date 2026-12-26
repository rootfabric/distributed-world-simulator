extends "res://tests/characters/test_inv_harvest_visual.gd"

const INDUSTRIAL := "container/earth/station/4"
var near := CONTEXT.duplicate(true)
var board = pack.board


func _dispatch(kind: String, payload: Dictionary, _op := "") -> Dictionary:
	var answer := _act("a",kind,payload,"",near)
	pack.accept_snapshot(graph.create_snapshot())
	return answer


func _click(point: Vector2, button := MOUSE_BUTTON_LEFT, ctrl := false) -> void:
	var e := InputEventMouseButton.new()
	e.position = point
	e.button_index = button
	e.ctrl_pressed = ctrl
	e.pressed = true
	board._gui_input(e)
	e.pressed = false
	board._gui_input(e)


func _key(code: int) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	board._input(e)


func _run() -> void:
	near.interaction_origin.x = 2.45
	near.player_position.x = 2.45
	_check(graph.setup("authority/storage",1,{"playable_sandbox":true,"grip_fixtures":true,"station_fixtures":true}).success,"setup")
	graph.ensure_player("a")
	graph.regional_receipts = true
	_check(graph._containers["container/earth/station/1"].capacity == 24, "normal chest")
	_check(graph._containers[INDUSTRIAL].capacity == 48, "industrial capacity")
	graph._containers[INDUSTRIAL].capacity = 6
	_check(graph.validate_durable_state(graph.export_durable_state()).success, "old capacity accepted")
	root.add_child(pack)
	pack.add_child(board)
	pack._actor = "a"
	pack.dispatch = _dispatch
	board.split_requested.connect(pack.split_item)
	board.move_requested.connect(pack.move_item)
	board.organize_requested.connect(pack.organize)
	board.quick_requested.connect(pack._queue_quick)
	board.portion_requested.connect(pack.place_portion)
	board.partial_drop_requested.connect(pack.drop_item)
	board.drop_requested.connect(pack.drop_item)
	_check(Harvest.apply_receipt(graph,"a",{"source":"test","op":"stock","delta":{OAK:40000,IRON:20}}),"grant")
	_dispatch("container.open",{"container_id":INDUSTRIAL})
	pack.set_inventory_visible(true)
	_check(board.external.size() == 48,"open upgrades old chest")
	var keys: Array = graph._inventories.a.hotbar.duplicate()
	var oak := ""
	for item in pack.command(["status"]).details.batches:
		if item.definition_id == OAK:
			oak = str(item.slot)
	for index in [0,1]:
		var starter: Vector2 = board.rect_for(board.bag[index]).get_center()
		var free: Vector2 = board.rect_for(board.bag[18]).get_center()
		var spare: Vector2 = board.rect_for(board.bag[19]).get_center()
		_click(starter,MOUSE_BUTTON_RIGHT)
		_check(board.transfer.remaining_quantity == 2 and board.bag[index].quantity == 3,"3 -> 2 carried + 1 reserved")
		_click(free,MOUSE_BUTTON_RIGHT)
		_check(board.transfer.remaining_quantity == 1 and board.bag[18].quantity == 1,"place one")
		_click(spare)
		_check(board.cursor.is_empty() and board.bag[19].quantity == 1 and board.bag[index].quantity == 1,"place remaining")
		for dest in [free,spare]:
			_click(dest)
			_click(starter)
		_check(board.bag[index].quantity == 3,"restore three starter units")
		_click(starter,MOUSE_BUTTON_RIGHT)
		_key(KEY_ESCAPE)
		_check(board.cursor.is_empty() and board.bag[index].quantity == 3,"cancel returns selection")
	var src: Vector2 = board.rect_for(board.bag[int(oak)-1]).get_center()
	var other: Vector2 = board.rect_for(board.external[0]).get_center()
	var drag := InputEventMouseButton.new()
	drag.button_index = MOUSE_BUTTON_RIGHT
	drag.pressed = true
	drag.position = src
	board._gui_input(drag)
	var motion := InputEventMouseMotion.new()
	motion.position = other
	board._gui_input(motion)
	drag.position = other
	drag.pressed = false
	board._gui_input(drag)
	_check(board.external[0].quantity == 20000, "right drag half")
	_click(src)
	_click(other,MOUSE_BUTTON_RIGHT)
	_check(board.external[0].quantity == 20001 and board.cursor.quantity == 19999, "place one into a matching stack")
	_click(board.rect_for(board.bag[20]).get_center(),MOUSE_BUTTON_RIGHT)
	_check(board.bag[20].quantity == 1 and board.cursor.quantity == 19998,"place one in bag")
	_key(KEY_ESCAPE)
	_check(pack.command(["move","player","21","player",oak]).success,"return one")
	_check(pack.command(["move","external","1","player",oak]).success,"return half")
	_check(pack.command(["move","player",oak,"external","48"]).success,"slot 48")
	_check(board._visible_box().size() == 48 and board._visible_bag().size() == 32,"both grids visible")
	for cell in board._visible_box() + board._visible_bag():
		var rect: Rect2 = board.rect_for(cell)
		_check(board.WIDE.encloses(rect) and board._at(rect.get_center()) == cell,"visible hit target")
	var corner: Vector2 = board.rect_for(board.external[47]).get_center()
	_check(board._at(corner).quantity == 40000, "slot 48 without scrolling")
	_click(corner,MOUSE_BUTTON_RIGHT,true)
	_check(not board._split.is_empty(),"exact popup")
	for k in [KEY_1,KEY_2,KEY_3]:
		_key(k)
	_key(KEY_ENTER)
	_check(board.external[0].quantity == 123 and board.external[47].quantity == 39877,"split in crate")
	_check(pack.command(["move","external","1","external","48"]).success,"stack within chest")
	_check(board.external[47].quantity == 40000,"preserved")
	_check(pack.command(["split","external","48","500"]).success,"split")
	_check(pack.command(["move","external","1","player",oak]).success,"take part")
	_check(pack.command(["move","player",oak,"external","48"]).success,"stack into chest")
	_check(pack.command(["split","external","48","500"]).success,"split again")
	_click(board.SORT_BOX.get_center())
	_check(board.external[0].quantity == 39500 and board.external[1].quantity == 500,"sort keeps quantities")
	_click(board.MERGE_BOX.get_center())
	_check(board._stored == 1,"merge single command")
	_check(pack.command(["move","external","1","player",oak]).success,"take all")
	_check(pack.command(["split","player",oak,"120"]).success,"bag split")
	_click(board.WIDE_SORT.get_center())
	_click(board.WIDE_MERGE.get_center())
	_check(graph._inventories.a.hotbar == keys, "preserve hotbar")
	_check(pack.command(["status"]).details.batches.size() == 2,"only matching materials merged")
	var items: Array = pack.command(["status"]).details.batches
	var first: Dictionary = items[0]
	var second: Dictionary = items[1]
	pack._pending = "test/busy"
	for row in [first,second]:
		board._quick(board.slot(row.area,row.slot-1))
	_check(pack._quick_queue.size()==2,"queue during confirmation")
	pack.completed({"operation_id":"test/busy","status":"SUCCEEDED"})
	pack._flush_quick()
	pack._flush_quick()
	_check(board._stored==2 and pack._quick_queue.is_empty(),"resolve separate slots after confirmation")
	# Another player adds ten units to the last unit while a click is in flight.
	var oak_slot := 0 if board.external[0].definition_id == OAK else 1
	_check(pack.command(["split","external",str(oak_slot+1),"1"]).success,"create singleton")
	var single: Dictionary = board.external[2]
	graph.ensure_player("b")
	_act("b","container.open",{"container_id":INDUSTRIAL},"",near)
	_check(Harvest.apply_receipt(graph,"b",{"source":"test","op":"peer","delta":{OAK:1}}),"peer stock")
	var peer_id := "item/batch/peer/0"
	_act("b","inventory.move_slot",{"container_id":INDUSTRIAL,"source":"player","target":"external",
		"from_index":graph._items[peer_id].location.slot_index,"to_index":2,"item_id":peer_id,
		"expected":single.item_id},"",near)
	_check(single.quantity == 1 and graph._items[single.item_id].quantity == 2,"old view")
	# A single snapshot may contain both a deposit and a withdrawal.
	pack.dispatch = func(_kind, _payload): return {"success":true,"pending":true,"operation_id":"concurrent"}
	_check(pack.place_portion(single,board.bag[21],1).success,"preview withdrawal")
	pack.completed({"operation_id":"concurrent","status":"SUCCEEDED"})
	pack.dispatch = _dispatch
	_dispatch("inventory.move_slot",{"source":"external","target":"player","container_id":INDUSTRIAL,
		"from_index":2,"to_index":21,"item_id":single.item_id,"expected":"","portion":1})
	_check(board.previews.is_empty(),"confirmation retires pending withdrawal")
	_check(board.bag[21].quantity == 1 and board.external[2].quantity == 1,"honour exact amount")
	_check(Harvest.apply_receipt(graph,"b",{"source":"test","op":"more","delta":{OAK:9}}),"peer refill")
	peer_id = "item/batch/more/0"
	_act("b","inventory.move_slot",{"container_id":INDUSTRIAL,"source":"player","target":"external",
		"from_index":graph._items[peer_id].location.slot_index,"to_index":2,"item_id":peer_id,
		"expected":single.item_id},"",near)
	_check(pack.place_portion(board.bag[21],board.external[2],1).success,"last unit into stack")
	_check(board.bag[21].item_id.is_empty() and board.external[2].quantity == 11,"last unit cleared")
	var supplies := 0
	for cell in board.bag:
		if cell.definition_id not in ["item/beacon","item/mount-base"]:
			continue
		var index: int = cell.source_slot_index
		supplies += 1
		_click(board.rect_for(cell).get_center(),MOUSE_BUTTON_RIGHT)
		_key(KEY_G)
		_check(board.bag[index].quantity == 1 and board.cursor.is_empty(),"G only drops the carried two")
	_check(supplies == 2,"both starter stacks checked")
	_click(board.rect_for(board.external[2]).get_center(),MOUSE_BUTTON_RIGHT)
	_key(KEY_G)
	_check(board.external[2].quantity == 5, "drop six from eleven in open chest")
	var from_cell: Dictionary = board.external[2]
	var dest: Dictionary = board.bag[21]
	pack.dispatch = func(_kind, _data): return {"success":true, "pending":true, "operation_id":"preview"}
	pack.place_portion(from_cell,dest,2)
	_check(board.preview_cell(from_cell).quantity == 3 and board.preview_cell(dest).quantity == 2,"instant split")
	_check(from_cell.quantity == 5 and dest.item_id.is_empty(),"projection remains authoritative")
	pack.place_portion(from_cell,dest,1)
	_check(board.preview_cell(dest).quantity == 3,"queued portion visible")
	_act("b","inventory.move_slot",{"container_id":INDUSTRIAL,"source":"external","from_index":2,
		"item_id":from_cell.item_id,"divide":1},"",near)
	pack.accept_snapshot(graph.create_snapshot())
	var taken := _act("a","inventory.move_slot",{"source":"external","target":"player",
		"container_id":INDUSTRIAL,"from_index":2,"to_index":21,"item_id":from_cell.item_id,
		"expected":"","portion":2},"",near)
	pack.completed({"operation_id":"preview","status":"SUCCEEDED","details":taken.details})
	pack._flush_quick()
	_check(pack._quick_queue.size() == 1 and pack._pending.is_empty(),"unrelated snapshot cannot release next transfer")
	pack.accept_snapshot(graph.create_snapshot())
	pack._flush_quick()
	_check(pack._pending == "preview" and pack._quick_queue.is_empty(),"own snapshot releases second portion")
	pack.completed({"operation_id":"preview","status":"REJECTED"})
	_check(board.previews.is_empty() and pack._quick_queue.is_empty(),"reject rolls back all previews")
	pack.dispatch = _dispatch
	var move := {"source":"external","target":"external","container_id":INDUSTRIAL,
		"from_index":2,"to_index":5,"item_id":from_cell.item_id,"expected":""}
	var receipt := _act("a","inventory.move_slot",move,"",near)
	var op := "op/%d" % sequence
	var history := graph.export_replay_state()
	_check(not receipt.has("snapshot") and not history.records[op].result.has("snapshot"),"compact regional receipt")
	_check(graph.restore_replay_state(history).success,"restore receipts")
	var revision: int = graph._revision
	var replay := graph.execute("a",1,op,"inventory.move_slot",move,near)
	_check(replay.replay and replay.details.transfer_revision == receipt.revision and replay.revision == receipt.revision and graph._revision == revision,"replay once")
	_check(graph.execute("a",1,op,"inventory.move_slot",move.merged({"to_index":4},true),near).error_code == "OPERATION_REPLAY_CONFLICT","reject changed retry")
	pack.accept_snapshot(graph.create_snapshot())
	var battery: Dictionary = board.bag.filter(func(c): return c.definition_id == "item/battery")[0]
	var battery_id: String = battery.item_id
	_click(board.rect_for(battery).get_center())
	_click(Vector2(30,400))
	_check(graph._items[battery_id].location.kind == "WORLD" and board.bag[battery.source_slot_index].item_id.is_empty(),"click outside drops battery")
	_dispatch("item.pickup",{"item_id":battery_id})
	_check(graph._items[battery_id].location.kind == "INVENTORY","recover dropped battery")
	var box_item: Dictionary = board.external[5]
	drag.button_index = MOUSE_BUTTON_LEFT
	drag.position = board.rect_for(box_item).get_center()
	drag.pressed = true
	board._gui_input(drag)
	motion.position = Vector2(1590,400)
	board._gui_input(motion)
	drag.position = motion.position
	drag.pressed = false
	board._gui_input(drag)
	_check(graph._items[box_item.item_id].location.kind == "WORLD" and board.external[5].item_id.is_empty(),"drag outside drops from chest")
	_dispatch("item.pickup",{"item_id":box_item.item_id})
	var started := Time.get_ticks_usec()
	for i in 1000:
		board.totals()
		board._at(corner)
	print("1000 cached totals and pointer lookups us=",Time.get_ticks_usec()-started)
	_check(graph.validate_durable_state(graph.export_durable_state()).success,"durable state")
	pack.free()
	print("INV_STORAGE failures=",failures)
	quit(int(failures>0))
