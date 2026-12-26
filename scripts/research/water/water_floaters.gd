extends RefCounted
## Deterministic pontoon buoyancy and current transport for floating bodies in the Stage 0 lab.
## Every pontoon queries the water surface of its own vertical interval in the water solver,
## so bodies in dry caves beneath a lake never receive buoyancy from the lake above.

class Body extends RefCounted:
	var id := 0
	var label := ""
	var pos := Vector3.ZERO
	var vel := Vector3.ZERO
	var half_size := Vector3(0.45, 0.35, 0.45)
	var mass_kg := 40.0
	var volume_m3 := 0.3
	var color := Color(0.95, 0.6, 0.2, 1.0)
	var start_pos := Vector3.ZERO
	var max_displacement_m := 0.0
	var submerged_ratio_avg := 0.0

var water = null
var bodies: Array = [] # Array of Body
var _next_id := 1
var water_density := 1000.0

func setup(water_ref) -> void:
	water = water_ref
	water_density = float(water.water_density)

func add_body(pos: Vector3, half_size: Vector3, density_kg_m3: float, label := "", color := Color(0.95, 0.55, 0.2, 1.0)) -> Body:
	var b := Body.new()
	b.id = _next_id
	_next_id += 1
	b.label = label if not label.is_empty() else ("Тело %d" % b.id)
	b.half_size = half_size
	b.volume_m3 = (half_size.x * 2.0) * (half_size.y * 2.0) * (half_size.z * 2.0)
	b.mass_kg = density_kg_m3 * b.volume_m3
	b.pos = pos
	b.start_pos = pos
	b.color = color
	bodies.append(b)
	return b

func clear() -> void:
	bodies.clear()

func step(dt: float) -> void:
	if water == null or dt <= 0.0:
		return
	var g := float(water.gravity)
	var hs_list := []
	for b in bodies:
		var body: Body = b
		var v_pont := body.volume_m3 / 8.0
		# Sphere-equivalent radius per pontoon for smooth volume-segment submersion (IWS formula form).
		var r_pont := pow(3.0 * v_pont / (4.0 * PI), 1.0 / 3.0)
		var f_total := Vector3(0.0, -body.mass_kg * g, 0.0)
		var f_cob_sum := Vector3.ZERO
		var f_buoy_sum := 0.0
		var frac_sum := 0.0
		# 8 pontoons inside hull volume.
		for ix in [-0.5, 0.5]:
			for iy in [-0.5, 0.5]:
				for iz in [-0.5, 0.5]:
					var off := Vector3(ix * body.half_size.x * 1.6, iy * body.half_size.y * 1.4, iz * body.half_size.z * 1.6)
					var wp: Vector3 = body.pos + off
					var sm: Dictionary = water.pontoon_submersion(wp, r_pont)
					var frac := float(sm["fraction"])
					if frac > 0.0001:
						frac_sum += frac
						var fb := water_density * g * v_pont * frac
						f_total.y += fb
						f_cob_sum += Vector3(0.0, fb, 0.0) * 0.0
						# Drag relative to water flow velocity at pontoon (implicit / clamped for stability).
						var u: Vector3 = Vector3.ZERO
						if int(sm["slot"]) >= 0:
							u = water.s_flow[int(sm["slot"])]
						var v_rel: Vector3 = body.vel - u
						var speed := v_rel.length()
						# Linear + quadratic drag scaled by submerged fraction.
						var k_drag := (25.0 * frac + 6.0 * speed * frac) * body.volume_m3
						var drag_f := -v_rel * k_drag
						# Clamp impulse to not reverse relative velocity.
						var max_f := body.mass_kg * maxf(0.1, speed) / maxf(dt, 1e-4) * 0.9 * frac
						if drag_f.length() > max_f and max_f > 0.0:
							drag_f = drag_f.normalized() * max_f
						f_total += drag_f
		body.submerged_ratio_avg = frac_sum / 8.0

		# Integrate velocity and position (upright bodies; orientation stability by hydrostatic CoB is implicit).
		body.vel += (f_total / maxf(body.mass_kg, 1.0)) * dt
		# Global max fall speed guard in water.
		if body.vel.y < -18.0:
			body.vel.y = -18.0
		var new_pos: Vector3 = body.pos + body.vel * dt

		# SDF collision against rock (field.open_distance: > 0 free air, < 0 rock).
		# Sample hull support points: bottom corners/center and side midpoints.
		var probes := [
			Vector3(0, -body.half_size.y, 0),
			Vector3(-body.half_size.x, -body.half_size.y, -body.half_size.z),
			Vector3(body.half_size.x, -body.half_size.y, -body.half_size.z),
			Vector3(-body.half_size.x, -body.half_size.y, body.half_size.z),
			Vector3(body.half_size.x, -body.half_size.y, body.half_size.z),
			Vector3(-body.half_size.x, 0, 0), Vector3(body.half_size.x, 0, 0),
			Vector3(0, 0, -body.half_size.z), Vector3(0, 0, body.half_size.z),
			Vector3(0, body.half_size.y, 0),
		]
		for iter in 3:
			var push := Vector3.ZERO
			var hits := 0
			for pr in probes:
				var p: Vector3 = new_pos + (pr as Vector3)
				var d: float = water.field.open_distance(p)
				if d < 0.0:
					# Gradient of open_distance points into free space (direction to escape rock).
					var eps := 0.05
					var gx: float = water.field.open_distance(p + Vector3(eps, 0, 0)) - water.field.open_distance(p - Vector3(eps, 0, 0))
					var gy: float = water.field.open_distance(p + Vector3(0, eps, 0)) - water.field.open_distance(p - Vector3(0, eps, 0))
					var gz: float = water.field.open_distance(p + Vector3(0, 0, eps)) - water.field.open_distance(p - Vector3(0, 0, eps))
					var n := Vector3(gx, gy, gz)
					if n.length_squared() < 1e-10:
						n = Vector3.UP
					else:
						n = n.normalized()
					push += n * (-d + 0.005)
					hits += 1
					if body.vel.dot(n) < 0.0:
						var vn := body.vel.dot(n)
						body.vel -= n * vn * 1.05 # Slight damping, no bounce amplification.
						# Tangential friction on rock.
						body.vel *= 0.94
			if hits == 0:
				break
			new_pos += push / float(hits)

		body.pos = new_pos
		var disp := Vector2(body.pos.x - body.start_pos.x, body.pos.z - body.start_pos.z).length()
		if disp > body.max_displacement_m:
			body.max_displacement_m = disp
