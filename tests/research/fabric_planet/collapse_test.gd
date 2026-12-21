extends SceneTree

const Stock = preload("res://scripts/research/fabric_planet/house_stock.gd")
const Home = Stock.Home
const Plan = Stock.Plan
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
var failed := false


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true


func settle(h: Home) -> void:
	for k in 900:
		await physics_frame
		await physics_frame
		if not h.tick():
			break
		check(h.balanced(),"reaction")
	check(h.phase==0 and h.moving.is_empty(),"sleep timeout")
	check(h.rest.size()+h.taken.size()==h.hp.count(0) and Index._house(h.snapshot()),"snapshot")


func check_cover() -> void:
	for heavy in [false,true]:
		var h := Home.new()
		root.add_child(h)
		h.setup(Plan.new())
		var shield: int = h.plan.top[0] if heavy else h.plan.cells[Vector3i(0,0,11)]
		var aim: int = h.plan.cells[Vector3i(0,13,3)]
		h._remove(shield,Vector3.ZERO,"hit")
		h._release()
		var body: RigidBody3D = h.moving[0].body
		body.position = Vector3(1.76,0.88,3.1)
		if heavy:
			body.rotation.x = PI*0.5
		h._compact()
		# Isolate the ballistic calculation before starting the solver.
		check(h.fire(Vector3(1.76,1.18,4.9),aim,2),"cover fire")
		for i in 60:
			h._fly()
			if h.phase!=h.FLIGHT:
				break
		check(h.hits==1 and h.crossed.has(shield) and h.reactivated==1,"cover contact")
		check((h.last_hit==shield and h.hp[aim]==100) if heavy else (
			h.last_hit!=shield and h.hp[aim]<100),"cover resistance")
		print("COVER ",h.plan.kg[shield]," kg, wall HP ",h.hp[aim]," hits ",h.hits)
		h.free()


func check_pile() -> void:
	var h := Home.new()
	root.add_child(h)
	h.setup(Plan.new())
	var brick: int = h.plan.cells[Vector3i(0,0,11)]
	var slab: int = h.plan.top[4]
	h._remove(brick,Vector3.ZERO,"hit")
	h._release()
	var ledge := h.plan.pose[slab].origin+Vector3.UP*0.195
	h.moving[0].body.position = ledge
	h._compact()
	h._remove(slab,Vector3.ZERO,"hit")
	h._compile()
	# Move the severed slab and roof clear so they cannot jam across
	# the intact walls and catch the brick a second time.
	for group in h.moving:
		if not group.ids.has(brick):
			group.body.position += Vector3.RIGHT*8
	check(not h.rest.has(brick) and h.reactivated==1,"suspended debris")
	h.phase = h.FALL
	await settle(h)
	check(h.rest[brick].origin.y<ledge.y-0.25,"brick did not fall")
	print("LEDGE ",ledge.y," -> ",h.rest[brick].origin.y)
	h.reset()
	# Isolate a hard contact well clear of the walls and falling roof.
	h._remove(brick,Vector3.ZERO,"hit")
	h._release()
	h.moving[0].body.position = Vector3(6,0.095,0)
	h._compact()
	h._remove(slab,Vector3.ZERO,"hit")
	h._compile()
	for group in h.moving:
		if group.ids.has(slab):
			group.body.position = Vector3(6,2,0)
	h.phase = h.FALL
	await settle(h)
	check(h.reactivated==1 and h.rest.has(brick),"slab must wake sleeping rubble")
	print("IMPACT_WAKE ",h.reactivated)
	h.free()


func run() -> void:
	check_cover()
	await check_pile()
	var h := Home.new()
	root.add_child(h)
	h.setup(Plan.new())
	# Put one detached brick at the base of a pier. It is no longer bonded
	# but can take compression. Removing the prop must release the column.
	var foot: int = h.plan.cells[Vector3i(0,5,0)]
	var above: int = h.plan.cells[Vector3i(0,5,1)]
	h._remove(foot,Vector3.ZERO,"hit")
	h._release()
	h._compact()
	h._compile()
	check(h.props.has(foot) and h.hp[above]>0 and h.braced_n>0 and h.balanced(),"prop")
	print("PROP ",h.braced_n)
	check(h.recover(foot,Vector3(-0.8,1,3.1)),"take")
	check(h.hp[above]==0 and h.decks>0 and h.props.is_empty(),"unpropped")
	await settle(h)
	check(not h.recover(foot,Vector3.ZERO),"duplicate")
	var groups := h.pile.get_child_count()
	var count := h.rest.size()
	for id in h.clusters.keys():
		if h.clusters[id].ids.size()>1:
			var n: int = h.clusters[id].ids.size()
			h._scatter(id,Vector3.BACK*1.5)
			h.phase = h.FALL
			check(h.moving.size()>=n,"not split")
			await settle(h)
			check(h.pile.get_child_count()>groups and h.rest.size()>=count,"lost fragment")
			print("SPLIT ",n," parts")
			break
	check(h.reactivated>0,"no split")
	h.reset()
	# Repeat without waiting for sleep. No more than one kernel in flight.
	var from := Vector3(1.2,1.18,4.9)
	var nshots := 0
	for i in 16:
		var id := -1
		for y in [2,5,8,0,11]:
			for j in 16:
				var key := Vector3i(0,(j+11+i*5)%16,y)
				if h.plan.cells.has(key) and h.hp[h.plan.cells[key]]:
					id = h.plan.cells[key]
					break
			if id>=0:
				break
		if id<0:
			id = h.debris().keys()[0]
		check(h.fire(from,id,2),"repeat")
		check(not h.fire(from,id,2),"parallel fire")
		nshots += 1
		for k in 60:
			await physics_frame
			await physics_frame
			h.tick()
			if h.phase!=h.FLIGHT:
				break
		check(h.balanced(),"burst balance")
	check(h.shots==16 and h.hits==16,"fifteen shot lock")
	await settle(h)
	print("BURST ",nshots," hits ",h.hits," reactivated ",h.reactivated," rest ",h.rest.size())
	h.free()
	var tower := Home.new()
	root.add_child(tower)
	tower.setup(Plan.new(true))
	check(tower.balanced() and tower.weak.is_empty() and tower.plan.kind.count(Plan.STEP)==12,"stairs")
	# Only shoot the upper wall. A deck that fails under an actual
	# falling slab must be distinguishable from a direct hit.
	var front: int = tower.plan.upper[Vector3i(0,2,0)]
	var sill: int = tower.plan.seats[front][0][0]
	check(tower.plan.kind[sill]==Plan.BEAM and tower.plan.pose[sill].origin.z>1.9,"stair sill")
	var upper: int = tower.plan.upper[Vector3i(0,11,11)]
	check(tower.fire(Vector3(1.2,1.18,4.9),upper,2),"upper floor shot")
	await settle(tower)
	print("UPPER ",tower.pierced," secondary ",tower.secondary)
	check(tower.hits==1 and tower.decks>0,"upper collapse")
	# A shot may leave the top deck wedged between walls. Also drop a
	# detached deck squarely on the middle floor to test penetration.
	tower.reset()
	var panel: int = tower.plan.top[3]
	tower._remove(panel,Vector3.ZERO,"hit")
	tower._compile()
	for group in tower.moving:
		if group.ids.has(panel):
			group.body.position = Vector3(0,4.5,0)
			group.body.rotation.y = PI*0.5
			group.body.angular_velocity = Vector3.ZERO
		else:
			group.body.position += Vector3.FORWARD*10
	tower.phase = tower.FALL
	await settle(tower)
	print("DROP ",tower.pierced," secondary ",tower.secondary)
	var holes := []
	for id in tower.plan.middle:
		if tower.hp[id]==0:
			holes.append(tower.plan.middle.find(id))
	print("BROKEN_STRIPS ",holes)
	check(tower.pierced>=1 and not holes.is_empty(),"floor penetration")
	tower.reset()
	tower._remove(sill,Vector3.ZERO,"hit")
	tower._compile()
	check(tower.hp[front]==0 and tower.hp[tower.plan.middle[1]]>0,"sill failure")
	if not failed:
		print("COLLAPSE_PASS")
	quit(int(failed))
