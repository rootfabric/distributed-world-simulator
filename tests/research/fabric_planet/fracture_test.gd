extends SceneTree
const World = preload("res://scripts/research/fabric_planet/fracture_world.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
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


func assembly() -> void:
	# An assembly defined without a stone, scene, hull, Voronoi cells or ground.
	var g := World.Graph.new()
	for x in [-1.0,1.0]:
		for y in [-1.0,1.0]:
			g.add_part(Vector3(x,y,0),3.0)
	var m := {"opening":10.0,"shear":20.0,"grain":0.0}
	g.connect_parts(0,1,Vector3.LEFT,Vector3.UP,2,m)
	g.connect_parts(2,3,Vector3.RIGHT,Vector3.UP,2,m)
	g.connect_parts(1,3,Vector3.UP,Vector3.RIGHT,1,m)
	g.connect_parts(0,2,Vector3.DOWN,Vector3.RIGHT,1,m)
	check(g.cost(g.bonds[0],Vector3.RIGHT)==40,"shear")
	var ids := range(4)
	var weak := g.load_front(ids,Vector3.UP,Vector3.RIGHT,5)
	check(weak.groups.size()==1 and g.bonds[2].damage==0.5,"half")
	var one := g.load_front(ids,Vector3.UP,Vector3.RIGHT,7)
	check(one.groups.size()==1 and g.broken==1 and g.bonds[3].damage==0.2,"alternate path")
	var two := g.load_front(ids,Vector3.UP,Vector3.RIGHT,8)
	check(two.groups==[[0,1],[2,3]] and g.broken==2,"two independent pieces")
	check(not g.load_front([0,1],Vector3.UP,Vector3.RIGHT,5),"siblings isolated")
	check(not g.load_front([0],Vector3.ZERO,Vector3.UP,10),"minimum size")


func check_mass(world: World) -> void:
	var seen := {}
	var expected: float = world.rock.original*world.material.rho
	check(absf(world.total()-expected)<0.001,"body mass")
	check(world.parked.size()+world.active.size()==world.pieces.size(),"body count")
	for item in world.pieces.values():
		var kg := 0.0
		for id in item.ids:
			check(not seen.has(id),"duplicate")
			seen[id] = item.uid
			kg += world.graph.parts[id].kg
		check(absf(kg-item.kg)<0.001 and item.body.transform.is_finite(),"piece mass and pose")
		check(world.graph.components(item.ids).size()==1,"connected component")
	for edge in world.graph.bonds:
		if edge.damage<1.0:
			check(seen[edge.a]==seen[edge.b],"live interface")
	check(seen.size()==world.rock.cells.size(),"complete")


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
	for item in world.pieces.values():
		check(item.body is StaticBody3D and item.body.position.y>0,"sleep")
		check(item.body.get_child(1).shape is ConcavePolygonShape3D,"compiled collider")
	check_mass(world)


func probe(world: World,item: Dictionary) -> void:
	var start: Vector3 = item.body.global_position+Vector3.UP*4
	var hit := world.pick(start,Vector3.DOWN)
	check(hit and hit.uid==item.uid,"reselect moved child")
	if hit:
		var query := PhysicsRayQueryParameters3D.create(start,start+Vector3.DOWN*5)
		var col := world.get_world_3d().direct_space_state.intersect_ray(query)
		var position: Vector3 = item.body.global_transform*(hit.point-item.center)
		check(col and col.collider==item.body and col.position.distance_to(position)<0.001,"static collision")


func trial(source: World.Volume,profile: int,beam: bool) -> void:
	var world := World.new()
	root.add_child(world)
	world.start(source,profile)
	var begin := world.build_us
	var birth := world.largest()
	var contact := world.central(birth)
	var elapsed := []
	var work := 0.0
	var kg := []
	var initial: PhysicsBody3D = birth.body
	var shape: Shape3D = initial.get_child(1).shape
	for i in 12:
		var result := world.strike(contact,2500)
		if not result:
			check(false,"wedge")
			break
		elapsed.append(world.last_us)
		work += result.spent
		if world.busy():
			break
		check(world.largest().body==initial and initial.get_child(1).shape==shape,"no collider rebuild")
	check(world.pieces.size()==2 and world.active.size()==2,"split in two")
	check(not world.strike(contact,2500),"obsolete selection")
	var impulse := Vector3.ZERO
	for item in world.pieces.values():
		kg.append(item.kg)
		impulse += item.body.linear_velocity*item.kg
		check(item.ids.any(func(i):return source.cells[i].anchor),"both touch base")
		check(item.kg>0.45*world.total() and item.kg<0.55*world.total(),"rough halves")
	check(impulse.length()<0.001,"opening balanced")
	check_mass(world)
	await rest(world)
	for item in world.pieces.values():
		probe(world,item)
	print("beam ",beam," material ",profile," build_us ",begin," hit_us ",elapsed,
		" work ",work," kg ",kg," broken ",world.graph.broken)
	check(elapsed.size()==(1 if beam else [4,2,3,3][profile]),"material result")
	var parent := world.largest()
	var second := world.central(parent)
	for i in 12:
		world.strike(second,2500)
		if world.busy():
			print("repeat_us ",world.last_us)
			break
	check(world.pieces.size()==3 and not world.pieces.has(parent.uid),"second split")
	await rest(world)
	if profile==0:
		var part := world.largest()
		var pick := world.pick(part.body.position+Vector3.UP*4,Vector3.DOWN)
		check(pick and pick.uid==part.uid,"chip target")
		if pick:
			var result := world.strike(pick,5000,true)
			check(result and world.pieces.size()>=4,"chip from child")
			await rest(world)
	world.free()


func moving(source: World.Volume) -> void:
	var world := World.new()
	root.add_child(world)
	world.start(source,0)
	var parent := world.largest()
	parent.body.rotate_y(0.63)
	parent.body.position += Vector3(2,0,1)
	var hit := world.pick(parent.body.position+Vector3.UP*4,Vector3.DOWN)
	check(hit and hit.uid==parent.uid,"posed selection")
	world.strike(world.central(parent),2500)
	var child := world.largest()
	var before: Vector3 = child.body.linear_velocity*child.kg
	var old_pos: Vector3 = child.body.position
	var axis: Vector3 = child.body.basis.x
	world.strike(world.central(child),2500)
	var momentum := Vector3.ZERO
	var moment := Vector3.ZERO
	for item in world.pieces.values():
		if item.ids.size()<child.ids.size():
			momentum += item.body.linear_velocity*item.kg
			moment += item.body.position*item.kg
			check(item.body.basis.x.distance_to(axis)<0.0001,"orientation")
	check(momentum.distance_to(before)<0.001,"moving momentum")
	check((moment/child.kg).distance_to(old_pos)<0.001,"moving center")
	check_mass(world)
	await rest(world)
	world.free()


func cross_cut(source: World.Volume,material: int) -> void:
	var world := World.new()
	root.add_child(world)
	world.start(source,material)
	var parent := world.largest()
	var contact := world.central(parent,false)
	var result := world.strike(contact,20000)
	check(result and world.pieces.size()==2,"horizontal split")
	if result:
		print("horizontal material ",material," work ",result.spent)
	await rest(world)
	world.free()


func run() -> void:
	assembly()
	var ground := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = BoxShape3D.new()
	floor_shape.shape.size = Vector3(80,1,80)
	ground.position.y = -0.5
	ground.add_child(floor_shape)
	root.add_child(ground)
	for beam in [false,true]:
		var source := World.Volume.new()
		var begin := Time.get_ticks_usec()
		if beam:
			source.beam()
			check(absf(source.original-1.152)<0.000001,"beam volume")
		else:
			source.bake()
		source.prepare_shapes()
		print("beam ",beam," cells ",source.cells.size()," generation_us ",Time.get_ticks_usec()-begin)
		for m in 4:
			await trial(source,m,beam)
		if beam:
			await moving(source)
		else:
			await cross_cut(source,0)
			await cross_cut(source,2)
	ground.free()
	print("FRACTURE_TEST checks ",checks," idle_visits ",idle_visits," errors ",errors)
	quit(int(errors!=0))
