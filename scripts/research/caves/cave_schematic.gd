extends Control
## Compact 2D cross-section / plan schematic of the generated cave graph with a
## metric scale bar, drawn from generator centerlines and chamber descriptors.

var cave := {}
var mode := "profile" # "profile" (along main axis vs Y) or "plan" (top-down)
var axis_u := Vector3.RIGHT
var origin := Vector3.ZERO


func set_cave(cave_data: Dictionary) -> void:
	cave = cave_data
	var main: PackedVector3Array = cave.get("main_path", PackedVector3Array())
	origin = cave.get("bounds", AABB()).get_center()
	if cave.has("axis_u"):
		axis_u = cave["axis_u"]
	elif main.size() >= 2:
		var d := Vector3(main[main.size() - 1].x - main[0].x, 0.0, main[main.size() - 1].z - main[0].z)
		axis_u = d.normalized() if d.length_squared() > 0.1 else Vector3.RIGHT
	else:
		axis_u = Vector3.RIGHT
	queue_redraw()


func _to_uv(p: Vector3) -> Vector2:
	if mode == "profile":
		return Vector2((p - origin).dot(axis_u), p.y)
	var perp := Vector3(-axis_u.z, 0.0, axis_u.x)
	return Vector2((p - origin).dot(axis_u), (p - origin).dot(perp))


func _draw() -> void:
	var w := size.x
	var h := size.y
	draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), Color(0.07, 0.085, 0.11, 0.96))
	if cave.is_empty():
		draw_string(ThemeDB.fallback_font, Vector2(12, 24), "Схема появится после генерации", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.7, 0.75, 0.8))
		return

	var bounds: AABB = cave.bounds
	var margin := 18.0
	var pmin := Vector2(INF, INF)
	var pmax := Vector2(-INF, -INF)
	var all_pts := []
	for ch: Dictionary in cave.get("chambers", []):
		var c: Vector3 = ch.pos
		var r: Vector3 = ch.radii
		for dx in [-r.x, r.x]:
			for dy in [-r.y, r.y]:
				all_pts.append(_to_uv(c + Vector3(dx, dy, dx)))
	for p: PackedVector3Array in cave.get("passages", []):
		for pt in p:
			all_pts.append(_to_uv(pt))
	for e: Dictionary in cave.get("entrances", []):
		all_pts.append(_to_uv(e.surface_pos))
		all_pts.append(_to_uv(e.inside_start))
	if all_pts.is_empty():
		all_pts = [_to_uv(bounds.position), _to_uv(bounds.end)]
	for uv in all_pts:
		pmin = pmin.min(uv)
		pmax = pmax.max(uv)
	# Include surface height band.
	pmax.y += 4.0
	pmin.y -= 4.0
	var span := (pmax - pmin)
	span.x = maxf(span.x, 10.0)
	span.y = maxf(span.y, 10.0)
	var scale_f := minf((w - margin * 2.0) / span.x, (h - margin * 2.0 - 14.0) / span.y)
	var center_uv := (pmin + pmax) * 0.5
	var to_px := func(uv: Vector2) -> Vector2:
		var p := Vector2(w * 0.5, (h - 14.0) * 0.5) + (uv - center_uv) * Vector2(scale_f, -scale_f)
		return p

	# Surface profile line (brown fill down to bottom of frame).
	if mode == "profile" and cave.has("surface_profile"):
		var sp: PackedVector2Array = cave["surface_profile"]
		var poly := PackedVector2Array()
		for s in sp:
			poly.append(to_px.call(Vector2(s.x, s.y)))
		if poly.size() >= 2:
			var fill := poly.duplicate()
			fill.append(Vector2(fill[fill.size() - 1].x, h - 14.0))
			fill.append(Vector2(fill[0].x, h - 14.0))
			draw_colored_polygon(fill, Color(0.22, 0.18, 0.13, 0.85))
			draw_polyline(poly, Color(0.48, 0.62, 0.32), 1.5)

	# Passages (draw main path slightly brighter).
	for p: PackedVector3Array in cave.get("passages", []):
		var line := PackedVector2Array()
		var stride := maxi(1, p.size() / 160)
		for i in range(0, p.size(), stride):
			line.append(to_px.call(_to_uv(p[i])))
		if line.size() >= 2:
			draw_polyline(line, Color(0.45, 0.85, 0.80, 0.75), maxf(2.0, 3.2 * scale_f / 3.0))

	# Chambers ellipses.
	var font := ThemeDB.fallback_font
	for ch: Dictionary in cave.get("chambers", []):
		var c: Vector3 = ch.pos
		var r: Vector3 = ch.radii
		var poly := PackedVector2Array()
		for k in range(24):
			var a := TAU * float(k) / 24.0
			var local: Vector3
			if mode == "profile":
				local = Vector3(axis_u.x * cos(a) * r.x * 0.85, sin(a) * r.y, axis_u.z * cos(a) * r.x * 0.85)
			else:
				var perp := Vector3(-axis_u.z, 0.0, axis_u.x)
				local = axis_u * cos(a) * r.x + perp * sin(a) * r.z
			poly.append(to_px.call(_to_uv(c + local)))
		draw_colored_polygon(poly, Color(0.38, 0.78, 0.72, 0.55))

	# Entrances markers.
	for e: Dictionary in cave.get("entrances", []):
		var ep: Vector2 = to_px.call(_to_uv(e.surface_pos))
		draw_circle(ep, 3.5, Color(1.0, 0.82, 0.28))

	# Scale bar (nice round metres).
	var target_m := 40.0 / maxf(0.01, scale_f)
	var nice := 10.0
	for cand in [5.0, 10.0, 20.0, 25.0, 50.0, 100.0, 200.0]:
		if cand >= target_m * 0.6:
			nice = cand
			break
	var bar_px := nice * scale_f
	draw_line(Vector2(12, h - 10), Vector2(12 + bar_px, h - 10), Color(0.85, 0.9, 0.95), 2.0)
	draw_string(font, Vector2(16 + bar_px, h - 6), "%d м" % int(nice), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.85, 0.9, 0.95))
	var mode_label := "Профиль вдоль оси" if mode == "profile" else "План (вид сверху)"
	draw_string(font, Vector2(w - 128, 14), mode_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.72, 0.8, 0.9))
