extends SceneTree

const Protocol = preload("res://scripts/runtime/networked_gameplay/mvp/v0_mvp3_process_protocol.gd")
const Frame = preload("res://scripts/network/transports/v2/protocol_frame_v2.gd")


func _init() -> void:
	var cfg := {"run_id": "1".repeat(32), "subject_head": "2".repeat(40)}
	var key := "a".repeat(64)
	var coordinates: Array = [0, 7, 0.125, -1.25, 2.75]
	# Include near-zero movement residues whose last digit can change across
	# consecutive Godot JSON round trips even on the same double build.
	for i in range(1, 1200):
		coordinates.append(sin(float(i) * 0.241) * pow(10, (i % 18) - 10))
	var packet := Protocol.seal(cfg, "authority/a", "gateway", 1, {"values": coordinates}, key)
	var frame := Frame.create("frame/test/1", "transport-session/test", 1, "CONTROL",
		"RELIABLE_ORDERED", Protocol.SCHEMA, packet)
	var encoded := Frame.encode(frame)
	if not encoded.success:
		push_error(encoded.error_code)
		quit(1)
		return
	var decoded := Frame.decode(encoded.details.packet)
	if not decoded.success:
		push_error(decoded.error_code)
		quit(1)
		return
	var received: Dictionary = decoded.details.frame.payload
	var passed := Protocol.verify(cfg, received, "authority/a", "gateway", key)
	var rejected := Protocol.send(null, "peer/test", {})
	passed = passed and rejected.get("error_code") == "MVP3_PACKET_NOT_SEALED"
	for i in coordinates.size():
		var x := float(coordinates[i])
		passed = passed and absf(float(received.body.values[i]) - x) <= maxf(1e-12, absf(x) * 1e-14)
	received.body.values[0] = 1
	passed = passed and not Protocol.verify(cfg, received, "authority/a", "gateway", key)
	print("MVP3_FRAME_ROUNDTRIP passed=%s coordinates=%d" % [passed, coordinates.size()])
	quit(0 if passed else 1)
