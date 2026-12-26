extends "res://tests/characters/test_avatar_grip_graph.gd"

const Service = preload("res://scripts/runtime/networked_gameplay/networked_gameplay_service.gd")
const Harvest = preload("res://scripts/world/earth/earth_harvest.gd")
const Logging = preload("res://scripts/world/earth/earth_logging.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Session = preload("res://scripts/world/earth/hill/hill_session.gd")
const Oak := Harvest.WOOD + "oak"
const Iron := Harvest.MINERAL + "iron-ore"


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	_run.call_deferred()


func _restore() -> void:
	var saved := graph.export_durable_state()
	var restored := Graph.new()
	_check(restored.setup("authority/harvest", 1, {"playable_sandbox":true, "grip_fixtures":true}).success,"new authority")
	_check(restored.restore_durable_state(saved).success,"durable restore")
	graph = restored


func _run() -> void:
	var service := Service.new()
	_check(service.setup("authority/harvest", 1, 0, {"playable_sandbox":true, "grip_fixtures":true}).success, "setup")
	graph = service.get_canonical_item_graph_port()
	for id in ["a","b"]:
		graph.ensure_player(id)
	var folder := OS.get_user_data_dir().path_join("inv-harvest-%d-%d" % [OS.get_process_id(),Time.get_ticks_usec()])
	var timber := Logging.new()
	root.add_child(timber)
	timber.inventory_graph = graph
	_check(timber.open(folder),"timber store")
	timber.nearby = [Vector3.ZERO]
	var log_id := timber._add(Transform3D.IDENTITY,1.0,30.0,"oak")
	_check(not timber.collect("a", log_id).is_empty(), "collect")
	_check(timber.collect("a", log_id).is_empty(),"no repeat collection")
	var reloaded := Logging.new()
	root.add_child(reloaded)
	_check(reloaded.open(folder),"reopen before delivery")
	var receipt: Dictionary = reloaded.outbox.a
	var prior: int = service._revision
	_check(service.apply_earth_harvest("a", receipt),"apply")
	_check(service._revision == prior + 1, "M6 semantic revision advances")
	_check(service.apply_earth_harvest("a", receipt) and service._revision == prior + 1, "no replay revision")
	_restore()
	_check(Harvest.apply_receipt(graph,"a",receipt),"retry after restore")
	_check(Harvest.balance(graph,"a",Harvest.WOOD) == {Oak:40000},"exactly once")
	var item: String = graph._inventories.a.inventory.back()
	var dropped := _act("a","item.drop",{"item_id":item,"quantity":1000})
	var piece: String = dropped.details.item_id
	timber.inventory_graph = graph
	_check(timber._available_ml("a") == 39000,"no wall from released stock")
	_act("b","item.pickup",{"item_id":piece})
	_check(Harvest.balance(graph,"b",Harvest.WOOD) == {Oak:1000},"different owner")
	_act("a","item.pickup",{"item_id":piece},"ITEM_ALREADY_CLAIMED")
	_act("b","item.drop",{"item_id":piece})
	_act("a","item.pickup",{"item_id":piece})
	_check(timber._consume_panel("a") == 30.0,"oak wall inherits mass")
	_check(Harvest.apply_receipt(graph,"a",timber.outbox.a),"debit across stacks")
	_check(Harvest.balance(graph,"a",Harvest.WOOD).is_empty(),"all spent")
	var soil := Soil.new()
	var session := Session.new()
	session.h.seed()
	soil.install_hill(session.h)
	session.inventory_graph = graph
	session.path = folder.path_join("mine.bin")
	var actor := {"position":{"x":-33.25,"y":0.0,"z":-14.4},"orientation_yaw":0.0,"transport_session_id":"test"}
	var hit := session.act(soil,"a",actor,.48,1,"shovel",[])
	_check(hit.has("notice"), "mine %s" % str(hit))
	var reopened := Session.new()
	_check(reopened._decode(FileAccess.get_file_as_bytes(session.path)), "reload hill")
	_check(reopened.h.accounts.is_empty(), "no second material account")
	var mined: Dictionary = reopened.outbox.a
	_check(mined.delta.get(Iron,0)>0,"iron units")
	_check(Harvest.apply_receipt(graph,"a",mined),"mine into M4")
	_restore()
	_check(Harvest.apply_receipt(graph,"a",mined),"mine replay")
	_check(Harvest.balance(graph,"a",Harvest.MINERAL)==mined.delta,"stock and receipt agree")
	var before := graph.create_snapshot()
	_check(not Harvest.apply_receipt(graph,"a",{"source":"hill","op":"overdraw","delta":{Iron:-999999}}),"overdraw denied")
	_check(before == graph.create_snapshot(),"rejection has no side effects")
	_check(Harvest.apply_receipt(graph,"a",{"source":"test","op":"grow","delta":{Oak:80}}),"grow")
	var stack: String = graph._inventories.a.inventory.back()
	for n in 40:
		_act("a","item.split",{"item_id":stack,"quantity":1})
	_restore()
	_check(Harvest.balance(graph,"a",Harvest.WOOD) == {Oak:80},"overflow pages")
	DirAccess.remove_absolute(session.path)
	DirAccess.remove_absolute(timber.filename)
	DirAccess.remove_absolute(folder)
	timber.free()
	reloaded.free()
	print("INV_RECEIPTS failures=", failures)
	quit(int(failures>0))
