extends RefCounted
## Observe resolved contacts. The rigid solver already applied the impulse.
## Only a fraction of the lost normal kinetic energy goes into fracture.
var pre_ccd := Vector3.ZERO
var previous := Vector3.ZERO
var cooldown := 0
var pending := []
var count := 0
var age := 0
var joules := 0.0
var assigned := 0.0
var spent := 0.0
var normal_speed := 0.0
var worst_us := 0
var first_us := 0
var first_tick := -1
var order := []


func observe(car: Node3D) -> void:
	if cooldown>0:
		cooldown -= 1
	# CCD can truncate motion one step before the server reports contact.
	var incoming_v := previous if pre_ccd.is_zero_approx() else pre_ccd
	pre_ccd = Vector3.ZERO
	if not pending and cooldown==0 and incoming_v.length_squared()>4 and car.main.get_contact_count()>0:
		var state := PhysicsServer3D.body_get_direct_state(car.main.get_rid())
		if state:
			for i in state.get_contact_count():
				var other := state.get_contact_collider_object(i)
				if not other is StaticBody3D:
					continue
				var n := state.get_contact_local_normal(i).normalized()
				if absf(n.y)>0.65:
					continue
				var incoming := -incoming_v.dot(n)
				if incoming<2:
					continue
				var remaining: float = car.main.linear_velocity.dot(n)
				var lost := 0.5*float(car.main.mass)*maxf(0,incoming*incoming-remaining*remaining)
				if lost<500:
					continue
				normal_speed = incoming
				_begin(car,n,lost,state.get_contact_local_position(i))
				break
	if not cooldown and previous.length()-car.main.linear_velocity.length()>1.0:
		pre_ccd = previous
	previous = car.main.linear_velocity
	if pending:
		var start := Time.get_ticks_usec()
		var job: Dictionary = pending.pop_front()
		_apply(car,job)
		var cost := Time.get_ticks_usec()-start
		if age==0:
			first_us = cost
		worst_us = maxi(worst_us,cost)
		age += 1


func _begin(car: Node3D,n: Vector3,lost: float,at: Vector3) -> void:
	var m = car.spec
	count += 1
	age = 0
	assigned = 0
	spent = 0
	worst_us = 0
	first_tick = Engine.get_physics_frames()
	order.clear()
	cooldown = 45
	joules = lost
	var local: Vector3 = car.main.basis.inverse()*n
	var point: Vector3 = car.frame(0).affine_inverse()*at
	# Spread a compression wave from the contact face towards the cabin.
	# Jobs store material ids, not physics-server shape indices.
	if absf(local.x)>absf(local.z):
		var face := "front" if local.x<0 else "rear"
		var side := "_r" if point.z>=0 else "_l"
		for item in [["_bar",0.19],["_face",0.095],["_cover",0.042],["wing",0.030],
				["",0.135],["_glass",0.009],["wheel",0.050],["motor",0.062]]:
			var key: String = item[0]+"_"+face+side if item[0] in ["wing","wheel","motor"] else face+item[0]
			_queue(car,m.ids[key],local,point,item[1])
		if face=="rear":
			_queue(car,m.cargo,local,point,0.070)
	else:
		var side := -1 if local.z>0 else 1
		var end := 1 if point.x>=0 else -1
		var suffix := ("front" if end>0 else "rear")+("_r" if side>0 else "_l")
		_queue(car,m.ids["door%d_%d"%[side,end]],local,point,0.045)
		_queue(car,m.ids["sill"+str(side)],local,point,0.125)
		_queue(car,m.ids["post%d_%d"%[side,end]],local,point,0.060)
		_queue(car,m.ids["wheel_"+suffix],local,point,0.125)
		_queue(car,m.ids["wing_"+suffix],local,point,0.042)
		_queue(car,m.battery,local,point,0.055)
		_queue(car,m.cable,local,point,0.009)


func _queue(car: Node3D,id: int,dir: Vector3,at: Vector3,share: float) -> void:
	if car.spec.owner[id]!=0:
		return
	var work := joules*share
	assigned += work
	pending.append({"id":id,"normal":dir,"point":at,"work":work})


# Project the contact onto surviving imported material, independent of UV winding.
func _nearest(sheet: RefCounted,point: Vector3) -> Vector3:
	var best := INF
	var result := point
	for i in sheet.live.size():
		if not sheet.live[i]:
			continue
		var j: int = sheet.vertex(i)
		var center: Vector3 = (sheet.pos[j]+sheet.pos[j+1]+sheet.pos[j+sheet.W]+sheet.pos[j+sheet.W+1])*.25
		var d := center.distance_squared_to(point)
		if d<best:
			best = d
			result = center
	return result


func _apply(car: Node3D,job: Dictionary) -> void:
	var id: int = job.id
	var p: Dictionary = car.spec.parts[id]
	var pose: Transform3D = car.frame(car.spec.owner[id])
	var dir: Vector3 = pose.basis*job.normal
	var point: Vector3 = p.center+(job.point-p.center).clamp(-0.5*p.size,0.5*p.size)
	var h := {"id":id,"world":pose*point,"normal":job.normal,"point":point,"rubber":p.style=="wheel","momentum":0.0}
	if car.gates.has(id):
		var door = car.gates[id]
		if door.released:
			return
		h.part = "outer"
		h.point = Vector3(0.82,0.69,0.163)
		if car.lyra:
			h.point = _nearest(door.outer.sheet,door.leaf.to_local(pose*point))
		h.world = door.leaf.to_global(h.point)
	elif car.b2 and car.panels.has(id):
		var near: Dictionary = car.panels[id].nearest(point-p.center)
		if not near:
			return
		h.point = near.point
		h.triangle = near.triangle
		h.world = car.skins[id].to_global(h.point)
		dir = (dir+pose.basis*Vector3.UP*0.52).normalized()
	elif car.panels.has(id):
		var sheet = car.panels[id].sheet
		var x := 54 if point.x>p.center.x else 10
		var y := 12 if car.spec.shells[id]=="wing" else (17 if point.z>0 else 7)
		h.point = _nearest(sheet,point-p.center) if car.lyra else sheet.pos[y*sheet.W+x]
		h.world = car.skins[id].to_global(h.point)
		dir = (dir+pose.basis*Vector3.UP*0.52).normalized()
	if car.impact(h,dir,job.work,1.0):
		order.append(p.key)
		spent += job.work
