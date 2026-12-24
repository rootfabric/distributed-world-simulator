extends RefCounted

# Private, opt-in computation port. The ordinary ENet session and the commit
# of each approved player row stay in M3. No object deserialization on the wire.
class RemoteMovement extends "res://scripts/runtime/networked_gameplay/services/player_movement_service.gd":
	var link
	var region: String
	var local_owner := false

	# The regional M3 already owns its simulation tick. Run the same
	# movement service here, without a per-actor round trip to the lab.

	func apply_fixed_tick(record: Dictionary, sequence: int, intent: Dictionary, delta: float) -> Dictionary:
		var actor := String(record.logical_player_id)
		if local_owner:
			var local := super.apply_fixed_tick(record,sequence,intent,delta)
			if local.success:
				_finish_surface(actor,record,local.details.player,local)
			return local
		var reply: Dictionary = link.call_worker({
			"op": "move", "player": actor, "region": region, "x": record.position.x,
			"body":"moon" if moon_floor != null and MoonSite.contains(record.position.x) else "earth",
			"seq": sequence, "tick": link.tick,
			"input": Marshalls.raw_to_base64(var_to_bytes([record, sequence, intent, delta]))
		})
		var body = bytes_to_var(Marshalls.base64_to_raw(reply.result)) if reply.has("result") else null
		if body is Dictionary and body.has("success"):
			if not body.success:
				return body
			var next: Dictionary = body.get("details", {}).get("player", {})
			if (next.get("logical_player_id") == actor
				and next.get("player_entity_id") == record.player_entity_id
				and next.get("ownership_epoch") == record.ownership_epoch
				and next.get("transport_session_id") == record.get("transport_session_id")
				and next.get("last_input_sequence") == sequence):
				if not earth_walls.is_empty() or earth_floor != null:
					var old := Vector3(record.position.x, record.position.y, record.position.z)
					var goal := Vector3(next.position.x, next.position.y, next.position.z)
					var allowed := slide_items(old, goal) if earth_floor != null else slide_walls(old, goal)
					if goal.x != allowed.x:
						next.position.x = allowed.x
						next.velocity.x = 0.0
					if goal.z != allowed.z:
						next.position.z = allowed.z
						next.velocity.z = 0.0
				if earth_floor != null:
					project_excavation(record, next, intent, delta)
					_finish_surface(actor,record,next,body)
				return body
		link.failed = true
		return {"success": false, "error_code": "SPATIAL_COMPUTE_FAILED"}

	func _finish_surface(actor: String,record: Dictionary,next: Dictionary,body: Dictionary) -> void:
		if link.reset_actors.has(actor) and not MoonSite.contains(record.position.x):
			# Project once on M3, where the current terrain and walls
			# are known, even if the underground player is stationary.
			var scope: String = link.reset_actors[actor]
			link.reset_actors.erase(actor)
			var p := Vector3(next.position.x,next.position.y,next.position.z)
			if scope != "buildings" and p.y < 0.0:
				p.y = 0.0
				next.velocity.y = 0.0
			if p.y >= 0.0 and (scope != "voxels" or record.position.y < 0.0):
				p = clear_of_walls(p,1.78)
			next.position = {"x":p.x,"y":p.y,"z":p.z}
		if link.teleport.pending.has(actor):
			link.teleport.apply(actor, record, next)
		if link.kart!=null:
			link.kart.project(actor,record,next)
		if (next.position != record.position or next.velocity != record.velocity) and not body.details.changed:
			body.details.changed = true
			next.state_revision = int(record.state_revision) + 1
		body.details.server_simulation.grounded = is_zero_approx(next.velocity.y)

var socket := StreamPeerTCP.new()
var failed := false
var tick := 0
var serial := 0
var projection_dirty := true
var reset_actors := {}
var kart = null
var teleport := preload("res://scripts/world/earth/earth_teleport.gd").new()

func movement(region: String):
	var adapter := RemoteMovement.new()
	adapter.link = self
	adapter.region = region
	return adapter

func open() -> bool:
	var token := OS.get_environment("DWS_SPATIAL_KEY")
	var port := OS.get_environment("DWS_SPATIAL_PORT").to_int()
	if token.length() < 32 or port < 1 or port > 65535:
		return false
	if socket.connect_to_host("127.0.0.1", port) != OK:
		return false
	var deadline := Time.get_ticks_msec() + 3000
	while socket.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < deadline:
		socket.poll()
		OS.delay_msec(1)
	if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	socket.set_no_delay(true)
	socket.big_endian = true
	return call_worker({"op": "hello", "pid": OS.get_process_id(), "key": token,
		"build": Engine.get_version_info().hash}).get("ready", false)

func _wait(count: int, deadline: int) -> bool:
	while socket.get_available_bytes() < count:
		socket.poll()
		if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED or Time.get_ticks_msec() >= deadline:
			return false
		OS.delay_usec(80)
	return true

func call_worker(request: Dictionary) -> Dictionary:
	if failed:
		return {}
	serial += 1
	request["serial"] = serial
	var data := JSON.stringify(request, "", false, true).to_utf8_buffer()
	var header := PackedByteArray()
	header.resize(4)
	header.encode_u32(0, data.size())
	header.reverse()
	header.append_array(data)
	var deadline := Time.get_ticks_msec() + 8000
	if socket.put_data(header) == OK and _wait(4, deadline):
		var size := socket.get_32()
		if size > 0 and size <= 16777216:
			var response := PackedByteArray()
			while response.size() < size and _wait(1, deadline):
				var chunk := socket.get_data(mini(size - response.size(), socket.get_available_bytes()))
				if chunk[0] != OK or chunk[1].is_empty():
					break
				response.append_array(chunk[1])
			if response.size() == size:
				var packet = JSON.parse_string(response.get_string_from_utf8())
				if packet is Dictionary and int(packet.get("serial", -1)) == serial:
					return packet
	failed = true
	return {}

func close() -> void:
	socket.disconnect_from_host()
