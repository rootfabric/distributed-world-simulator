extends "res://scripts/runtime/networked_gameplay/planet_duo/relay.gd"

# The regular P2 follower steers toward P1 without replacing a manual E action.
func _initialize() -> void:
	role = "P2"
	var mine := {"pos":Vector2(-8,1), "cargo":"SOURCE"}
	var mate := {"pos":Vector2(-9,-1), "cargo":"SOURCE"}
	var request := {"axis":Vector2.ZERO, "use":true, "revision":10}
	var result := _pilot_controls(mine, mate, request)
	var ok := result == {"axis":Vector2.LEFT, "use":true, "revision":10}
	if not ok:
		printerr("[FAIL] P2 follower dropped cargo interaction")
	print("Relay follow: 1 assertion, %d failures" % int(not ok))
	quit(int(not ok))
