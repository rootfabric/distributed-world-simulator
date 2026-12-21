extends RefCounted
## Event-driven reduction of internal parts. No nodes or time steps per layer.
const Spec = preload("crash_material.gd")
const Joint := ["Авто","Сварка","Болты","Клей"]
const Pressure := [220,120,320]
const GLASS_LIMIT := 55.0
const INSERT := 42.0
const STROKE := 0.115
const RECIPES := {
	"wheel":["liner","air","rim","hub","shaft","damper"],
	"panel":["skin","insulation","rib"],
	"pane":["glass","seal"],
	"bumper":["cover","insert","beam"],
	"strut":["foot","damper"],
	"plain":["solid"]
}
# The input bill of materials is reduced to a few coefficients per external
# part. Extra equal crush plies are added in series at compile time only.
const COEFFICIENTS := {
	"liner":{"stroke_factor":1.0}, "air":{"burst":85.0}, "rim":{"rim_limit":32.0},
	"hub":{"hub_capacity":12.0}, "shaft":{"axle_capacity":18.0,"axle_limit":52.0},
	"damper":{"travel":STROKE,"damping":13.0},
	"skin":{"face_limit":6.0}, "rib":{"transfer":0.08},
	"glass":{"fracture":GLASS_LIMIT}, "seal":{"seal_limit":9.0},
	"insert":{"insert_limit":INSERT,"insert_travel":0.085},
	"cover":{"axial":1.0}, "beam":{"transfer":0.08},
	"foot":{"travel":0.045,"damping":8.0}, "solid":{"transfer":0.08}
}
var plies := 4
var pressure := 220
var joint_mode := 0
var records := []
var moving := {}
var panes := []
var bumpers := []
var wheels := []
var pending := []
var nodes := 0
var original := 0
var visits := 0
var repairs := 0
var leaks := 0
var cracked := 0
var shattered := 0
var shards := 0
var stop_hits := 0
var peak_travel := 0.0
var peak_core := 0.0
var peak_hub := 0.0
var peak_axle := 0.0
var spent := 0.0
var break_modes := [0,0,0,0]


func _recipe(p: Dictionary) -> String:
	if p.style=="wheel":
		return "wheel"
	if p.style=="bumper":
		return "bumper"
	if p.style=="pad":
		return "strut"
	if p.material==Spec.Kind.SHEET:
		return "panel"
	if p.material==Spec.Kind.GLAZING:
		return "pane"
	return "plain"


func _bake(r: Dictionary, p: Dictionary) -> void:
	var recipe: Array = RECIPES[r.kind]
	for component in recipe:
		if component=="insulation":
			var thickness: float = p.size[p.size.min_axis_index()]
			var unit := clampf(thickness*110.0,9,26)/plies
			r.capacity = 0.0
			for i in plies:
				r.capacity += unit
			nodes += plies
		else:
			for key in COEFFICIENTS[component]:
				r[key] = r.get(key,0.0)+COEFFICIENTS[component][key]
			nodes += 1


func compile(stock: RefCounted, cells: Dictionary) -> void:
	original = stock.parts.size()
	for id in original:
		var p: Dictionary = stock.parts[id]
		var kind := _recipe(p)
		var joint := joint_mode
		if not joint:
			joint = 3 if kind=="pane" else (2 if kind in ["wheel","bumper","strut"] or p.style in ["door","fan","grip"] else 1)
		var axis := Vector3.ZERO
		if p.parent>=0:
			axis = (p.at-stock.parts[p.parent].at).normalized()
		var rec := {"kind":kind,"joint":joint,"axis":axis,"pane":-1,"stroke":0.0,
			"velocity":0.0,"camber":0.0,"slip":0.0,"glass":0.0,"gone":false,
			"core":0.0,"skin":0.0,"insert":0.0,"hub":0.0,"shaft":0.0,"pressure":0}
		_bake(rec,p)
		match kind:
			"wheel":
				wheels.append(id)
				rec.pressure = pressure
				var tyre: Dictionary = cells[id].tyre
				tyre.compliance *= clampf(sqrt(220.0/pressure),0.7,1.5)
				tyre.reserve = pressure/220.0
				tyre.stroke = minf(0.98,tyre.stroke*sqrt(220.0/pressure)*rec.stroke_factor)
				# Gas work rises with pressure even when the available stroke falls.
				tyre.reserve *= sqrt(pressure/220.0)
			"pane": panes.append(id)
			"bumper": bumpers.append(id)
		records.append(rec)
	# Cache a short load path to adjacent glazing. No all-pairs search on impact.
	for id in original:
		var r: Dictionary = records[id]
		if r.kind=="pane" or not panes:
			continue
		var best: float = stock.span*0.56
		for pane in panes:
			var dist: float = stock.parts[id].at.distance_to(stock.parts[pane].at)
			if dist<best:
				best = dist
				r.pane = pane


func _damper(id: int, q: float, normal: Vector3) -> float:
	var r: Dictionary = records[id]
	var axial := maxf(normal.y,0.0)
	var limit: float = r.travel
	var capacity: float = r.damping
	var demand := q*axial*axial
	var used := minf(demand,capacity*maxf(0.0,1.0-pow(r.stroke/limit,2)))
	if used>0.0:
		r.stroke = minf(limit,sqrt(r.stroke*r.stroke+limit*limit*used/capacity))
		r.velocity = 0.0
		peak_travel = maxf(peak_travel,r.stroke)
		moving[id] = true
	if demand>used+0.001:
		stop_hits += 1
	return q-used


func advance(dt: float, place: Callable) -> void:
	for id in moving.keys():
		var r: Dictionary = records[id]
		var w := 14.0
		var c: float = r.velocity+r.stroke*w
		r.stroke = (r.stroke+c*dt)*exp(-w*dt)
		r.velocity = (r.velocity-w*dt*c)*exp(-w*dt)
		if r.stroke<0.0002:
			r.stroke = 0.0
			r.velocity = 0.0
			moving.erase(id)
		place.call(id)


func release(id: int) -> void:
	if id<original:
		moving.erase(id)
		records[id].stroke = 0.0
		records[id].velocity = 0.0


func _glass(id: int, q: float) -> void:
	var r: Dictionary = records[id]
	if r.gone or q<r.seal_limit:
		return
	if r.glass==0.0:
		cracked += 1
	r.glass += q
	if r.glass>=r.fracture and not pending.has(id):
		pending.append(id)


func route(id: int, q: float, normal: Vector3, cell, group: Array, root: bool,
		share_per_q: float, stock: RefCounted) -> float:
	if id>=original:
		return q
	visits += 1
	var r: Dictionary = records[id]
	if r.gone:
		return q
	match r.kind:
		"wheel":
			if q>r.burst and r.pressure>0:
				leaks += 1
				deflate(id,cell,normal)
			if not root:
				q = _damper(id,q,normal)
				# Hub first, then the axle. Permanent misalignment follows the wheel.
				var hub := minf(maxf(q-r.rim_limit,0.0),r.hub_capacity-r.hub)
				r.hub += hub
				q -= hub
				var shaft := minf(maxf(q-r.axle_limit,0.0),r.axle_capacity-r.shaft)
				r.shaft += shaft
				q -= shaft
				peak_hub = maxf(peak_hub,r.hub/r.hub_capacity)
				peak_axle = maxf(peak_axle,r.shaft/r.axle_capacity)
				r.camber = stock.parts[id].side*(r.hub*0.004+r.shaft*0.007)
		"strut":
			if not root:
				q = _damper(id,q,normal)
		"panel":
			var skin := minf(q*0.25,r.face_limit-r.skin)
			r.skin += skin
			q -= skin
			var crush := minf(q*0.62,r.capacity-r.core)
			r.core += crush
			q -= crush
			peak_core = maxf(peak_core,r.core/r.capacity)
		"bumper":
			var used := minf(q*absf(normal.x)*r.axial,r.insert_limit-r.insert)
			r.insert += used
			q -= used
			spent = maxf(spent,r.insert/r.insert_limit)
		"pane":
			_glass(id,q)
	if r.pane>=0 and r.pane in group and not records[r.pane].gone and q>18.0:
		# Divert part of the transmitted work into the nearest glazing mount.
		var pulse: float = q*r.get("transfer",0.08)
		var stress := minf(pulse*share_per_q/stock.parts[r.pane].kg,q*0.5)
		if stress>=9.0:
			_glass(r.pane,stress)
			q -= stress*stock.parts[r.pane].kg/share_per_q
	return maxf(0,q)


func deflate(id: int,cell,normal: Vector3) -> void:
	records[id].pressure = 0
	cell.tyre.reserve = 0.0
	cell.tyre.stroke = 0.12
	cell.tyre.compliance = 0.001
	# A collapsed tread stays close to the rim on the impacted side.
	for i in cell.N:
		var projection: float = -cell.rest[i].dot(normal)
		if projection>0:
			cell._push(i,normal*projection*0.21)


func joint_load(id: int, q: float, work: float, tear: float, normal: Vector3,
		strength: float, wear: Array) -> float:
	var r: Dictionary = records[id]
	if r.kind=="pane":
		return 0.0
	var axial: float = absf(normal.dot(r.axis))
	var limit := tear
	var capacity := strength
	match r.joint:
		1:
			limit *= 1.22
			capacity *= 1.5
		2:
			limit *= 0.83+0.17*axial
		3:
			limit *= 0.72-0.33*axial
			capacity *= 0.63
	if q<=limit:
		return 0.0
	var residual := work*(1.0-limit/q)
	var load := residual/capacity
	match r.joint:
		1: # Weld fractures on overload without progressive sliding.
			if load>=1.0:
				wear[id] = 1.0
		2: # Bolts take up clearance and accumulate shear damage.
			r.slip = minf(1.0,r.slip+load*(1.0-axial))
			wear[id] = minf(1.0,wear[id]+load*(1.0+0.65*r.slip))
		3: # The effective bonded area decreases as the seam peels.
			wear[id] = minf(1.0,wear[id]+load/maxf(0.1,1.0-wear[id]))
	if wear[id]>=1.0:
		break_modes[r.joint] += 1
	return residual


func replace_insert(id: int, wear: Array) -> bool:
	if not bumpers.has(id) or wear[id]>=1.0 or records[id].insert<=0.0:
		return false
	records[id].insert = 0.0
	repairs += 1
	spent = 0.0
	for other in bumpers:
		spent = maxf(spent,records[other].insert/records[other].insert_limit)
	return true
