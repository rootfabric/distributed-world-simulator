extends SceneTree

# Regression test for spectator grass/tree sliding far from spawn.
# The scatter grid is anchored in body coordinates. Compare the local
# displacement after transforming a cell through the actual tangent inverse.
const SurfaceScript := preload("res://scripts/research/earth_flight/surface.gd")
const R := 6371000.0
var failed := false

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true

func _initialize() -> void:
	_run.call_deferred()

static func _fract_centred(u: Vector2) -> Vector2:
	return u - u.floor() - Vector2(0.5, 0.5)

func _run() -> void:
	var s = SurfaceScript.new()
	s.setup(Environment.new(), true)
	check(s.cover != null, "cover exists")
	var spawn_up := Vector3(0.680111, 0.726790, -0.096047).normalized()
	var spawn_east := Vector3.UP.cross(spawn_up).normalized()
	var spawn_north := spawn_up.cross(spawn_east).normalized()
	# Camera ~5000 km from spawn, moving along its local frame directions.
	var cur_up := spawn_up.rotated(spawn_east, 5000000.0 / R).normalized()
	var span := 32.0
	var inst := Vector2.ZERO
	var prev_local := Vector2.ZERO
	var prev_legacy := Vector2.ZERO
	var max_new_err_m := 0.0
	var max_legacy_err_m := 0.0
	for step_i in range(40):
		var e := Vector3.UP.cross(cur_up).normalized()
		var frame := Basis(e, cur_up, e.cross(cur_up))
		var step_local := Vector2(0.35, -0.25).normalized() * 0.04
		if step_i > 0:
			cur_up = (cur_up * R + (frame.x * step_local.x + frame.z * step_local.y)).normalized()
			e = Vector3.UP.cross(cur_up).normalized()
			frame = Basis(e, cur_up, e.cross(cur_up))
		var delta := (cur_up - spawn_up) * R
		var legacy := Vector2(delta.dot(spawn_east), -delta.dot(spawn_north))
		s.update_surface(frame, 2.0, 100.0, Vector3.UP, legacy)
		var tv: Vector2 = s.cover_travel
		if step_i == 0:
			prev_local = tv
			prev_legacy = legacy
			inst = (tv / span + Vector2(0.2, 0.2)) * span
		var dp_new := (_fract_centred(inst / span - tv / span + Vector2(0.5, 0.5)) - _fract_centred(inst / span - prev_local / span + Vector2(0.5, 0.5))) * span
		var dp_legacy := (_fract_centred(inst / span - legacy / span + Vector2(0.5, 0.5)) - _fract_centred(inst / span - prev_legacy / span + Vector2(0.5, 0.5))) * span
		if step_i > 0:
			max_new_err_m = maxf(max_new_err_m, (s.cover_to_local * dp_new + step_local).length())
			max_legacy_err_m = maxf(max_legacy_err_m, (dp_legacy + step_local).length())
		prev_local = tv
		prev_legacy = legacy
	var saved: Vector2 = s.cover_travel
	for up in [-cur_up, Vector3.UP, Vector3.DOWN, cur_up]:
		var tangent: Vector3 = up.cross(Vector3.RIGHT).normalized()
		s.update_surface(Basis(tangent, up, tangent.cross(up)), 2., 100., Vector3.UP, Vector2.ZERO)
		check(s.cover_to_local.is_finite(), "finite polar transform")
	check(saved == s.cover_travel, "same cells after antipodal detour")
	print("COVER_TRAVEL step error (new) = ", max_new_err_m, " m, legacy = ", max_legacy_err_m, " m")
	check(max_new_err_m < 0.001, "cover_travel pins grass/tree positions to ground")
	check(max_legacy_err_m > 0.001, "legacy travel slides cover (non-vacuous control)")
	s.free()
	print("EARTH_COVER_TRAVEL_TEST ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
