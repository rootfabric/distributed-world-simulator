extends SceneTree

# Exercise the same tangent projection and geographic inverse as authoritative M3.
const Move = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Moon = preload("res://scripts/world/moon_range/chart.gd")
const Explorer = preload("res://scripts/actors/earth/earth_explorer.gd")
const App := preload("res://scripts/app/earth_mvp_app.gd")
const Chart := preload("res://scripts/world/earth/earth_voxel_map.gd")
const InputBatch = preload("res://scripts/runtime/networked_gameplay/contracts/player_input_batch.gd")
var failed := false

func _initialize() -> void:
	_test.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true

func _test() -> void:
	Move.earth_floor = Soil.new()
	Move.moon_floor = Soil.new()
	Move.moon_floor.map = Moon.new()
	Move.moon_floor.field.lunar_chart = Move.moon_floor.map
	const Motion = preload("res://scripts/world/earth/earth_local_motion.gd")
	for scale: float in [.02,-.02,1.5]:
		var motion := Motion.new()
		var state := {"position":{"x":0.,"z":0.},"velocity":{"x":6.,"z":0.}}
		motion.present(state,{},1,.01,scale)
		state.position.x = .1/scale
		var shown := motion.present(state,{},2,.01,scale)
		check(absf(shown.position.x*scale-.06)<.002,"presentation smoothing in tangent metres")
	var walk := Move.new()
	var explorer := Explorer.new()
	explorer.network_replica_mode = true
	var checked := 0
	var worst := 0.0
	for lunar in [false,true]:
		var map = Move.moon_floor.map if lunar else Move.earth_floor.map
		for lat: float in [0.,-46.,46.,75.,-89.99,89.99,90.,-90.,91.,-91.]:
			for lon: float in [0., 120., 180., -179.9999999]:
				var x: float = Moon.X + deg_to_rad(lon)*map.datum if lunar else deg_to_rad(lon)*Chart.PARALLEL
				var z: float = -deg_to_rad(lat)*map.datum if lunar else (Chart.LAT - deg_to_rad(lat))*Chart.SEA_R
				var axes: Basis = map.basis(x,z)
				var start: Vector3 = map.point(x,0.,z)
				var player := {"position":{"x":x,"y":0.,"z":z}}
				explorer._replica_east = Chart.east(0. if lunar else x)
				var up := Chart.direction(0.,0.) if lunar else Chart.direction(x,z)
				for yaw: float in [0.,.72,-1.82,PI]:
					var camera := explorer._compose_network_surface_view(up,yaw,0.)
					var right: Basis = axes*Move.earth_floor.map.anchor.transposed()*camera if lunar else map.anchor.transposed()*camera
					for kv: Vector2 in [Vector2.UP,Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT,Vector2(.6,.8)]:
						var intent := App.prepare_keyboard_wire_intent({"move_x":kv.x,"move_z":kv.y,"look_yaw":yaw,"jump_pressed":false,"sprint":false})
						var result := walk.apply_fixed_tick(player,1,intent,1./60.)
						check(result.success,"movement accepted " + str(result.get("error_code","")))
						if not result.success: continue
						var pos: Dictionary = result.details.player.position
						var delta: Vector3 = (map.point(pos.x,pos.y,pos.z)-start).slide(axes.y)
						var expected := (right.x*kv.x-right.z*kv.y)*Move.PLAYGROUND_WALK_SPEED_MPS/60.
						worst = maxf(worst,delta.distance_to(expected))
						checked += 1
				if absf(lat)==90.:
					var crossing: Vector3 = map.inverse_step(start-axes.z*signf(lat)*.1,axes)
					check(map.basis(crossing.x,crossing.z).x.dot(axes.x)>.999,"continuous meridian")
	explorer.free()
	Move.earth_floor = null
	Move.moon_floor = null
	_test_wire_checksums()
	print("MOVEMENT_CHART checked=", checked, " worst_step_error_m=", worst)
	check(checked == 1600 and worst < .00001,"each camera-relative stride matches speed and direction")
	print("EARTH_MOVEMENT_CHART_TEST ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)


# Regression: mapped key vectors and keyboard look_yaw must survive JSON wire
# round-trips with valid PlayerInputBatch checksums (prevents server rejecting
# movement batches with PLAYER_INPUT_BATCH_CHECKSUM_MISMATCH).
func _test_wire_checksums() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var seq := 1
	var batches_ok := 0
	var batches_bad := 0
	for px in [0.0, 2500000.0, 6990000.0, -8000000.0, 4300000.0]:
		for pz in [0.0, -4500000.0, 3500000.0]:
			for kv: Vector2 in [Vector2(0, 1), Vector2(1, 0), Vector2(-1, 0), Vector2(0, -1), Vector2(0.6, 0.8), Vector2(0.33, -0.71)]:
				for ky in range(8):
					var raw_yaw := float(ky) * 0.785398163397 + rng.randf_range(-0.3, 0.3) * 0.999999999
					var v: Vector2 = kv
					var intent := App.prepare_keyboard_wire_intent({
						"move_x": v.x, "move_z": v.y, "look_yaw": raw_yaw, "look_pitch": 0.0,
						"jump_pressed": false, "sprint": false,
						"delta_seconds": 0.0111 + rng.randf() * 0.02,
					})
					var inputs := []
					for j in range(3):
						inputs.append({
							"intent": intent,
							"input_sequence": seq, "client_tick": seq, "client_sent_at_ms": 1000 + seq,
							"operation_id": "operation/m7/a/input/1/%d" % seq,
						})
						seq += 1
					var b := InputBatch.create("input-batch/test-%d" % seq, "a", 1, inputs)
					# Exact transport serialization used by eg3_backend_multiplexer.gd: JSON.stringify(payload)
					var wire_text: String = JSON.stringify(b)
					var parsed = JSON.parse_string(wire_text)
					var res: Dictionary = InputBatch.validate(parsed)
					if bool(res.get("success", false)):
						batches_ok += 1
					else:
						batches_bad += 1
	print("MOVEMENT_WIRE_CHECKSUM batches_ok=", batches_ok, " bad=", batches_bad)
	check(batches_bad == 0 and batches_ok >= 600, "all keyboard input batches pass server checksum after real transport JSON round-trip")
