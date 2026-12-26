extends RefCounted
## One contact constraint per pair of compiled chassis. The same test is used
## for the driver's visual stop. Only M3 may spend energy on permanent damage.
const Car = preload("earth_kart.gd")
const Road = Car.Road
const RESTITUTION := .18
var count := 0
var touching := false
var last := {}


static func axis(s: Dictionary) -> Vector2:
	return Vector2(cos(s.h),-sin(s.h))


static func radius(f: Vector2,n: Vector2) -> float:
	return 1.34*absf(f.dot(n))+1.06*absf(f.cross(n))


static func overlap(a: Dictionary,b: Dictionary,margin := 0.0) -> Dictionary:
	var delta := Road.offset(a,b)
	if delta.length_squared()>16:
		return {}
	var u := axis(a)
	# Express both bodies in A's tangent frame. Longitude may differ by
	# half a turn even at a separation of two metres across a pole.
	var fa := Road.frame(a)
	var fb := Road.frame(b)
	var east := Quaternion(fb.y,fa.y)*fb.x
	var angle := atan2(east.dot(fa.z),east.dot(fa.x))
	var v := axis(b).rotated(angle)
	var depth := INF
	var normal := Vector2.ZERO
	for n: Vector2 in [u,u.orthogonal(),v,v.orthogonal()]:
		var d := radius(u,n)+radius(v,n)-absf(n.dot(delta))+margin
		if d<=0:
			return {}
		if d<depth:
			depth = d
			normal = n if n.dot(delta)>0 else -n
	return {"n":normal,"depth":depth,"delta":delta,"angle":angle}


static func part_at(rig: Car,outward: Vector2,offset: Vector2) -> Dictionary:
	var local := outward.rotated(rig.state.h)
	var facing := Vector3(local.x,0,local.y)
	var middle := offset.rotated(rig.state.h)*.5
	var target := Vector3(middle.x,.435,middle.y)
	target += facing*(radius(axis(rig.state),outward)-target.dot(facing))
	var best := INF
	var hit := {}
	for id in rig.model.groups[0].ids:
		var p: Dictionary = rig.model.parts[id]
		if not rig.part_installed(p.key):
			continue
		var pos := target.clamp(p.center-p.size*.5,p.center+p.size*.5)
		var distance := pos.distance_squared_to(target)
		if distance<best:
			best = distance
			hit = {"id":id,"point":pos,"normal":-facing,"rubber":id in rig.model.wheels}
	return hit


func solve(a,b, remote = null, deferred := {}) -> bool:
	var sa: Dictionary = a.rig.state
	var sb: Dictionary = b.rig.state
	var c := overlap(sa,sb)
	if not c:
		if touching and not overlap(sa,sb,.16):
			touching = false
		return false
	var ma: float = a.rig.driving_mass()
	var mb: float = b.rig.driving_mass()
	var ia := 1.0/ma if a.driver!="" or sa.s!=0 or sa.side!=0 else 0.0
	var ib := 1.0/mb if b.driver!="" or sb.s!=0 or sb.side!=0 else 0.0
	if ia+ib==0:
		return false
	var va := Car.velocity(sa)
	var vb := Car.velocity(sb).rotated(c.angle)
	var n: Vector2 = c.n
	var closing := (va-vb).dot(n)
	var correction: Vector2 = n*(c.depth+.002)/(ia+ib)
	var n_b := n.rotated(-c.angle)
	var angle_a: float = sa.h
	var angle_b: float = sb.h
	var ha := {}
	var hb := {}
	if not touching and closing>=.5:
		ha = part_at(a.rig,n,c.delta)
		hb = part_at(b.rig,-n_b,-c.delta.rotated(-c.angle))
	Road.move(sa,-correction*ia)
	Road.move(sb,correction.rotated(-c.angle)*ib)
	if closing<=0:
		return false
	var e := RESTITUTION if not touching else 0.0
	var impulse := (1+e)*closing/(ia+ib)
	var post_a := (va-n*impulse*ia).rotated(angle_a)
	var post_b := (vb+n*impulse*ib).rotated(angle_b-c.angle)
	sa.s = post_a.x
	sa.side = post_a.y
	sb.s = post_b.x
	sb.side = post_b.y
	if touching or closing<.5:
		return false
	touching = true
	count += 1
	var work := .5*closing*closing*(1-e*e)/(ia+ib)
	last = {"id":count,"wall_us":roundi(Time.get_unix_time_from_system()*1e6),"tick":a.tick,"closing":closing,"impulse":impulse,"energy":work,
		"parts":[ha.id,hb.id],"drivers":[a.driver,b.driver],"seq":[a.seq,b.seq]}
	for car in [a,b]:
		var first: bool = car==a
		var h := ha if first else hb
		var force := -n if first else n_b
		if car == remote:
			deferred["crash"] = last
			deferred["hit"] = h
			deferred["force"] = Vector3(force.x,0,force.y)
			deferred["energy"] = work*(mb if first else ma)/(ma+mb) if work>=200 else 0.0
			continue
		car.crash = last
		car.rig.state.lock = 18
		car.rig.show_state(car.rig.state)
		if work>=200:
			_load(car,h,work*(mb if first else ma)/(ma+mb),Vector3(force.x,0,force.y))
		car.dirty = true
	return true


# A broad frontal strike loads the insert first, then the panel behind it.
# Both calls share the same work budget, including the bumper tear reserve.
func _load(car,h: Dictionary,joules: float,force: Vector3) -> void:
	var model = car.rig.model
	var share := 0.0
	var behind: int = model.ids.nose
	if model.parts[h.id].style=="bumper" and absf(h.normal.x)>.75:
		if h.id==model.ids.rear_bar:
			behind = model.battery
		if model.owner[behind]==0:
			var spec = model.cells[h.id].material
			var reserve: float = model.parts[h.id].kg*(spec.tear+model.layers.records[h.id].insert_limit)
			share = maxf(0,joules-3*reserve)*.6
	car.break_part(h.id,h.point,h.normal,h.rubber,joules-share,force)
	if share>0 and model.owner[behind]==0:
		var panel: Dictionary = model.parts[behind]
		var at: Vector3 = h.point.clamp(panel.center-panel.size*.5,panel.center+panel.size*.5)
		car.break_part(behind,at,h.normal,false,share,force)
