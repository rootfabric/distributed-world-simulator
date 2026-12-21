extends SceneTree
const Target = preload("res://scripts/research/fabric_planet/rock_target.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
var schedule := Schedule.new()
var errors := 0
var checks := 0
var idle_visits := 0
var target := Target.new()


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		if errors<10:
			print("FAIL ",label)
		errors += 1


func mass() -> void:
	var all := {}
	var total: float = target.rock.volume*target.rock.RHO
	for group in target.chips.active+target.chips.parked:
		var item: Dictionary = group.parts[0]
		var kg := 0.0
		for id in item.ids:
			check(not all.has(id) and target.rock.broken.has(id),"unique")
			all[id] = true
			kg += target.rock.cells[id].volume*target.rock.RHO
		check(absf(kg-group.kg)<0.001 and group.body.transform.is_finite(),"chunk")
		total += group.kg
	check(all.size()==target.rock.broken.size(),"no lost stone")
	check(absf(total-target.rock.original*target.rock.RHO)<0.001,"mass")
	check(not target.rock._floating(),"disconnected")


func rest() -> void:
	for i in 1000:
		if not target.busy():
			break
		schedule.step(1.0/60)
		await physics_frame
	if target.busy():
		for g in target.chips.active:
			var b: RigidBody3D = g.body
			if b.linear_velocity.length()>0.01 or b.angular_velocity.length()>0.04:
				print("active ",b.position," v ",b.linear_velocity," w ",b.angular_velocity)
	check(not target.busy() and not schedule.active,"rest")
	var visits := schedule.visits
	for i in 120:
		schedule.step(1.0/60)
		await physics_frame
	idle_visits += schedule.visits-visits
	check(schedule.visits==visits,"idle")
	for g in target.chips.parked:
		check(g.body is StaticBody3D and g.body.position.y>0.0,"static")
	mass()


func run() -> void:
	var ground := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = BoxShape3D.new()
	floor_shape.shape.size = Vector3(80,1,80)
	ground.position.y = -0.5
	ground.add_child(floor_shape)
	root.add_child(ground)
	root.add_child(target)
	await physics_frame
	var r := target.rock
	var base := Target.Volume.measure(Target.Volume.new()._hull(),Vector3.ZERO)
	check(absf(r.original-base.volume)<0.000001,"tessellation")
	var moment := Vector3.ZERO
	for id in r.cells.size():
		var c: Dictionary = r.cells[id]
		moment += c.volume*c.center
		check(c.volume>0.0,"volume")
		for n in c.links:
			check(id in r.cells[n].links,"reciprocal")
	check(moment.distance_to(base.center*base.volume)<0.00001,"centroid")
	print("initial cells ",r.cells.size()," mass ",r.original*r.RHO," build_us ",target.compile_us," triangles ",target.surface.ids.size())
	var middle := Vector3(0,1.15,0)*r.SCALE
	var start := middle+Vector3.BACK*6
	check(not target.hit(start,Vector3.UP,2) and r.hits==0,"miss")
	var shape := target.collision.shape
	var first := target.hit(start,Vector3.FORWARD,0)
	check(first and first.progress>0 and target.collision.shape==shape and not target.busy(),"small blow")
	var samples := []
	var traced := []
	for n in [Vector3.BACK,Vector3.BACK,Vector3.RIGHT,Vector3.LEFT,Vector3.FORWARD,Vector3.UP]:
		var origin: Vector3 = middle+n*6
		var old := target.surface.cast(origin,-n)
		check(not old.is_empty(),"visible")
		var result := target.hit(origin,-n,2)
		check(result and target.busy() and target.last_kg>0 and r.broken.has(old.id),"release")
		var next := target.surface.cast(origin,-n)
		check(next and origin.distance_to(next.point)>origin.distance_to(old.point)+0.001,"recess")
		samples.append(target.elapsed)
		traced.append(r.broken.size())
		schedule.wake(target)
		await physics_frame
		var query := PhysicsRayQueryParameters3D.create(origin,middle)
		query.collide_with_areas = false
		target.anchor.collision_layer = 2
		query.collision_mask = 2
		var hit := target.get_world_3d().direct_space_state.intersect_ray(query)
		check(hit and hit.position.distance_to(next.point)<0.001,"physics and visual")
		target.anchor.collision_layer = 1
		mass()
		await rest()
		print("hit ",n," released ",target.last_count," kg ",target.last_kg," parked ",target.chips.parked.size()," us ",target.elapsed)
	var removed := r.broken.keys()
	target.reset()
	check(not target.chips.parked and not r.scars and r.volume==r.original,"reset")
	target.hit(start,Vector3.FORWARD,0)
	for n in [Vector3.BACK,Vector3.BACK,Vector3.RIGHT,Vector3.LEFT,Vector3.FORWARD,Vector3.UP]:
		target.hit(middle+n*6,-n,2)
		schedule.wake(target)
	check(removed==r.broken.keys(),"replay")
	await rest()
	print("sequence ",traced," peak_us ",samples.max()," idle_visits ",idle_visits)
	# Remove the complete supporting footprint. Every remaining connected
	# component must leave the anchored volume, even without a direct blow.
	target.reset()
	var fallen := false
	for id in r.cells.size():
		var cell: Dictionary = r.cells[id]
		if cell.anchor and not r.broken.has(id):
			var detached := r.strike(id,cell.center,Vector3.DOWN,cell.limit)
			for group in detached:
				fallen = fallen or group.size()>1
	check(fallen and r.broken.size()==r.cells.size() and r.volume<0.000001,"loss of support")
	target.reset()
	var direct := target.surface.cast(start,Vector3.FORWARD)
	for i in 15:
		if r.broken.has(direct.id):
			break
		r.strike(direct.id,direct.point,direct.normal,120.0)
	check(r.broken.has(direct.id) and r.hits>1,"cumulative cracking")
	check(not r.strike(direct.id,direct.point,direct.normal,900.0),"stale face")
	target.free()
	ground.free()
	print("ROCK_TEST ",checks," errors ",errors)
	quit(int(errors!=0))
