extends SceneTree
const World = preload("res://scripts/research/fabric_planet/masonry_world.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
const Plate = World.Plate
const Wall = World.Wall
const ONE := Vector2(1.125,1.6875)
const TWO := Vector2(3.75,2.0625)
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


func verify_mass(world: World) -> void:
	check(absf(world.accounted()-12960.0)<0.001,"total kg")
	check(world.sections.size()==world.active.size()+world.parked.size(),"section ownership")
	var seen := {}
	for item in world.sections.values():
		var slab: Wall = item.slab
		var mass := 0.0
		for id in Plate.N:
			var z := slab.surface(id)
			if z<=0:
				continue
			check(not seen.has(id),"duplicate column")
			seen[id] = true
			mass += z*Plate.P*Plate.P*Plate.RHO[0]
		check(absf(mass-item.kg)<0.001 and item.body.transform.is_finite(),"pose kg")
		check(slab.resolve().sections.size()==1,"connected piece")


func layout_test() -> void:
	var slab := Wall.new()
	slab.assemble()
	var layout := Wall.layout
	check(layout.blocks.size()==68 and layout.contacts.size()==172 and layout.seams.size()==688,"blueprint")
	check(absf(slab.mass-12960.0)<0.001 and slab.center.distance_to(Vector3(3,1.5,0.15))<0.00001,"mass and centre")
	check(layout.groups.size()==1 and layout.groups[0].size()==68,"compiled connectivity")
	for cell in Plate.N:
		check(layout.blocks[layout.owner[cell]].has_point(Vector2i(cell%Plate.NX,cell/Plate.NX)),"coverage")
	var id := slab.block_at(ONE)
	var below := []
	var sides := []
	for pair in layout.touching[id]:
		var neighbour: int = pair.x if pair.y==id else pair.y
		if layout.centre(neighbour).y<ONE.y:
			below.append(pair)
		else:
			sides.append(pair)
	check(below.size()==2 and sides.size()==4,"staggered neighbours")
	for pair in below:
		var r := slab.chisel([id],ONE,500,pair)
		check(r.sections.size()==1 and slab.available(pair)==0,"held with no lower seat")
	var i := 0
	for pair in sides:
		i += 1
		var r := slab.chisel([id],ONE,500,pair)
		check(r.sections.size()==(2 if i==4 else 1),"only last path releases")
	print("support removed lower ",below.size()," remaining contacts ",sides.size()," released after ",i+below.size())
	var beam := Wall.new()
	var mortar := beam.resolve(16,false,5000,0)
	var concrete := Wall.new().resolve(15,false,5000,0)
	check(absf(mortar.spent-774)<0.001 and absf(concrete.spent-2700)<0.001,"material selection")
	print("horizontal work seam ",mortar.spent," concrete ",concrete.spent)
	var other := Wall.new()
	check(other.available(below[0])>0 and other.bonds.is_empty(),"damage isolated")
	var direct := Wall.new()
	direct.strike(ONE,1200)
	check(direct.mass<slab.mass and direct.surface(Plate.cell(ONE))>0,"local chip")
	var wounded := direct.chisel([id],ONE,5000)
	check(wounded and wounded.spent<405,"shot weakened joint")


func bed_test() -> void:
	var world := World.new()
	root.add_child(world)
	var times := []
	for i in 7:
		var r := world.wedge(world.largest().uid,Vector2(0,1.5),false,125)
		check(not r.is_empty(),"horizontal wedge")
		times.append(world.elapsed)
		if i<6:
			check(not world.active and world.recompiles==0,"partial bed still holds")
	check(world.active.size()==1 and world.parked.size()==1,"upper assembly")
	var child: Dictionary = world.active[0].parts[0]
	print("bed_us ",times," loose_blocks ",child.slab.members().size()," kg ",child.kg)
	check(child.slab.members().size()==34 and absf(child.kg-6480.0)<0.001,"upper half intact")
	check(world.parked[0].parts[0].fixed and not child.fixed,"foundation held")
	await rest(world)
	check(child.body is StaticBody3D and child.body.position.y<1.6,"upper group fell")
	verify_mass(world)
	world.free()


func demo() -> void:
	var world := World.new()
	root.add_child(world)
	var wall := world.largest()
	print("compile_us ",world.compile_us," blocks ",Wall.layout.blocks.size()," contacts ",Wall.layout.contacts.size())
	check(wall.body is StaticBody3D and wall.body.get_child(2).shape is BoxShape3D,"single box")
	check(world.sections.size()==1 and not world.busy(),"initial")
	var id: int = wall.uid
	var body_id: int = wall.body.get_instance_id()
	var times := []
	for point in [ONE,TWO]:
		var double: bool = point==TWO
		var source := world.largest()
		var parent: int = source.body.get_instance_id()
		var first: int = source.slab.block_at(point)
		var before := world.park_us
		times.clear()
		for i in (4 if double else 3):
			var r := world.chisel(source.uid,point,double,170)
			check(not r.is_empty(),"chisel")
			times.append(world.elapsed)
			if r.left>0:
				check(not world.busy() and parent==world.largest().body.get_instance_id(),"surviving joint")
		check(world.active.size()==1 and world.largest().fixed,"only detached moves")
		var fragment: Dictionary = world.active[0].parts[0]
		check(absf(fragment.kg-(405 if double else 202.5))<0.001,"group mass")
		check(fragment.slab.members().size()==(2 if double else 1),"group size")
		if double:
			check(fragment.slab.available(Vector2i(first,first+1))>0,"internal joint preserved")
		else:
			check(not world.chisel(id,ONE,false,100),"stale")
			check(world.recompiles==1 and body_id!=world.largest().body.get_instance_id(),"one rebuild")
		verify_mass(world)
		await rest(world)
		print("pair ",double," hit_us ",times," park_us ",world.park_us-before," kg ",fragment.kg)
		check(fragment.body is StaticBody3D and fragment.body.position.y<0.6,"fallen section")
		var ray := Vector3(point.x,point.y,4)
		check(not world.pick(ray,Vector3.FORWARD),"open seam")
		var query := PhysicsRayQueryParameters3D.create(ray,ray+Vector3.FORWARD*5)
		check(not world.get_world_3d().direct_space_state.intersect_ray(query),"hole in collider")
		verify_mass(world)
	check(world.largest().slab.members().size()==65,"independent remainder")
	for energy in [1200.0,43008.0]:
		check(world.fire(world.largest().uid,AIM,energy),"projectile")
		print("energy ",energy," us ",world.elapsed," anchored ",world.largest().kg," active ",world.active.size()+world.debris.active.size())
		await rest(world)
		verify_mass(world)
	check(not world.pick(Vector3(3,0.93,4),Vector3.FORWARD),"bore")
	check(world.recompiles==4,"topology rebuilds")
	var pair := {}
	for item in world.sections.values():
		if absf(item.kg-405.0)<0.001:
			pair = item
	check(not pair.is_empty(),"pair survived the shots")
	if pair:
		var old := world.sections.size()
		var hit := world.chisel(pair.uid,TWO,false,170)
		check(hit and world.sections.size()==old+1,"separate pair later")
		await rest(world)
		verify_mass(world)
	world.free()


func district() -> void:
	var instances := []
	var start := Time.get_ticks_usec()
	for i in 100:
		var unit := World.new()
		unit.position = Vector3((i%10)*8-39,0,(i/10)*6-27)
		root.add_child(unit)
		instances.append(unit)
		schedule.wake(unit)
	var build := Time.get_ticks_usec()-start
	await physics_frame
	var visits := schedule.visits
	var count := 0
	var shapes := 0
	for unit in instances:
		count += unit.parked.size()
		shapes += unit.largest().body.shape_owner_get_shape_count(unit.largest().body.get_shape_owners()[0])
		check(not unit.active and unit.parked.size()==1,"one parked wall")
	start = Time.get_ticks_usec()
	for i in 600:
		schedule.step(1.0/60)
		await physics_frame
	var elapsed := Time.get_ticks_usec()-start
	print("district_us ",build," bodies ",count," shapes ",shapes," idle600_us ",elapsed," visits ",schedule.visits-visits)
	check(count==100 and shapes==100 and schedule.visits==visits,"district idle")
	var hit: World = instances[48]
	var keep := []
	for unit in instances:
		keep.append(unit.largest().body.get_instance_id())
	hit.chisel(hit.largest().uid,ONE,false,500)
	schedule.wake(hit)
	check(schedule.active==[hit],"one awake")
	await rest(hit)
	for i in instances.size():
		if i!=48:
			check(keep[i]==instances[i].largest().body.get_instance_id(),"neighbour untouched")
	for unit in instances:
		unit.free()


func run() -> void:
	var ground := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = BoxShape3D.new()
	floor_shape.shape.size = Vector3(140,1,140)
	ground.position.y = -0.5
	ground.add_child(floor_shape)
	root.add_child(ground)
	var cold := World.new()
	root.add_child(cold)
	print("first_us ",cold.compile_us)
	cold.free()
	layout_test()
	await demo()
	await bed_test()
	await district()
	ground.free()
	print("MASONRY_TEST checks ",checks," idle_visits ",idle_visits," errors ",errors)
	quit(int(errors!=0))
