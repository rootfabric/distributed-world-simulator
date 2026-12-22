extends RefCounted

# The command starts a local presentation clock. Neither the carry graph nor
# the network pose is modified, and a handoff immediately ends this stroke.
const IMPACT_MS := 240
const CYCLE_MS := 650
var _start_ms := -CYCLE_MS


func swing(elapsed_ms: int = 0) -> void:
	_start_ms = Time.get_ticks_msec() - maxi(0, elapsed_ms)


func reset() -> void:
	_start_ms = -CYCLE_MS


func apply(pose: Dictionary) -> Dictionary:
	if pose.get("grip") != "shovel":
		reset()
		return pose
	var elapsed := Time.get_ticks_msec() - _start_ms
	if elapsed >= CYCLE_MS:
		return pose
	var sample := pose.duplicate()
	sample["shovel_ms"] = elapsed
	return sample


static func stance(ms: int) -> float:
	return smoothstep(0, IMPACT_MS, ms) * (1.0 - smoothstep(IMPACT_MS, 530, ms))


static func thrust(ms: int) -> float:
	return smoothstep(100, IMPACT_MS, ms) * (1.0 - smoothstep(IMPACT_MS, 480, ms))


static func sample(carry: Vector3, pitch: float, ms: int) -> Transform3D:
	var lift := smoothstep(0, 100, ms) * (1.0 - smoothstep(100, IMPACT_MS, ms))
	var dig := thrust(ms)
	var scoop := smoothstep(IMPACT_MS, 460, ms) * (1.0 - smoothstep(460, CYCLE_MS, ms))
	# The blade is on local +X. Keep the shaft beside the sight line when
	# looking down, including the ready pose between consecutive strokes.
	var ready := maxf(smoothstep(0.22, 0.56, -pitch), minf(1.0, lift + dig + scoop))
	var offset := carry.lerp(Vector3(-0.22, -0.14, 0.40), ready)
	offset += Vector3(-0.02, 0.14, -0.05) * lift
	offset += Vector3(0.01, -0.16, 0.02) * dig
	offset += Vector3(-0.02, 0.02, 0.03) * scoop
	var yaw := lerpf(-0.31, -1.58, ready) + 0.07 * dig - 0.22 * scoop
	var tilt := lerpf(-0.12, -0.74, ready) + 0.25 * lift - 0.51 * dig + 0.32 * scoop
	var facing := Basis(Vector3.UP, yaw) * Basis(Vector3.BACK, tilt)
	return Transform3D(facing, offset)
