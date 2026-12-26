extends SceneTree

const Surface = preload("res://scripts/research/lunar_flight/surface.gd")
const Dig = preload("res://scripts/world/earth/earth_dig_view.gd")
const R := Surface.MOON_RADIUS
var failed := false


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		printerr(label)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var s := Surface.new()
	root.add_child(s)
	s.setup()
	var dig := Dig.new()
	root.add_child(dig)
	dig.setup_moon(s)
	var ground := s.materials[0]
	var worst := 0.
	for seed_up: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN,
			Vector3.FORWARD, Vector3.BACK, Vector3(1.,1.,1.), Vector3(-1.,-.95,.8)]:
		var up := seed_up.normalized()
		var frame := Surface.surface_frame(up)
		check(frame.is_conformal() and frame.determinant() > .999, "invalid tangent frame")
		s.update_surface(frame, 1.7, 0., Vector3.RIGHT)
		var phases: PackedVector2Array = ground.get_shader_parameter("grid_phase")
		var bed: Vector3 = ground.get_shader_parameter("bed_phase")
		var weights: Vector3 = ground.get_shader_parameter("plane_weights")
		check(is_equal_approx(weights.x+weights.y+weights.z,1.), "blend weights")
		var roots := {}
		for i in s.rock_layers.size():
			if s.rock_layers[i].visible:
				roots[i] = s.rock_layers[i].material_override.get_shader_parameter("travel")
		check(roots.size() >= 4, "missing rocks")
		# Project the original point from the shifted nadir, including a long
		# step that used to reset the coordinate origin (>100 m).
		for step: float in [.04, 1.125, 109.]:
			var other := (up * R + (frame.x + frame.z * .4)*step).normalized()
			var next_frame := Surface.surface_frame(other)
			s.update_surface(next_frame, 1.7, 0., Vector3.RIGHT)
			var delta := (up-other)*R
			var now: Vector3 = ground.get_shader_parameter("bed_phase")
			check((now+delta-bed+Vector3.ONE*64.).posmod(128.).distance_to(Vector3.ONE*64.) < .00001, "bed drift")
			for i: int in roots:
				var layer := s.rock_layers[i]
				if not layer.visible:
					continue
				var axes: Basis = Surface.PLANES[i >> 2]
				var plane := Vector2(delta.dot(axes.x),delta.dot(axes.z))
				var span := s.spans[i%4]
				var root_now: Vector2 = layer.material_override.get_shader_parameter("travel")
				var error: Vector2 = (root_now+plane-roots[i]+Vector2.ONE*span*.5).posmod(span)-Vector2.ONE*span*.5
				check(error.length() < .00001, "scatter drift")
				var map: Basis = layer.material_override.get_shader_parameter("rock_map")
				var tangent := map * Vector3(plane.x,0.,plane.y)
				var corrected := tangent-map.y*(tangent.length_squared()/(2.*R*map.y.y))
				worst = maxf(worst,(next_frame * corrected - delta).length())
		s.update_surface(frame, 1.7, 0., Vector3.RIGHT)
		dig.project_moon(s,up*R)
		check(ground.get_shader_parameter("grid_phase") == phases, "path-dependent grid")
		check(ground.get_shader_parameter("bed_phase") == bed, "path-dependent texture")
		for key in [&"bed_phase",&"regional_phase",&"plane_weights",&"scatter_x",&"scatter_y",&"scatter_z"]:
			check(ground.get_shader_parameter(key) == dig._material.get_shader_parameter(key),"dig phase "+key)
	check(worst < .0001, "projected offset exceeds .1 mm")
	print("LUNAR_SURFACE_LOCK ", "FAIL" if failed else "PASS", " worst_m=",worst)
	s.free()
	dig.free()
	quit(1 if failed else 0)
