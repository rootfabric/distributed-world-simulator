extends SceneTree

# Verifies that keyboard intent after map_key_vector_to_planar advances the body
# on EarthChart along the camera-relative key direction everywhere on Earth
# (including antipodal regions and multiple longitude wraps, where the legacy
# mapping skews by 30-180 degrees), while leaving look_yaw untouched.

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

func _server_direction(move_x: float, move_z: float, look_yaw: float) -> Vector2:
	# Exact formula of player_movement_service.gd.
	var basis := Basis(Vector3.UP, look_yaw)
	var right := basis.x.normalized()
	var forward := (-basis.z).normalized()
	var direction := right * move_x + forward * move_z
	if direction.length_squared() > 1.0:
		direction = direction.normalized()
	return Vector2(direction.x, direction.z)

func _test() -> void:
	var sites: Array[Vector2] = []
	# Various longitudes (x) and latitudes (z), including far past the old 6.37 Mm wrap.
	for x_m in [-24.0e6, -14.0e6, -7.3e6, -2.0e6, 0.0, 2.5e6, 6.99e6, 9.5e6, 17.0e6, 29.0e6]:
		for z_m in [-11.0e6, -4.2e6, -1.0e6, 0.0, 3.3e6, 8.8e6, 15.5e6]:
			sites.append(Vector2(x_m, z_m))
	var min_dot := 1.0
	var worst_deg := 0.0
	var checked := 0
	for s in sites:
		for ky in range(12):
			var yaw := float(ky) * TAU / 12.0
			var dir0 := Chart.direction(s.x, s.y).normalized()
			var east_l := Vector3.UP.cross(dir0).normalized()
			var north_l := dir0.cross(east_l).normalized()
			var cam_fwd := (Basis(dir0, yaw) * north_l).normalized()
			var cam_right := cam_fwd.cross(dir0).normalized()
			for kv: Vector2 in [Vector2(0, 1), Vector2(1, 0), Vector2(0, -1), Vector2(-1, 0), Vector2(0.6, 0.8)]:
				var expected := (cam_right * kv.x + cam_fwd * kv.y).normalized()
				var mapped: Vector2 = App.map_key_vector_to_planar(s.x, s.y, kv, yaw)
				var dir2d := _server_direction(mapped.x, mapped.y, yaw)
				# Advance planar M3 position by a small step and map back to sphere.
				var step := 1.0
				var x1: float = s.x + dir2d.x * step
				var z1: float = s.y + dir2d.y * step
				var dir1 := Chart.direction(x1, z1).normalized()
				var d3 := (dir1 - dir0) - dir0 * (dir1 - dir0).dot(dir0)
				check(d3.length_squared() > 1e-20, "nonzero spherical movement")
				var moved := d3.normalized()
				var d := clampf(moved.dot(expected), -1.0, 1.0)
				min_dot = minf(min_dot, d)
				worst_deg = maxf(worst_deg, rad_to_deg(acos(d)))
				checked += 1
	# Zero key vector stays zero.
	var zero_k: Vector2 = App.map_key_vector_to_planar(1.2e6, 3.4e6, Vector2.ZERO, 0.7)
	check(zero_k.length_squared() < 1e-12, "zero key stays zero")
	_test_wire_checksums()
	print("MOVEMENT_CHART checked=", checked, " worst_angle_deg=", worst_deg, " min_dot=", min_dot)
	check(worst_deg < 0.5, "key direction follows camera heading within 0.5 deg everywhere")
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
					var v: Vector2 = App.map_key_vector_to_planar(px, pz, kv, raw_yaw)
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
