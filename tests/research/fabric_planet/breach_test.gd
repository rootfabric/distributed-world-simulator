extends SceneTree
const World = preload("res://scripts/research/fabric_planet/breach_world.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
const Plate = World.Plate
const Walker = preload("res://scripts/research/fabric_planet/mono_walker.gd")
const AIM := Vector2(3,0.93)
var schedule := Schedule.new()
var errors := 0
var checks := 0
var idle_visits := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		if errors<=12:
			print("FAIL ",label)


func rest(world: World) -> void:
	schedule.wake(world)
	for i in 800:
		if not world.busy():
			break
		schedule.step(1.0/60)
		await physics_frame
	check(not world.busy() and not schedule.active,"all parked")
	var before := schedule.visits
	for i in 120:
		schedule.step(1.0/60)
		await physics_frame
	idle_visits += schedule.visits-before
	check(before==schedule.visits,"idle")


func balance(world: World) -> void:
	check(absf(world.accounted()-12960.0)<0.001,"mass balance")
	check(world.active.size()+world.parked.size()==world.sections.size(),"physics ownership")
	var cells := {}
	for item in world.sections.values():
		var mass := 0.0
		var moment := Vector3.ZERO
		for id in Plate.N:
			var z: float = item.slab.surface(id)
			if z<=0:
				continue
			check(not cells.has(id),"unique column")
			cells[id] = true
			var p := Plate.point(id)
			var kg: float = Plate.RHO[0]*z*Plate.P*Plate.P
			moment += kg*Vector3(p.x,p.y,z/2)
			mass += kg
		check(absf(mass-item.kg)<0.001 and (moment/mass).distance_to(item.center)<0.000001,"centre and mass")
		check(item.slab.resolve().sections.size()==1,"connected")
		check(item.body.transform.is_finite(),"finite pose")
		if item.body is StaticBody3D:
			var shape: ConcavePolygonShape3D = item.body.get_child(2).shape
			check(shape.get_faces()==item.skin.vertices,"mesh and collider")


func crossing(passable: bool) -> void:
	var actor := CharacterBody3D.new()
	Walker.setup(actor)
	root.add_child(actor)
	actor.position = Vector3(3,0.87,3.3)
	for j in 110:
		Walker.walk(actor,Vector3.FORWARD,1.0/60)
		await physics_frame
	print("passable ",passable," z ",actor.position.z)
	check(actor.position.z< -0.28 if passable else actor.position.z>0.3,"capsule")
	actor.free()


func material() -> void:
	for vertical in [true,false]:
		var full := Plate.new()
		var result := full.resolve(32 if vertical else 16,vertical,10000,0.0)
		check(result.sections.size()==2 and result.sections.all(func(piece):return absf(piece.mass-6480.0)<0.001),"two halves")
		check(absf(result.spent-(1350.0 if vertical else 2700.0))<0.001,"area law")
		print("intact vertical ",vertical," work ",result.spent," halves ",result.sections.map(func(piece):return piece.mass))
	var slab := Plate.new()
	var untouched := Plate.new()
	var load_result := slab.resolve(32,true,125,3.0)
	check(load_result.sections.size()==1 and load_result.severed==2,"partial cut")
	var spot := Vector2(3,2.90)
	check(slab.strike(spot,600.0) and untouched.strike(spot,600.0),"follow-up shot")
	check(slab.mass<untouched.mass,"N2 weakens M1")
	print("loss fresh ",12960-untouched.mass," after wedge ",12960-slab.mass)
	var perforated := Plate.new()
	perforated.strike(Vector2(3,1.12),43008)
	var islands: Array = perforated.resolve().sections
	check(islands.filter(func(x):return x.mass>4000).size()==2,"projectile can split plate directly")
	var sum := 0.0
	for island in islands:
		sum += island.mass
	check(absf(sum-perforated.mass)<0.001,"all islands")
	var gone := Plate.new()
	gone.openings([Rect2i(0,0,64,32)])
	check(not gone.resolve().sections and not gone.resolve(32,true,125,3),"empty")


func intact_cost() -> void:
	var world := World.new()
	root.add_child(world)
	var item := world.largest()
	for ray in [[Vector3(3,4,0.15),Vector3.DOWN],[Vector3(7,1.5,0.15),Vector3.LEFT],
			[Vector3(-1,1.5,0.15),Vector3.RIGHT],[Vector3(3,-1,0.15),Vector3.UP]]:
		var hit := world.pick(ray[0],ray[1])
		check(hit and hit.uid==item.uid and Plate.cell(hit.point)>=0,"rim hit")
	var elapsed := []
	var work := 0.0
	for i in 11:
		var result := world.wedge(item.uid,Vector2(3,3),true,125)
		if not result:
			break
		work += result.spent
		elapsed.append(world.elapsed)
	print("intact_us ",elapsed," work ",work)
	check(elapsed.size()==11 and world.sections.size()==2 and absf(work-1350)<0.001,"intact comparison")
	await rest(world)
	balance(world)
	world.free()


func combined() -> void:
	var world := World.new()
	root.add_child(world)
	await physics_frame
	await crossing(false)
	var entry := world.largest()
	check(not world.fire(entry.uid,Vector2(-1,2),43008),"out of bounds")
	check(not world.wedge(entry.uid,AIM,true,0),"zero work")
	check(world.fire(entry.uid,AIM,1200),"initial chip")
	print("chip_us ",world.elapsed," kg ",world.total())
	check(world.largest().slab.holes==0 and world.total()<12960,"shallow")
	await rest(world)
	balance(world)
	check(world.fire(world.largest().uid,AIM,43008),"bore")
	print("bore_us ",world.elapsed," kg ",world.total()," sections ",world.sections.size())
	check(world.sections.size()==1 and world.largest().slab.holes>0,"single perforated panel")
	await rest(world)
	balance(world)
	await crossing(true)
	var wall := world.largest()
	var original: PackedVector3Array = wall.skin.vertices
	var old_depth: Dictionary = wall.slab.depth.duplicate()
	var old_strain: Dictionary = wall.slab.strain.duplicate()
	var static_id: int = wall.body.get_instance_id()
	var opening := Vector3(3,AIM.y,4)
	check(not world.pick(opening,Vector3.FORWARD),"open ray")
	check(not world.fire(wall.uid,AIM,43008) and world.shots==2,"through bore")
	var work := 0.0
	var cuts := []
	for i in 3:
		var r := world.wedge(wall.uid,Vector2(3,3),true,125)
		check(not r.is_empty(),"valid cut")
		if not r:
			break
		work += r.spent
		cuts.append(world.elapsed)
		if i<2:
			check(not world.busy() and world.sections.size()==1,"still connected")
			check(wall.body.get_instance_id()==static_id and original==wall.skin.vertices,"no geometry rebuild")
	print("wedge_us ",cuts," work ",work," halves ",world.sections.values().map(func(p):return p.kg))
	check(work>250 and work<375,"weakened bridge")
	check(world.active.size()==2 and world.sections.size()==2,"physical halves")
	check(not world.fire(wall.uid,AIM,1000),"retired parent")
	var net := Vector3.ZERO
	for section in world.sections.values():
		net += section.kg*section.body.linear_velocity
	check(net.length()<0.001,"balanced wedge")
	balance(world)
	for id in Plate.N:
		var occupied := 0
		for section in world.sections.values():
			if section.slab.surface(id)>0:
				occupied += 1
				check(section.slab.depth.get(id,0)==old_depth.get(id,0),"rim retained")
				check(section.slab.strain.get(id,0.0)==old_strain.get(id,0.0),"strain retained")
		check(occupied==int(old_depth.get(id,0)<Plate.L),"no healed hole")
	await rest(world)
	balance(world)
	await crossing(true)
	var left: Dictionary = world.sections.values().reduce(func(a,b):return a if a.center.x<b.center.x else b)
	var right: Dictionary = world.sections.values().reduce(func(a,b):return a if a.center.x>b.center.x else b)
	check(right.body.position.x-left.body.position.x>3.8,"halves moved")
	var origin: Vector3 = world.frame_of(left)*Vector3(1.0,1.45,4)
	var hit := world.pick(origin,Vector3.FORWARD)
	check(hit and hit.uid==left.uid,"hit independent piece")
	var q := PhysicsRayQueryParameters3D.create(origin,origin+Vector3.FORWARD*5)
	var col := world.get_world_3d().direct_space_state.intersect_ray(q)
	check(col and hit and col.collider==left.body and col.position.distance_to(hit.world)<0.001,"ray agrees")
	var other: int = right.body.get_instance_id()
	check(world.fire(left.uid,Vector2(1,1.45),1200),"shoot again")
	print("repeat_us ",world.elapsed)
	check(right.body.get_instance_id()==other,"local recompile")
	await rest(world)
	balance(world)
	var n := world.sections.size()
	var more := world.wedge(right.uid,Vector2(4.5,3),true,5000)
	check(more and world.sections.size()>n,"recursive cut")
	await rest(world)
	balance(world)
	world.free()


func moving() -> void:
	var world := World.new()
	root.add_child(world)
	var result := world.wedge(world.largest().uid,Vector2(3,3),true,1500)
	check(result and world.active.size()==2,"clean plate split")
	var item := world.largest()
	var pos: Vector3 = item.body.position
	var v: Vector3 = item.body.linear_velocity
	var origin: Vector3 = world.frame_of(item).origin
	check(world.fire(item.uid,Vector2(pos.x,1),1200),"shoot moving")
	var next: Dictionary = world.sections.values().reduce(func(a,b):return a if a.kg<b.kg else b)
	check(next.body is RigidBody3D and next.body.linear_velocity.distance_to(v)<0.0001,"velocity")
	check(world.frame_of(next).origin.distance_to(origin)<0.0001,"frame")
	await rest(world)
	balance(world)
	world.free()


func run() -> void:
	material()
	var ground := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = BoxShape3D.new()
	floor_shape.shape.size = Vector3(80,1,80)
	ground.position.y = -0.5
	ground.add_child(floor_shape)
	root.add_child(ground)
	await intact_cost()
	await combined()
	await moving()
	ground.free()
	print("BREACH_TEST checks ",checks," idle_visits ",idle_visits," errors ",errors)
	quit(int(errors!=0))
