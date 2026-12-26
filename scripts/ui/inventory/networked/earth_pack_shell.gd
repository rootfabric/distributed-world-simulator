extends CanvasLayer

signal inventory_visibility_changed(value: bool)

const Outpost = preload("res://scripts/runtime/networked_gameplay/m3/m3_mvp_outpost_client_adapter.gd")
const Board = preload("res://scripts/ui/inventory/networked/earth_pack_board.gd")

# Keep the P1 slot projection and its revision/checksum fence. Earth exposes
# all ten slots of the playable sandbox, including the keys 9 and 0.
class PackProjection extends "res://scripts/runtime/networked_gameplay/m5/m4_item_graph_ui_projection_p1_slots.gd":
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
var dispatch: Callable
var terminal
var storage_summary := {}
var _open := false
var _pending := ""
var _last := {}
var _next_key := -1
var _close_after_move := false

func setup(runtime, actor: String) -> Dictionary:
	_actor = actor
	layer = 96
	add_child(board)
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.move_requested.connect(move_item)
	board.drop_requested.connect(drop_item)
	board.select_requested.connect(select_hotbar)
	board.close_requested.connect(set_inventory_visible.bind(false))
	dispatch = get_parent()._submit_i2s_command_async
	if runtime != null:
		_outpost.setup(runtime)
		runtime.item_graph_updated.connect(accept_snapshot)
		accept_snapshot(runtime.get_item_graph_snapshot())
	return {"success": true}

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
	var lost_chest: bool = not board.chest_id.is_empty() and view.external_container_id.is_empty()
	storage_summary.clear()
	var storage := {}
	for box in snapshot.get("containers", []):
		storage_summary[box.container_id] = "%d / %d" % [box.slots.size(),box.capacity]
		storage[box.get("owner_item_id", "")] = "%d / %d ячеек" % [box.slots.size(), box.capacity]
	for cell in view.player.cells + view.hotbar.cells:
		if cell.definition_id == "item/earth/chest" and storage.has(cell.item_id):
			cell["storage"] = storage[cell.item_id]
	board.apply_view(view.player.cells, view.hotbar.cells, view.external_container_id, view.external.get("cells", []))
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
	if not _pending.is_empty():
		board.notify_user("Дождитесь подтверждения переноса", true)
		return {"success": false, "error_code": "INVENTORY_PENDING"}
	var result: Dictionary
	if kind in ["container.open","item.mount"] and board.terminal_mode:
		result = get_parent()._submit_live2_item_action_async(kind,payload,{"kind":"grid_storage","pending_text":"Запрос к гриду…","success_text":"Грид обновлён","error_prefix":"Грид"})
	else:
		result = dispatch.call(kind, payload)
	if result.get("pending", false):
		_pending = result.operation_id
		board.notify_user("Сохраняем…")
	elif not result.success:
		board.notify_user("Действие недоступно", true)
	return result

func completed(result: Dictionary) -> void:
	if terminal != null:
		terminal.completed(result)
	if _pending.is_empty() or _pending != result.get("operation_id"):
		return
	_last = {"operation_id": _pending, "status": result.status, "error": result.get("error_code", "")}
	_pending = ""
	var failed: bool = result.status != "SUCCEEDED"
	board.notify_user("Предмет не перемещён" if failed else "", failed)
	if _close_after_move:
		_close_after_move = false
		if not board.chest_id.is_empty():
			_submit("container.close", {"container_id": board.chest_id})
	if _next_key >= 0:
		var index := _next_key
		_next_key = -1
		select_hotbar(index)

func move_item(source: Dictionary, target: Dictionary) -> Dictionary:
	var payload := {"item_id": source.item_id, "expected": target.item_id,
		"source": source.area, "from_index": source.source_slot_index,
		"target": target.area, "to_index": target.source_slot_index}
	if "external" in [source.area, target.area]:
		if board.terminal_mode and not (board.terminal_cargo and board.terminal_ready):
			return {"success":false,"error_code":"EXTERNAL_CONTAINER_NOT_OPEN"}
		if source.get("definition_id") == "item/earth/chest":
			board.notify_user("Нельзя вложить сундук в другой сундук", true)
			return {"success": false, "error_code": "CHEST_NESTING_FORBIDDEN"}
		if not target.item_id.is_empty():
			board.notify_user("Выберите свободную ячейку", true)
			return {"success": false, "error_code": "TARGET_SLOT_OCCUPIED"}
		payload["container_id"] = board.chest_id
	return _submit("inventory.move_slot", payload)

func drop_item(source: Dictionary) -> Dictionary:
	if source.get("definition_id") == "item/earth/chest":
		board.notify_user("Выберите сундук в быстром слоте и нажмите Alt+B у багги", true)
		return {"success": false, "error_code": "STATION_SLOT_REQUIRED"}
	var payload := {"item_id": source.item_id, "quantity": -1,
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
		var data := {"wood_litres":board.wood_litres, "visible": _open, "pending": _pending, "last": _last,
			"player": [], "hotbar": [], "external": [], "chest": board.chest_id, "selected": -1}
		for cell in board.bag + board.bar + board.external:
			data[cell.area].append(cell.item_id)
			if cell.selected:
				data.selected = cell.source_slot_index + 1
		return {"success": true, "details": data, "output": JSON.stringify(data)}
	if _open and args.size() in [3, 5] and args[2].is_valid_int():
		var source := board.slot(args[1], args[2].to_int() - 1)
		if not source.is_empty() and not source.item_id.is_empty():
			if args[0] == "drop" and args.size() == 3:
				return drop_item(source)
			if args[0] == "move" and args.size() == 5 and args[4].is_valid_int():
				var target := board.slot(args[3], args[4].to_int() - 1)
				if not target.is_empty():
					return move_item(source, target)
	return {"success": false, "error_code": "INVALID_BACKPACK_ACTION"}
