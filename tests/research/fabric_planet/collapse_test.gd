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


func run() -> void:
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
	check(h.shots==16,"fifteen shot lock")
	await settle(h)
	print("BURST ",nshots," hits ",h.hits," reactivated ",h.reactivated," rest ",h.rest.size())
	h.free()
	var tower := Home.new()
	root.add_child(tower)
	tower.setup(Plan.new(true))
	check(tower.balanced() and tower.weak.is_empty() and tower.plan.kind.count(Plan.STEP)==12,"stairs")
	# Only shoot the upper wall. A deck that fails under an actual
	# falling slab must be distinguishable from a direct hit.
	var upper: int = tower.plan.upper[Vector3i(0,5,10)]
	check(tower.fire(Vector3(-1.2,1.18,4.9),upper,2),"upper floor shot")
	await settle(tower)
	print("DROP ",tower.pierced," secondary ",tower.secondary)
	check(tower.pierced>=1 and tower.decks>=2,"floor penetration")
	if not failed:
		print("COLLAPSE_PASS")
	quit(int(failed))
