extends RefCounted
## One FABRIC graph per damaged trunk. Positions are metres above the root.
const Graph = preload("res://scripts/research/fabric_planet/fracture_graph.gd")
const Crash = preload("res://scripts/research/fabric_planet/crash_material.gd")
const Parts = preload("res://scripts/research/fabric_planet/workshop_parts.gd")
const Grove = preload("res://scripts/world/earth/earth_grove.gd")
const TOOL_J := preload("res://scripts/world/earth/earth_tower_row.gd").TOOL_J
const LIGHT_J := TOOL_J * 0.25
const BAND := 0.5
var law := Crash.profile(Crash.Kind.TIMBER) as Crash
var graph := Graph.new()
var ids := []
var step: float
var cut := 0.0
var detached_kg := 0.0
var stump_kg := 0.0
var log_center := 0.0
var total_kg := 0.0


static func radius(pose: Transform3D) -> float:
	return pose.basis.x.length() * 0.037


static func length_m(pose: Transform3D) -> float:
	return pose.basis.y.length() * 0.78


func _init(tree: Dictionary) -> void:
	var stock := "oak" if tree.group == Grove.OAK else "pine"
	var rho: float = Parts.STOCK[stock][0]
	var length := length_m(tree.pose)
	var count := roundi(length / BAND)
	step = length / count
	var base := radius(tree.pose)
	for i in count:
		var y := (i + 0.5) * step
		var r := base * (1.0 - 0.65 * y / length)
		var kg := PI * r * r * step * rho
		total_kg += kg
		var id := graph.add_part(Vector3.UP * y, kg)
		ids.append(id)
		if i == 0:
			continue
		var h := i * step
		var section := base * (1.0 - 0.65 * h / length)
		# Convert specific work J/kg to interface work J/m² for a local band.
		var limit := law.tear * rho * step
		graph.connect_parts(id - 1, id, Vector3.UP * h, Vector3.UP, PI * section * section,
			{"opening":limit, "shear":limit * 1.25, "grain":0.0})


func seam(height: float) -> int:
	return clampi(roundi(height / step), 1, ids.size() - 1) - 1


func state(index: int) -> Dictionary:
	var edge: Dictionary = graph.bonds[index]
	var work: float = edge.damage * law.tear
	var stage := "Целый ствол"
	if edge.damage >= 1:
		stage = "Разрыв"
	elif work >= law.bend:
		stage = "Излом волокон"
	elif work >= law.dent:
		stage = "Смятие"
	return {"stage":stage, "work":work, "height":edge.point.y, "damage":edge.damage}


func strike(height: float, joules: float) -> Dictionary:
	if cut > 0 or not is_finite(joules) or joules <= 0 or not is_finite(height):
		return {}
	var index := seam(height)
	var edge: Dictionary = graph.bonds[index]
	# A transverse wedge opens exactly the nearest cross section.
	var result := graph.load_front(ids, edge.point, Vector3.UP, joules)
	if result.groups.size() == 2:
		cut = edge.point.y
		for group in result.groups:
			var rooted: bool = group.has(0)
			for id in group:
				if rooted:
					stump_kg += graph.parts[id].kg
				else:
					var part: Dictionary = graph.parts[id]
					detached_kg += part.kg
					log_center += part.center.y * part.kg
		log_center /= detached_kg
	return state(index)
