extends CanvasLayer

signal inventory_visibility_changed(value: bool)

const Outpost = preload("res://scripts/runtime/networked_gameplay/m3/m3_mvp_outpost_client_adapter.gd")
const Harvest = preload("res://scripts/world/earth/earth_harvest.gd")
const Board = preload("res://scripts/ui/inventory/networked/earth_pack_board.gd")

# Keep the P1 slot projection and its revision/checksum fence. Earth exposes
# all ten slots of the playable sandbox, including the keys 9 and 0.
class PackProjection extends "res://scripts/runtime/networked_gameplay/m5/m4_item_graph_ui_projection_p1_slots.gd":
	var visible_capacity := PLAYER_CAPACITY
	var items := {}
	var owners := {}

	func accept_snapshot(snapshot: Dictionary) -> Dictionary:
		var result := super.accept_snapshot(snapshot)
		if result.success and not result.details.get("replay",false):
			items = {}
			owners = {}
			for item in _snapshot.items:
				items[item.item_id] = item
			for box in _snapshot.containers:
				owners[box.owner_item_id] = box.container_id
		return result

	func _item_by_id(id: String) -> Dictionary:
		return items.get(id, {})

	func _owned_container_for_item(id: String) -> String:
		return owners.get(id,"")

	# Retain absolute slot addresses across page changes and sparse snapshots.
	func _build_inventory_container(actor: String, inv: Dictionary, overlay: Dictionary) -> Dictionary:
		var membership: Array = []
		var bar: Array = inv.get("hotbar", [])
		var end := 0
		for id in inv.get("inventory", []):
			if id not in bar:
				membership.append(id)
		for item in _snapshot.get("items", []):
			var loc: Dictionary = item.location
			if loc.kind == "INVENTORY" and loc.player_id == actor:
				end = maxi(end, int(loc.get("slot_index", -1)) + 1)
		var capacity := maxi(PLAYER_CAPACITY, ceili((maxi(end, membership.size()) + 1.0) / PLAYER_CAPACITY) * PLAYER_CAPACITY)
		# Keep the last page available while a player puts its final stack
		# in a crate and may still want to return it to the same slot.
		visible_capacity = maxi(visible_capacity, capacity)
		capacity = visible_capacity
		var ids := _slot_ids_for_membership(membership, capacity, "INVENTORY", "player_id", actor)
		return _build_slot_container("inventory/" + actor, "Рюкзак", ids, capacity, -1, overlay, "player")

	func _build_hotbar_container(actor: String, inv: Dictionary, overlay: Dictionary) -> Dictionary:
		var ids: Array = inv.get("hotbar", []).duplicate()
		while ids.size() < 10:
			ids.append("")
		return _build_slot_container("hotbar/" + actor, "Быстрый доступ", ids, 10,
			int(inv.get("selected_hotbar_index", 0)), overlay, "hotbar")

var _outpost := Outpost.new()
var projection := PackProjection.new()
var board := Board.new()
var _actor := ""
var _hill
var _hill_revision := -1
var _hill_in_graph := false
var dispatch: Callable
var terminal
var storage_summary := {}
var _open := false
var _pending := ""
var _timing_start := 0
var _last := {}
var _next_key := -1
var _close_after_move := false
var _quick_queue: Array[Dictionary] = []
var _sent_revision := -1
var _preview := {}


func _update_preview() -> void:
	board.previews.clear()
	board.queue_redraw()
	if not _open or (_quick_queue.is_empty() and _preview.is_empty()):
		return
	var requests := _quick_queue.duplicate()
	if not _preview.is_empty():
		requests.push_front(_preview)
	for request in requests:
		if not request.has("amount") or request.chest != board.chest_id:
			continue
		var source := board.slot(request.area,request.slot)
		var target := board.slot(request.target,request.index)
		if source.get("item_id") == request.id and not target.is_empty():
			board.preview_move(source,target,request.amount)


func _transfer_request(source: Dictionary, target: Dictionary, amount: int) -> Dictionary:
	return {"id":source.item_id,"area":source.area,"slot":source.source_slot_index,
		"chest":board.chest_id,"target":target.area,"index":target.source_slot_index,
		"expected":target.item_id,"amount":amount}


func _send_transfer(kind: String, data: Dictionary, source: Dictionary, target: Dictionary, amount: int) -> Dictionary:
	if not _pending.is_empty() or not _preview.is_empty():
		if _quick_queue.size() >= 24:
			board.notify_user("Очередь переноса заполнена",true)
			return {"success":false,"error_code":"INVENTORY_PENDING"}
		var request := _transfer_request(source,target,amount)
		request["whole"] = not data.has("portion")
		_quick_queue.append(request)
		_update_preview()
		return {"success":true,"queued":true}
	var sent := _submit(kind,data)
	if sent.get("pending",false):
		_preview = _transfer_request(source,target,amount)
		_preview["before"] = source.quantity
		_preview["target_before"] = target.quantity
		_update_preview()
	return sent

func setup(runtime, actor: String) -> Dictionary:
	_actor = actor
	layer = 96
	add_child(board)
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.crate_requested.connect(toggle_crate)
	board.move_requested.connect(move_item)
	board.quick_requested.connect(_queue_quick)
	board.portion_requested.connect(place_portion)
	board.drop_requested.connect(drop_item)
	board.split_requested.connect(split_item)
	board.organize_requested.connect(organize)
	board.partial_drop_requested.connect(drop_item)
	board.select_requested.connect(select_hotbar)
	board.close_requested.connect(set_inventory_visible.bind(false))
	dispatch = get_parent()._submit_i2s_command_async
	if runtime != null:
		_outpost.setup(runtime)
		if "hill" in runtime:
			_hill = runtime.hill
		runtime.item_graph_updated.connect(accept_snapshot)
		accept_snapshot(runtime.get_item_graph_snapshot())
	return {"success": true}

func _queue_quick(cell: Dictionary) -> void:
	if _quick_queue.size() >= 24:
		board.notify_user("Очередь переноса заполнена",true)
		return
	for request in _quick_queue:
		if request.id == cell.item_id and not request.has("amount"):
			return
	_quick_queue.append({"id":cell.item_id, "area":cell.area, "slot":cell.source_slot_index, "chest":board.chest_id})
	_flush_quick()


func _flush_quick() -> void:
	if not _pending.is_empty() or not _preview.is_empty() or _quick_queue.is_empty() or projection._last_revision <= _sent_revision:
		return
	# Re-resolve free slots only once the previous move is visible locally.
	var request: Dictionary = _quick_queue.pop_front()
	_update_preview()
	var current := board.slot(request.area,request.slot)
	if request.chest == board.chest_id and current.get("item_id") == request.id:
		if request.has("amount"):
			var target := board.slot(request.target,request.index)
			if not target.is_empty() and request.get("whole",false):
				if target.item_id == request.expected and current.quantity == request.amount:
					move_item(current,target)
					return
			elif not target.is_empty() and (target.item_id == request.expected or (
					request.expected == "" and target.definition_id == current.definition_id)):
				place_portion(current,target,request.amount)
				return
			board.notify_user("Содержимое ячейки изменилось",true)
		else:
			board.quick_move(current)


func _process(_delta: float) -> void:
	if _open:
		_refresh_materials()
		_flush_quick()


func _refresh_materials() -> void:
	if _hill_in_graph or _hill == null or _hill_revision == _hill.h.revision:
		return
	_hill_revision = _hill.h.revision
	board.deposits = _hill.backpack(_actor)
	board.queue_redraw()


func build_next_stage_async() -> Dictionary:
	return _outpost.build_next_stage_async()

func accept_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	var accepted := projection.accept_snapshot(snapshot)
	if not accepted.success:
		board.notify_user("Не удалось обновить рюкзак", true)
		return
	var view := projection.build_screen(_actor)
	if not view.success:
		return
	storage_summary.clear()
	var storage := {}
	for box in snapshot.get("containers", []):
		storage_summary[box.container_id] = "%d / %d" % [box.slots.size(),box.capacity]
		storage[box.get("owner_item_id", "")] = "%d / %d ячеек" % [box.slots.size(), box.capacity]
	for cell in view.player.cells + view.hotbar.cells:
		if cell.definition_id == "item/earth/chest" and storage.has(cell.item_id):
			cell["storage"] = storage[cell.item_id]
	var owner: Dictionary = projection._snapshot.inventories.get(_actor, {})
	_hill_in_graph = owner.has("harvest_hill")
	if _hill_in_graph:
		board.deposits = {}
	if owner.has("harvest_timber"):
		board.wood_litres = 0.0
		board.wood_kg = 0.0
	var containers := {}
	for row in projection._snapshot.containers:
		containers[row.container_id] = row
	board.cargo = Board.ItemPhysics.cargo_masses(projection.items, containers)
	var lost_chest: bool = (not board.chest_id.is_empty() and view.external_container_id.is_empty()
		and not board.chest_id.begins_with("container/cargo/"))
	board.apply_view(view.player.cells, view.hotbar.cells, view.external_container_id, view.external.get("cells", []))
	if not _preview.is_empty():
		var current := board.slot(_preview.area,_preview.slot)
		var target := board.slot(_preview.target,_preview.index)
		# In the absence of a receipt revision, prefer the private endpoint.
		# Another player can update the shared stack before our command runs.
		var source_changed: bool = current.get("item_id") != _preview.id or current.get("quantity") != _preview.before
		var target_changed: bool = target.get("item_id") != _preview.expected or target.get("quantity") != _preview.target_before
		var applied: bool = source_changed if _preview.target == "external" and _preview.area != "external" else target_changed
		if _preview.has("revision"):
			applied = projection._last_revision >= _preview.revision
		if board.chest_id != _preview.chest or applied:
			_preview.clear()
	_update_preview()
	if lost_chest and _open and not board.terminal_mode:
		set_inventory_visible(false)

func open_terminal(row: Dictionary, page: int, part: String) -> void:
	if terminal == null:
		terminal = preload("res://scripts/ui/inventory/networked/earth_grid_terminal.gd").new()
		terminal.setup(self)
		terminal.storage = storage_summary
	terminal.begin(row,page,part)


func set_inventory_visible(value: bool) -> void:
	if value == _open:
		return
	if not value and board.terminal_mode:
		_close_after_move = terminal.opening != ""
		terminal.finish()
	_open = value
	if value:
		_refresh_materials()
	else:
		projection.visible_capacity = Board.PAGE_SIZE
		_quick_queue.clear()
		_preview.clear()
		_update_preview()
	board.set_open(value)
	inventory_visibility_changed.emit(value)
	if not value and not board.chest_id.is_empty():
		if _pending.is_empty():
			_submit("container.close", {"container_id": board.chest_id})
		else:
			_close_after_move = true

func is_inventory_visible() -> bool:
	return _open

func _submit(kind: String, payload: Dictionary) -> Dictionary:
	# Recheck queued transfers at dispatch, including partial stacks.
	if board.terminal_mode and kind in ["inventory.move_slot","item.drop"] and payload.has("container_id"):
		if not board.terminal_cargo or not board.terminal_ready or payload.container_id != board.chest_id:
			return {"success":false,"error_code":"EXTERNAL_CONTAINER_NOT_OPEN"}
	if not _pending.is_empty():
		board.notify_user("Дождитесь подтверждения переноса", true)
		return {"success": false, "error_code": "INVENTORY_PENDING"}
	_timing_start = Time.get_ticks_usec()
	var prior := projection._last_revision
	var result: Dictionary
	if kind in ["container.open","item.mount"] and board.terminal_mode:
		result = get_parent()._submit_live2_item_action_async(kind,payload,{"kind":"grid_storage","pending_text":"Запрос к гриду…","success_text":"Грид обновлён","error_prefix":"Грид"})
	else:
		result = dispatch.call(kind, payload)
	if result.get("pending", false):
		_pending = result.operation_id
		_sent_revision = prior if kind in ["inventory.move_slot","item.stack"] else -1
		board.notify_user("Перенос…" if kind == "inventory.move_slot" else "")
	elif not result.success:
		board.notify_user("Действие недоступно", true)
	return result

func completed(result: Dictionary) -> void:
	if terminal != null:
		terminal.completed(result)
	if _pending.is_empty() or _pending != result.get("operation_id"):
		return
	if OS.get_environment("DWS_INV_TIMING") == "1":
		print("INV_ACK ", Time.get_ticks_usec()-_timing_start," ",result.status," ",_pending)
	_last = {"operation_id": _pending, "status": result.status, "error": result.get("error_code", "")}
	_pending = ""
	var failed: bool = result.status != "SUCCEEDED"
	var revision := int(result.get("details",{}).get("transfer_revision",-1))
	if not failed and revision >= 0:
		_sent_revision = revision - 1
		if projection._last_revision >= revision:
			_preview.clear()
			_update_preview()
		elif not _preview.is_empty():
			_preview["revision"] = revision
	if failed:
		board._cancel()
		_sent_revision = -1
		_quick_queue.clear()
		_preview.clear()
		_update_preview()
	var message := "Предмет не перемещён"
	if _last.error == "CONTAINER_FULL":
		message = "Нет свободной ячейки"
	board.notify_user(message if failed else "", failed)
	if _close_after_move:
		_close_after_move = false
		if not board.chest_id.is_empty():
			_submit("container.close", {"container_id": board.chest_id})
	if _next_key >= 0:
		var index := _next_key
		_next_key = -1
		select_hotbar(index)

func toggle_crate(source: Dictionary) -> Dictionary:
	if source.area == "external" or source.definition_id != "item/grip/crate":
		return {"success":false,"error_code":"INVALID_CARGO_OWNER"}
	var cid := "container/cargo/" + str(source.item_id)
	var kind := "container.close" if board.chest_id == cid else "container.open"
	return _submit(kind, {"container_id":cid})


func organize(area: String, mode: String) -> Dictionary:
	if area not in ["player","external"] or (area == "external" and board.chest_id.is_empty()):
		return {"success":false,"error_code":"INVALID_SLOT_REQUEST"}
	var payload := {"source":area, "organize":mode}
	if area == "external":
		payload["container_id"] = board.chest_id
	return _submit("inventory.move_slot", payload)


func split_item(source: Dictionary, quantity: int) -> Dictionary:
	if quantity < 1 or quantity >= source.quantity or not Harvest.stackable(source.definition_id):
		board.notify_user("Укажите часть партии", true)
		return {"success":false,"error_code":"INVALID_SPLIT_QUANTITY"}
	if source.area == "external":
		return _submit("inventory.move_slot", {"source":"external","container_id":board.chest_id,
			"from_index":source.source_slot_index,"item_id":source.item_id,"divide":quantity})
	return _submit("item.split", {"item_id":source.item_id,"quantity":quantity})


func stack_items(source: Dictionary, target: Dictionary) -> Dictionary:
	if (source.item_id == target.item_id
			or source.definition_id != target.definition_id or not Harvest.stackable(source.definition_id)):
		board.notify_user("Объединить можно одинаковые материалы", true)
		return {"success":false,"error_code":"INVALID_STACK_TARGET"}
	if "external" in [source.area, target.area]:
		return move_item(source, target)
	return _send_transfer("item.stack", {"source_item_id":source.item_id,"target_item_id":target.item_id},source,target,source.quantity)


func place_portion(source: Dictionary, target: Dictionary, amount: int) -> Dictionary:
	if not Harvest.stackable(source.definition_id) or amount <= 0 or amount > source.quantity or target.item_id == source.item_id:
		return {"success":false,"error_code":"INVALID_SPLIT_QUANTITY"}
	if not target.item_id.is_empty() and target.definition_id != source.definition_id:
		board.notify_user("Выберите пустую ячейку или такой же материал",true)
		return {"success":false,"error_code":"STACK_DEFINITION_MISMATCH"}
	# A shared stack can grow before this click reaches M4. Preserve the requested
	# amount even if this client currently sees only one unit left.
	var data := {"source":source.area,"from_index":source.source_slot_index,"item_id":source.item_id,
		"target":target.area,"to_index":target.source_slot_index,"expected":target.item_id,"portion":amount}
	if "external" in [source.area,target.area]:
		data["container_id"] = board.chest_id
	return _send_transfer("inventory.move_slot", data, source, target, amount)


func move_item(source: Dictionary, target: Dictionary) -> Dictionary:
	if ("external" not in [source.area, target.area] and Harvest.stackable(source.definition_id)
			and target.definition_id == source.definition_id):
		return stack_items(source, target)
	var payload := {"item_id": source.item_id, "expected": target.item_id,
		"source": source.area, "from_index": source.source_slot_index,
		"target": target.area, "to_index": target.source_slot_index}
	if "external" in [source.area, target.area]:
		if board.terminal_mode and not (board.terminal_cargo and board.terminal_ready):
			return {"success":false,"error_code":"EXTERNAL_CONTAINER_NOT_OPEN"}
		if source.get("definition_id") == "item/earth/chest":
			board.notify_user("Нельзя вложить сундук в другой сундук", true)
			return {"success": false, "error_code": "CHEST_NESTING_FORBIDDEN"}
		if not target.item_id.is_empty() and not (Harvest.stackable(source.definition_id) and source.definition_id == target.definition_id):
			board.notify_user("Выберите свободную ячейку", true)
			return {"success": false, "error_code": "TARGET_SLOT_OCCUPIED"}
		payload["container_id"] = board.chest_id
	return _send_transfer("inventory.move_slot", payload, source, target, source.quantity)

func drop_item(source: Dictionary, quantity := -1) -> Dictionary:
	if source.get("definition_id") == "item/earth/chest":
		board.notify_user("Выберите сундук в быстром слоте и нажмите Alt+B у багги", true)
		return {"success": false, "error_code": "STATION_SLOT_REQUIRED"}
	if quantity != -1 and (quantity < 1 or quantity > source.quantity or not Harvest.stackable(source.definition_id)):
		board.notify_user("Проверьте количество материала в рюкзаке", true)
		return {"success":false,"error_code":"INVALID_SPLIT_QUANTITY"}
	var payload := {"item_id": source.item_id, "quantity": quantity,
		"source": source.area, "from_index": source.source_slot_index}
	if source.area == "external":
		if board.terminal_mode and not (board.terminal_cargo and board.terminal_ready):
			return {"success":false,"error_code":"EXTERNAL_CONTAINER_NOT_OPEN"}
		payload["container_id"] = board.chest_id
	return _submit("item.drop", payload)

func select_hotbar(index: int) -> Dictionary:
	if not _pending.is_empty():
		_next_key = index
		return {"success": true, "queued": true}
	return _submit("inventory.select_hotbar", {"selected_hotbar_index": index})

func get_report() -> Dictionary:
	return {"configured": true, "inventory_visible": _open, "hotbar_model": {"cells": board.bar},
		"pending": _pending, "last": _last, "cursor_active": not board.cursor.is_empty()}

func command(args: Array[String]) -> Dictionary:
	if args.is_empty() or args[0] == "status":
		_refresh_materials()
		var data := {"deposits":board.deposits.duplicate(true), "wood_kg":board.wood_kg, "wood_litres":board.wood_litres, "visible": _open, "pending": _pending, "last": _last,
			"totals":board.totals(), "harvest":[], "batches":[], "crates":[], "page":board.page + 1,"carried":board.transfer.remaining_quantity,
			"quantities":{}, "player": [], "hotbar": [], "external": [], "chest": board.chest_id, "selected": -1}
		for item in projection._snapshot.get("items", []):
			if Harvest.is_batch(item.definition_id):
				data.harvest.append(item.duplicate(true))
		for cell in board.bag + board.bar + board.external:
			data[cell.area].append(cell.item_id)
			if not cell.item_id.is_empty():
				data.quantities[cell.item_id] = cell.quantity
			if cell.definition_id == "item/grip/crate":
				var crate := board.measures_for(cell)
				data.crates.append({"item_id":cell.item_id,"area":cell.area,"slot":cell.source_slot_index + 1,
					"kg":crate.kg,"cargo_kg":board.cargo.get(cell.item_id, 0.0),"litres":crate.litres})
			if Harvest.is_batch(cell.definition_id):
				var metrics := Board.ItemPhysics.measure(cell)
				data.batches.append({"item_id":cell.item_id,"definition_id":cell.definition_id,"quantity":cell.quantity,
					"area":cell.area,"slot":cell.source_slot_index + 1,"kg":metrics.kg,"litres":metrics.litres})
			if cell.selected:
				data.selected = cell.source_slot_index + 1
		return {"success": true, "details": data, "output": JSON.stringify(data)}
	if _open and args.size() == 2 and args[0] in ["sort","merge"]:
		return organize(args[1],args[0])
	if _open and args.size() in [3, 4, 5, 6] and args[2].is_valid_int():
		var source := board.slot(args[1], args[2].to_int() - 1)
		if not source.is_empty() and not source.item_id.is_empty():
			if args[0] == "crate" and args.size() == 3:
				return toggle_crate(source)
			if args[0] == "drop" and args.size() == 3:
				return drop_item(source)
			if args.size() == 4 and args[3].is_valid_int() and int(args[3]) > 0:
				if args[0] == "split":
					return split_item(source, int(args[3]))
				if args[0] == "drop":
					return drop_item(source, int(args[3]))
			if args[0] == "portion" and args.size() == 6 and args[4].is_valid_int() and args[5].is_valid_int():
				var destination := board.slot(args[3], args[4].to_int() - 1)
				if not destination.is_empty():
					return place_portion(source,destination,int(args[5]))
			if args[0] in ["move", "stack"] and args.size() == 5 and args[4].is_valid_int():
				var target := board.slot(args[3], args[4].to_int() - 1)
				if not target.is_empty():
					return stack_items(source, target) if args[0] == "stack" else move_item(source, target)
	return {"success": false, "error_code": "INVALID_BACKPACK_ACTION"}
