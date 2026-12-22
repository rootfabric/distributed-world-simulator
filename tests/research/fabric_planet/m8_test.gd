extends SceneTree
const View = preload("res://scripts/research/fabric_planet/m8_range.gd")
const Home = View.Home
const S = Home.Slab
var checks := 0
var errors := 0
var view: View


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		push_error(why)
		errors += 1


func rest(h: Home) -> void:
	check(absf(h.balance())<0.001,"pending mass")
	check(not h.impact(4,View.GUIDE[0],1200),"impact during motion")
	view.schedule.wake(h)
	view.schedule.wake(h)
	check(view.schedule.active.size()==1,"duplicate wake")
	await physics_frame
	check(absf(h.balance())<0.001,"moving mass")
	for j in 900:
		if not h.busy():
			break
		await physics_frame
	check(not h.busy() and view.schedule.active.is_empty(),"settle timeout")
	check(absf(h.balance())<0.001,"parked mass")
	for g in h.debris.parked:
		check(g.body is StaticBody3D and g.body.position.is_finite(),"static debris")


func snapshots(h: Home) -> Array:
	var result := []
	for wall in h.walls:
		for tile in wall.tiles:
			result.append(tile.get_instance_id())
	return result


func geometry(w: Home.Wall) -> void:
	# Compare every surviving collider with a fresh rebuild, including
	# unchanged neighbours along the edge of the crater.
	for i in w.COUNT:
		var shape := Home.Wall.Target.Surface.new()
		var pts := shape.build(w.slab,Rect2i(i%4*16,i/4*16,16,16))
		var tile: Node = w.tiles[i]
		if pts.is_empty():
			check(tile.get_child_count()==0,"void collision")
			continue
		check(tile.get_child(0).shape.get_faces()==pts,"stale collider")
		check(tile.get_child(1).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size()==pts.size(),"mesh size")


func run() -> void:
	view = View.new()
	root.add_child(view)
	await physics_frame
	var h := view.home
	var w := h.walls[0]
	var initial := snapshots(h)
	check(initial.size()==64 and h.decks.size()==4 and h.ends.size()==4,"blueprint")
	check(absf(h.stock-166699.0488)<0.001 and absf(h.balance())<0.001,"initial mass")
	check(is_equal_approx(w.area,34*S.P*S.D),"window area")
	check(is_equal_approx((w.force+h.walls[1].force)/9.81+h.ends[0].kg,h.stock/2),"initial reactions")
	check(not h.impact(0,Vector2(1.4,1.5),43008),"fire through window")
	check(not h.impact(8,Vector2.ZERO,1000) and not h.impact(0,Vector2.ZERO,NAN),"invalid")
	check(h.impact(0,View.GUIDE[0],1200),"chip")
	print("CHIP ",h.last)
	var after := snapshots(h)
	var changes := 0
	for i in 64:
		changes += int(initial[i]!=after[i])
	check(changes==1 and h.last.tiles==1 and h.last.supports==2,"one tile")
	check(not h.broken_walls and h.decks.size()==4,"small hit")
	geometry(w)
	await rest(h)
	check(h.impact(0,View.GUIDE[1],24192),"pier")
	print("BREACH ",h.last)
	check(w.live and w.ratio>0.75 and w.ratio<1 and h.last.tiles==4,"partial breach")
	geometry(w)
	await rest(h)
	check(h.impact(0,View.GUIDE[2],24192),"loss")
	print("COLLAPSE ",h.last)
	check(w.ratio>1 and not w.live and w.tiles.is_empty(),"failed member")
	check(not h.walls[2].live and not h.walls[3].live and h.walls[1].live,"vertical cascade")
	check(h.deck_losses==2 and h.decks.has(2) and h.decks.has(3) and h.ends.size()==3,"limited cascade")
	check(is_equal_approx(h.walls[1].force,h.walls[1].slab.mass*9.81),"unload rear")
	check(snapshots(h)==initial.slice(8,16)+initial.slice(32),"other walls unchanged")
	await rest(h)
	var heights := []
	for g in h.debris.parked:
		if is_equal_approx(g.kg,Home.DECK_KG/3):
			heights.append(g.body.position.y)
			check(g.body.position.y<g.start_y-0.2,"deck displacement")
	heights.sort()
	print("DECK heights ",heights," mass error ",h.balance())
	check(heights.size()==6 and heights[2]<2.8 and heights[5]<5.9,"physical descent")
	check(not h.impact(0,View.GUIDE[0],1200),"dead wall")
	var old := view.schedule.visits
	for i in 30000:
		view.schedule.step(1.0/60)
	check(view.schedule.visits==old,"idle wake")
	# Repeat from the rear, on the other bay. No hardcoded target or shot count.
	view.reset(false)
	h = view.home
	for p in [View.GUIDE[1],View.GUIDE[2]]:
		check(h.impact(5,p,24192),"rear hit")
		await rest(h)
	check(not h.walls[5].live and h.walls[4].live and h.decks.has(0) and h.decks.has(1),"mirror")
	view.reset(false)
	h = view.home
	for p in [View.GUIDE[1],View.GUIDE[2],Vector2(5.55,0.95)]:
		if not h.walls[2].live:
			break
		check(h.impact(2,p,24192),"upper hit")
		await rest(h)
	check(h.last.no_section and h.deck_losses==1 and h.broken_walls==1 and h.decks.has(0) and h.walls[0].live,"roof only")
	print("ROOF ",h.last)
	view.reset(true)
	for i in 1600:
		await physics_frame
		if not view.auto:
			break
	check(view.stage==3 and not view._busy() and not view.auto and view.home.deck_losses==2,"demo")
	print("DEMO ",view.status)
	print("M8_TEST ",checks," errors ",errors)
	quit(int(errors>0))
