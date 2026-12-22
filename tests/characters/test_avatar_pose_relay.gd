extends SceneTree

class Roster:
	extends RefCounted
	func get_player(id: String) -> Dictionary:
		return {"transport_session_id": "session-" + id, "ownership_epoch": 4, "connected": true,
			"position": {"x": 66 if id == "far" else 0, "y": 0, "z": 0}}

class Relay:
	extends "res://scripts/runtime/networked_gameplay/m3/m3_dedicated_server_runtime_p2.gd"
	var sent := []
	func _send(peer: String, kind: String, data: Dictionary) -> bool:
		sent.append([peer, kind, data])
		return true

func _init() -> void:
	var server := Relay.new()
	server._peer_to_player = {"one":"a", "two":"b", "three":"far"}
	server._peer_to_session = {"one":"session-a", "two":"session-b", "three":"session-far"}
	server._service = Roster.new()
	var pose: Dictionary = JSON.parse_string('{"lean":0,"pitch_deg":-82,"held":true,"crouch":true,"light":true,"player":"b"}')
	server._relay_avatar_pose("one", "expired", pose)
	for malformed in [{"lean":0.5}, {"pitch_deg":86}, {"pitch_deg":NAN}, {"lean":"left"}, {"crouch":1}, {"held":[] }]:
		server._relay_avatar_pose("one", "session-a", pose.merged(malformed, true))
	var valid := server.sent.is_empty()
	server._relay_avatar_pose("one", "session-a", pose)
	server._relay_avatar_pose("one", "session-a", pose)
	valid = valid and server.sent == [["two", "AVATAR_POSE_V1", {"player":"a", "session":"session-a",
		"epoch":4, "lean":0, "pitch_deg":-82, "held":true, "crouch":true}]]
	server.free()
	print("AVATAR_POSE_RELAY ", "PASS" if valid else "FAIL")
	quit(0 if valid else 1)
