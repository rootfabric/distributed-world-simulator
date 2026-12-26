extends SceneTree

const Shell = preload("res://scripts/ui/inventory/networked/earth_pack_shell.gd")
const Registry = preload("res://scripts/world/earth/earth_grid_registry.gd")
var failures := 0

class Host extends Node:
	var sent := []
	func _submit_i2s_command_async(kind,payload):
		sent.append([kind,payload.container_id])
		return {"success":true}

	func _submit_live2_item_action_async(kind,payload,_context):
		sent.append([kind,payload.container_id])
		return {"success":true,"pending":true,"operation_id":str(sent.size())}

func _check(value: bool, label: String) -> void:
	if not value:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var host := Host.new()
	root.add_child(host)
	var shell := Shell.new()
	host.add_child(shell)
	shell.setup(null,"a")
	var registry := Registry.new()
	var row := registry._grid("earth/buggy/1","Багги","a")
	row.feet = Vector3.ZERO
	row.rig = true
	row.parked = true
	var box := AABB(Vector3.ZERO,Vector3.ONE)
	registry._part(row,"battery","Аккумулятор",[box],85.0,"Заряд 82%")
	row.members.back()["device"] = true
	registry._part(row,"nose","Капот",[box],1.0)
	registry._part(row,"core","Рама",[box],20.0)
	for i in [1,2]:
		registry._part(row,"part"+str(i),"Сундук",[box],12.0)
		row.members.back().container_id = "box"+str(i)
	shell.open_terminal(row,0,"battery")
	var ui = shell.terminal
	ui.set_process(false)
	await process_frame
	_check(ui.visible and ui.entries.get_child_count()==3 and ui.contact,"terminal")
	_check(ui.selected=="battery" and ui.block_count()==2,"target and construction count")
	ui.root_button.pressed.emit()
	_check(ui.selected=="" and ui.rename.visible,"grid overview")
	ui.fold_button.pressed.emit()
	_check(not ui.scroll.visible,"collapse")
	ui.fold_button.pressed.emit()
	_check(ui.scroll.visible,"expand")
	ui.search.text = "заряд"
	ui._list()
	_check(ui.entries.get_child_count()==1,"filter")
	ui.search.text = ""
	ui._list()
	ui.entries.get_child(2).pressed.emit()
	ui.action.pressed.emit()
	_check(host.sent == [["container.open","box2"]] and not shell.board.terminal_ready,"second container")
	shell.board.chest_id = "box2"
	shell.completed({"operation_id":"1","status":"SUCCEEDED"})
	ui._refresh()
	_check(shell.board.terminal_ready,"acknowledged")
	ui.entries.get_child(0).pressed.emit()
	_check(not shell.board.terminal_ready and host.sent.back()[1]=="box1","hide prior contents")
	shell.board.chest_id = "box1"
	shell.completed({"operation_id":"2","status":"SUCCEEDED"})
	ui._refresh()
	shell._pending = "transfer"
	shell.completed({"operation_id":"transfer","status":"REJECTED","error_code":"GRID_OUT_OF_REACH"})
	ui._refresh()
	_check(not shell.board.terminal_ready and ui.contact,"server occlusion overrides local distance")
	ui.entries.get_child(0).pressed.emit()
	_check(host.sent.size()==3 and not shell.board.terminal_ready,"retry needs new confirmation")
	shell.completed({"operation_id":"3","status":"SUCCEEDED"})
	ui._refresh()
	_check(shell.board.terminal_ready,"reconfirmed")
	row.feet = Vector3(7,0,0)
	ui._refresh()
	_check(not ui.contact and not shell.board.terminal_ready,"lost contact")
	ui.tabs[2].pressed.emit()
	_check(not ui.scroll.visible and not shell.board.terminal_cargo,"production")
	ui.dismiss()
	_check(not ui.visible and not shell.board.terminal_mode and host.sent.back()==["container.close","box1"],"close")
	shell.board.chest_id = ""
	shell.open_terminal(row,0,"nose")
	_check(ui.selected=="" and ui.entries.get_child_count()==3,"aim at passive block selects root")
	ui.dismiss()
	shell.open_terminal(row,1,"battery")
	_check(ui.visible and ui.access=="GRID_OUT_OF_REACH" and host.sent.size()==4,"reopen out of reach")
	ui.dismiss()
	var empty := registry._grid("empty","Станция")
	empty.feet = Vector3.ZERO
	registry._part(empty,"sign","Знак",[box])
	shell.open_terminal(empty,1,"sign")
	_check(ui.entries.get_child_count()==1 and ui.entries.get_child(0) is Label
		and ui.entries.get_child(0).text=="Нет контейнеров","old storage list cleared")
	ui.dismiss()
	host.queue_free()
	await process_frame
	await process_frame
	print("GRID_TERMINAL failures=",failures)
	quit(int(failures>0))
