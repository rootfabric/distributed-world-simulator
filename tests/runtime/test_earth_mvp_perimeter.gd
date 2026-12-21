extends SceneTree

const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
const ID := "range-runner"
const SESSION := "transport-session/range/one"
var tick := 0
var service
var epoch := 0

func _init() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	service = Seam.new()
	assert(service.setup("authority/product/range", 1, 0, {"profile": "MULTIPLAYER_CORE",
		"topology_adapter": "ENET", "region_id": "region/m3/single-server",
		"playable_sandbox": true, "fixed_tick_authority": true}).success)
	assert(service.join(ID, SESSION, "operation/range/join").success)
	epoch = service.get_player(ID).ownership_epoch
	var visits := 0
	for side in [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP, Vector2(1, 1)]:
		var edge: Vector2 = Seam.RANGE_CENTRE + side * Seam.RANGE_HALF_SIZE
		_walk(edge - side)
		_walk(edge)
		assert(service.get_product_seam_state(ID).crossings == visits)
		_walk(edge + side)
		visits += 1
		assert(service.get_product_seam_state(ID).crossings == visits)
		_walk(edge)
		assert(service.get_product_seam_state(ID).crossings == visits)
		_walk(edge - side)
		visits += 1
		assert(service.get_product_seam_state(ID).crossings == visits)
	assert(service.get_product_seam_state(ID).roundtrips == 5)
	assert(service.get_player(ID).transport_session_id == SESSION)
	service.shutdown()
	print("PASS Earth MVP perimeter: four sides, corner, hysteresis, 10 transfers, ", tick, " ticks")
	quit()

func _walk(target: Vector2) -> void:
	for step in range(1500):
		var pos: Dictionary = service.get_player(ID).position
		var delta := target - Vector2(pos.x, pos.z)
		if delta.length() < 0.02:
			return
		var direction := (delta * 5.0).limit_length()
		tick += 1
		assert(service.advance_fixed_server_tick(tick).success)
		var result: Dictionary = service.simulate_fixed_movement_tick(ID, SESSION, epoch, tick, {
			"move_x": direction.x, "move_z": -direction.y, "look_yaw": 0., "look_pitch": 0.,
			"jump_pressed": false, "sprint": true, "delta_seconds": 1.0/60.0}, 1.0/60.0)
		assert(result.success, str(result))
	assert(false, "Target out of reach")
