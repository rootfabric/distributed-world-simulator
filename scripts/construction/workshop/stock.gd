extends RefCounted

# A finish is purely visual. Legacy blueprints infer stock once, before
# the first repaint. Explicit stock always survives rotation and capture.
const Crash = preload("res://scripts/research/fabric_planet/crash_material.gd")
const IDS := ["steel","sheet","aluminum","wood","glass","rubber","brick","concrete","stone"]
const TITLES := ["Сталь","Лист","Сплав","Дерево","Стекло","Резина","Кирпич","Бетон","Камень"]
const KINDS := [Crash.Kind.FRAME,Crash.Kind.SHEET,Crash.Kind.ALLOY,Crash.Kind.TIMBER,Crash.Kind.GLAZING,Crash.Kind.MOUNT]
const DENSITY := [7850,7850,2700,650,2500,1100,1800,2400,2650]


static func inferred(color: String) -> String:
	match color:
		"timber","oak","deck": return "wood"
		"trim","zinc": return "aluminum"
		"lens","charge": return "glass"
		"rubber": return "rubber"
		"frame": return "steel"
		_: return "sheet"


static func of(p: Array) -> String:
	return p[10] if p.size()>10 else inferred(p[7])


static func assign(p: Array,id: String) -> void:
	if p.size()==9:
		p.append("xy")
	if p.size()==10:
		p.append(id)
	else:
		p[10] = id


static func profile(id: String):
	# Brittle stock in a workshop module uses the same J/kg interface.
	# Keep deflection small until a block chips off.
	match id:
		"brick": return Crash.new("Кирпич",18,43,78,.001,30,.10,.08)
		"concrete": return Crash.new("Бетон",33,68,140,.001,30,.08,.06)
		"stone": return Crash.new("Камень",42,82,158,.001,30,.06,.04)
	return Crash.profile(KINDS[IDS.find(id)])


static func shade(m: StandardMaterial3D,id: String) -> void:
	m.metallic = .54 if id in ["steel","sheet","aluminum"] else 0.
	m.roughness = [.38,.48,.27,.86,.13,.94,.92,.86,.9][IDS.find(id)]
	if id=="glass":
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color.a = .48


# Work is cumulative (J/kg). Bound the mass of the local impact zone for
# playability, rather than accelerating an entire wall or an individual pixel.
# Each state is immutable so copies and undo snapshots never share mutations.
static func impact(item: Array,prior: Dictionary,normal: Vector3,joules: float) -> Dictionary:
	var id: String = item[4] if item.size()>4 else inferred(item[1])
	var law = profile(id)
	var box: AABB = item[0]
	var mass := clampf(box.get_volume()*DENSITY[IDS.find(id)],16.,40.)
	var work := int(prior.get("work",0))+roundi(joules/mass)
	var state := {"work":work,"material":id,"stage":"intact"}
	if work>=law.tear:
		state.stage = "broken"
	elif work>=law.dent:
		state.stage = "bent" if work>=law.bend else "dented"
		var axis := normal.abs().max_axis_index()
		var ratio := clampf((work-law.dent)/(law.tear-law.dent),0.,1.)
		var width := roundi(box.size[axis]*100)
		var depth := clampi(roundi(width*(.035+ratio*law.crush*.5)),1,maxi(1,width/2))
		state["axis"] = axis
		var cuts: Array = prior.get("cuts",[0,0,0,0,0,0]).duplicate()
		var face := axis if normal[axis]>0 else axis+3
		cuts[face] = mini(width-1-cuts[(face+3)%6],depth)
		state["cuts"] = cuts
		state["depth"] = cuts[face]*(1 if normal[axis]>0 else -1)
	return state


static func compressed(item: Array,state: Dictionary) -> AABB:
	var box: AABB = item[0]
	if not state.has("cuts"):
		return box
	for axis in 3:
		box.position[axis] += state.cuts[axis+3]*.01
		box.size[axis] -= (state.cuts[axis]+state.cuts[axis+3])*.01
	# CylinderShape3D has a single radius. Both radial spans must agree.
	if item.size()>3 and item[2]=="cylinder":
		var height: int = item[3].y.abs().max_axis_index()
		var a := (height+1)%3
		var b := (height+2)%3
		var other := a if box.size[a]>box.size[b] else b
		var amount := absf(box.size[a]-box.size[b])
		box.position[other] += amount*.5
		box.size[other] -= amount
	return box
