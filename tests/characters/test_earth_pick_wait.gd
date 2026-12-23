extends SceneTree

const Server = preload("res://scripts/runtime/networked_gameplay/m3/m3_dedicated_server_runtime.gd")


class Fixture extends Server:
	var busy := true
	var driver := ""
	var can_enter := false

	var region := "region/user1/a"
	var allowed := true
	var selected := true
	var yaw := 0.0
	var hits := []

	func driving(session: String) -> bool:
		return driver == session and not driver.is_empty()

	func receive(_peer: String, session: String, payload: Dictionary) -> void:
		if payload.type == "KART_ENTER" and can_enter:
			driver = session
		elif payload.type == "KART_LEAVE" and driving(session):
			driver = ""


	func _is_peer_compatible(_peer: String, _session: String) -> bool:
		return true

	func product_mutation_allowed(_actor):
		return allowed

	func get_player(_actor):
		return {"connected":true,"transport_session_id":"s","ownership_epoch":1,"orientation_yaw":yaw}

	func get_canonical_item_graph_port():
		return self

	func earth_pick_selected(_actor):
		return selected

	func get_product_seam_state(_actor):
		return {"region_id":region}

	func is_busy():
		return busy

	func get_report():
		return {"phase":"IDLE"}

	func _hill_action(_actor: String, _peer: String, _row: Dictionary, _pitch: float, serial: int, _tool: String) -> bool:
		hits.append(serial)
		return true


func _initialize() -> void:
	var runtime := Fixture.new()
	runtime._earth_houses = {"probes":{"ADMIN":"unused"}}
	runtime._outpost = {"pending":{}}
	runtime._service = runtime
	runtime._peer_to_player["p"] = "a"
	runtime._peer_to_session["p"] = "s"
	runtime._p1b_item_async_enabled = true
	runtime._p1b_item_async_owner = runtime
	runtime._movement_checkpoint_writer = runtime
	var input := {"tool":"pickaxe","pitch":0.0,"serial":1}
	runtime._earth_strike("p","s",input)
	runtime._earth_strike("p","s",input)
	runtime._resume_picks()
	assert(runtime.hits.is_empty() and runtime._waiting_picks.size() == 1)
	runtime.busy = false
	runtime._resume_picks()
	runtime._resume_picks()
	assert(runtime.hits == [1])
	for reason in ["expired","turned","disconnected"]:
		runtime.busy = true
		input.serial += 1
		runtime._earth_strike("p","s",input)
		assert(runtime._waiting_picks.size() == 1)
		match reason:
			"expired": runtime._waiting_picks.p.until = -1
			"turned": runtime.yaw = 1.0
			"disconnected": runtime._peer_to_session.erase("p")
		runtime.busy = false
		runtime._resume_picks()
		assert(runtime.hits == [1] and runtime._waiting_picks.is_empty())
	# Both stable regions accept a swing. The handoff itself, a mismatched
	# session and an unequipped tool must not grant permission.
	runtime._peer_to_session["p"] = "s"
	runtime.busy = false
	for region in ["region/user1/b","region/user1/a"]:
		runtime.region = region
		var before := runtime.hits.size()
		input.serial += 1
		runtime.allowed = false
		runtime._earth_strike("p","s",input)
		runtime.allowed = true
		runtime.selected = false
		runtime._earth_strike("p","s",input)
		runtime.selected = true
		runtime._earth_strike("p","stale",input)
		assert(runtime.hits.size() == before)
		runtime._earth_strike("p","s",input)
		assert(runtime.hits.size() == before+1 and runtime.hits.back() == input.serial)
	# A rejected request preserves the queued swing. Entering the seat
	# cancels it even if the driver leaves before the writer is ready.
	runtime._kart_server = runtime
	var count := runtime.hits.size()
	runtime.busy = true
	input.serial += 1
	runtime._earth_strike("p","s",input)
	runtime._handle_v0_message("p","s",{"type":"KART_ENTER"})
	assert(runtime._waiting_picks.has("p"))
	runtime.can_enter = true
	runtime._handle_v0_message("p","s",{"type":"KART_ENTER"})
	runtime.busy = false
	runtime._resume_picks()
	assert(runtime.hits.size() == count and runtime._waiting_picks.is_empty())
	input.serial += 1
	runtime._earth_strike("p","s",input)
	assert(runtime.hits.size() == count)
	runtime._handle_v0_message("p","s",{"type":"KART_LEAVE"})
	runtime.busy = true
	runtime._earth_strike("p","s",input)
	assert(runtime._waiting_picks.has("p"))
	runtime._handle_v0_message("p","s",{"type":"KART_ENTER"})
	runtime._handle_v0_message("p","s",{"type":"KART_LEAVE"})
	runtime.busy = false
	runtime._resume_picks()
	assert(runtime.hits.size() == count)
	input.serial += 1
	runtime._earth_strike("p","s",input)
	assert(runtime.hits.size() == count+1)
	runtime.free()
	print("EARTH_PICK_WAIT PASS")
	quit()
