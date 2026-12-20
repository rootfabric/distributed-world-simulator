extends RefCounted
## Genotype v1. All positions in the inherited local frame are quantized to mm.
const Body = preload("../body_graph_v1.gd")
const LIMITS := {
	"rise": [50, 390], "fork": [22, 85], "turn": [80, 175],
	"buds": [1, 4], "wake": [1, 3], "blade": [85, 340], "width": [15, 115],
	"root": [95, 245], "pitch": [18, 76], "ripe": [4, 10], "span": [14, 32],
	"split": [0, 1]
}
const REGULATORY := ["rise", "fork", "turn", "blade", "width", "root", "pitch", "ripe", "span"]
const STRUCTURAL := ["buds", "wake", "split"]
const FOUNDERS := [
	[88, 78, 137, 3, 1, 272, 37, 185, 32, 5, 17, 0],
	[355, 52, 114, 2, 2, 196, 88, 185, 55, 7, 29, 1],
	[155, 66, 145, 3, 1, 155, 74, 128, 62, 6, 23, 1],
	[283, 28, 98, 2, 1, 315, 23, 225, 24, 5, 20, 0]
]

static func founder(line: int) -> Dictionary:
	var genome := {"version": 1}
	var i := 0
	for key in LIMITS:
		genome[key] = FOUNDERS[line][i]
		i += 1
	return genome

static func valid(g: Dictionary) -> bool:
	if g.get("version") != 1 or g.size() != LIMITS.size() + 1:
		return false
	for key in LIMITS:
		if not g.get(key) is int or g[key] < LIMITS[key][0] or g[key] > LIMITS[key][1]:
			return false
	return 1 + 5 * 8 + 4 * 4 + (5 - g.wake) * g.buds * (4 + 5 * (1 + g.split)) <= 256

static func inherit_genes(g: Dictionary, roll: int, mode: String) -> Dictionary:
	if mode == "off" or roll % 5 != 0:
		return g
	var loci: Array = STRUCTURAL if mode == "structural" and roll % 3 == 0 else REGULATORY
	var key: String = loci[(roll / 17) % loci.size()]
	var low: int = LIMITS[key][0]
	var high: int = LIMITS[key][1]
	var change := maxi(1, (high - low) / 8) * (1 if roll % 2 else -1)
	var child := g.duplicate()
	child[key] = clampi(g[key] + change, low, high)
	if child[key] == g[key]:
		child[key] -= change
	return child if valid(child) else g

static func xyz(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])

static func axis(up: Vector3, azimuth: float, tilt: float) -> Vector3:
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.91 else Vector3.FORWARD).normalized()
	return up.rotated(side.rotated(up, azimuth), deg_to_rad(tilt)).normalized()

static func extend(body: Array, parent: int, role: String, delta: Vector3, radius: int, area := 0) -> int:
	var origin: Array = body[parent].end_mm
	var end := (xyz(origin) + delta).round()
	# Deflect a descending aerial axis along the ground, retaining its length.
	if role != "absorber" and end.y < 10:
		var dy: float = 10 - origin[1]
		var horizontal := Vector3(delta.x,0,delta.z).normalized()
		end = (xyz(origin) + horizontal * sqrt(maxf(0,delta.length_squared()-dy*dy))).round()
		end.y = 10
	var m := {"id": "m%06d" % body.size(), "parent": body[parent].id, "role": role,
		"start_mm": origin, "end_mm": [int(end.x), int(end.y), int(end.z)],
		"radius_mm": radius, "area_mm2": area, "reach_mm": 100 if role == "absorber" else 0}
	m.cost = Body.cost(m)
	body.append(m)
	return body.size() - 1

static func leaves(body: Array, tip: int, direction: Vector3, g: Dictionary, angle: float) -> void:
	for j in 3:
		var needle := axis(direction, angle + (j - 1) * 2.1, 24 if j == 1 else 69)
		needle.y = maxf(-0.42, needle.y)
		extend(body, tip, "collector", needle.normalized() * g.blade, 1, g.blade * g.width * 2 / 3)

## Append a new cohort each step. Lateral tips keep growing after apical retirement.
static func compile(g: Dictionary) -> Array:
	if not valid(g):
		return []
	var body := [Body.root()]
	var stages := [measure(body, 0)]
	var stem := 0
	var heading := Vector3.UP
	var roots := [0, 0, 0, 0]
	var tips := []
	for age in range(1, 6):
		var angle := deg_to_rad(age * g.turn)
		for j in roots.size():
			var radial := axis(Vector3.DOWN, j * PI * 0.5 + sin(age + j) * 0.39, g.pitch)
			roots[j] = extend(body, roots[j], "absorber", radial * g.root, 3 if age < 3 else 2)
			extend(body, roots[j], "absorber", axis(radial, angle, 53) * 104, 1)
		if age <= 4:
			heading = (axis(heading, angle, 11) + Vector3.UP * 0.48).normalized()
			stem = extend(body, stem, "support", heading * g.rise, 7 - age)
			leaves(body, stem, heading, g, angle)
			if age >= g.wake:
				for j in g.buds:
					var d := axis(heading, angle + TAU * j / g.buds, g.fork)
					var tip := extend(body, stem, "support", d * (125 + g.rise * 0.5), 3)
					leaves(body, tip, d, g, angle + j)
					tips.append([tip, d])
		else:
			for pair in tips:
				for j in 1 + g.split:
					var d := (axis(pair[1], angle + j * PI, 36) + Vector3.UP * 0.48).normalized()
					var tip := extend(body, pair[0], "support", d * (98 + g.rise * 0.38), 2)
					leaves(body, tip, d, g, j + angle)
					extend(body, tip, "reproductive", d * 65 + Vector3.UP * 70, 1)
		stages.append(measure(body, age))
	if Body.validate(body) != "":
		return []
	return stages

static func measure(body: Array, age: int) -> Dictionary:
	var m := {"body": body.duplicate(), "area": 0, "depth": 0, "reach": 0, "height": 0,
		"radius": 0, "volume": 0, "cost": 0, "order": 0, "angles": [0, 0, 0, 0],
		"stage": age, "shadows": []}
	var tissue := 0
	var order := {"m000000": 0}
	var previous := ""
	var bottom := 10000
	for part in body:
		var p := xyz(part.end_mm)
		var radius := roundi(Vector2(p.x, p.z).length())
		tissue += part.cost.material_mg
		if part.role == "support":
			var axial := previous == "absorber"
			order[part.id] = order[part.parent] + (0 if axial else 1)
			m.order = maxi(m.order, order[part.id])
		previous = part.role
		if part.role == "absorber":
			m.depth = maxi(m.depth, -int(p.y))
			m.reach = maxi(m.reach, radius + part.reach_mm)
		if part.role != "collector":
			continue
		var d := (p - xyz(part.start_mm)).normalized()
		m.angles[clampi(int((d.y + 1) * 2), 0, 3)] += 1
		m.radius = maxi(m.radius, radius)
		m.area += part.area_mm2
		bottom = mini(bottom, int(p.y))
		m.height = maxi(m.height, int(p.y))
		# Projection onto the field also depends on the rooting orientation.
		m.shadows.append([int(p.x), int(p.z), roundi(part.area_mm2 * (1.0 - 0.55 * absf(d.y))), int(p.y)])
	m.volume = roundi(PI * m.radius * m.radius * maxi(0, m.height - bottom))
	# LAB dry-matter conversion from prototype density, plus transport overhead.
	m.cost = ceili(tissue / 5400.0) + int(m.height / 170)
	return m
