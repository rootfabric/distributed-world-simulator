extends "res://tests/research/fabric_planet/rubble_bench_test.gd"

const Piece = Tower.FragmentPanel
const Grid = Piece.Grid
const Slab = Tower.Slab


func compare(g: Piece,expected: Shader) -> void:
	var cold: Piece = g.child(g.source,g.spans)
	cold.compile_piece([],Vector3.ZERO,Color.WHITE,false)
	check(g.trace.transform==cold.trace.transform and g.shapes==cold.shapes,"unchanged transform and collider runs")
	check(g.trace.tiles.keys()==cold.trace.tiles.keys(),"same coverage")
	for k in g.trace.tiles:
		var a: Grid.Patch = g.trace.tiles[k]
		var b: Grid.Patch = cold.trace.tiles[k]
		if a.mesh==null or b.mesh==null:
			check(a.mesh==b.mesh,"same empty patch")
			continue
		check(a.mesh.surface_get_material(0).shader==expected,"original shader")
		check(a.mesh.get_faces()==b.mesh.get_faces(),"cold geometry matches cached")
		for i in 5:
			var xy := Vector3((k%4*16+2+i*3)*Slab.P,(k/4*16+1+i*3)*Slab.P,0)
			var start := g.local(xy+Vector3.BACK)
			var end := g.local(xy+Vector3.FORWARD)
			var x := g.trace.intersect_segment(start,end)
			var y := cold.trace.intersect_segment(start,end)
			check(x.is_empty()==y.is_empty() and (x.is_empty() or x.position.distance_to(y.position)<0.000001),"same pick")


func patch_test(b: Tower) -> void:
	var wall := b.walls[2]
	var shader := wall.shader
	var panel := Piece.new(wall.slab,wall.slab.boxes)
	# Opposite sides of a tile seam, then a distant blow. First blow
	# changes the centre of mass of a brittle panel.
	var kept := 0
	var rebuilt := 0
	for x in [1.47,1.53,5.30]:
		var pos := Vector3(x,0.47,0.30)
		var next := panel.strike(panel.local(pos),6800,Vector3.FORWARD)
		check(not next.is_empty() and not next.panels.is_empty(),"surviving panel")
		var result: Piece = next.panels[0]
		result.compile_piece([],Vector3(0.12,0.18,0.06),Color.WHITE,false)
		compare(result,shader)
		if panel.trace!=null:
			for k in panel.trace.tiles:
				if not (result.dirty & (1<<k)) and result.trace.tiles.has(k):
					check(result.trace.tiles[k]==panel.trace.tiles[k],"same resource outside halo")
					kept += 1
		rebuilt += result.trace.built
		panel = result
	check(kept>0,"local reuse")
	print("PATCH ",b.material_id," retained=",kept," built=",rebuilt)


func edge_test() -> void:
	var slab := Slab.new(0)
	var fragment := Piece.new(slab,[AABB(Vector3(8*Slab.P,6*Slab.P,0),Vector3(3*Slab.P,2*Slab.P,Slab.D))])
	var inside := [Slab.edge(8,6,true),Slab.edge(11,7,true),Slab.edge(10,8,false)]
	var outside := [Slab.edge(7,6,true),Slab.edge(8,5,false),Slab.edge(11,7,false),Slab.edge(10,8,true)]
	for key in inside+outside:
		slab.bonds[key] = 1.0
	var skin := fragment.materialize(true)
	check(skin.bonds.keys()==inside,"clip both crack endpoints, keep perimeter")
	check(fragment.materialize().bonds.size()==7 and slab.bonds.size()==7,"keep physical history")
	print("EDGE visible=",skin.bonds.size()," original=",slab.bonds.size())


func pile_test() -> void:
	scene.reset(false)
	var b := scene.models[2]
	b._drop_strips(4,1)
	b.step(1.0/60)
	var g: Dictionary = b.debris.active.front()
	var p: Vector3 = g.body.global_position
	var hit := {"kind":"active","key":0,"at":p}
	b.strike_visible(hit,Vector3.DOWN,24192)
	g = b.debris.active.front()
	var mesh = g.form.mesh
	var transform: Transform3D = g.form.trace.transform
	b._watch.clear()
	b.debris.park(b.debris.active.pop_front())
	check(g.owners.size()==1 and g.panel.shapes.size()>4,"single parked owner")
	check(g.batch.shape_owner_get_shape(g.owners[0],0)==g.panel.compound,"cached static collision")
	b.debris.unpark(0)
	g = b.debris.active[0]
	b._monitor(g)
	check(g.form.mesh==mesh and g.form.trace.transform==transform,"same pattern coordinates after wake")
	check(g.body.get_shape_owners().size()==g.panel.shapes.size(),"convex wake")
	print("PILE ",g.panel.shapes.size()," -> 1 -> ",g.body.get_shape_owners().size())


func budget() -> void:
	scene.reset(false)
	var b := scene.models[1]
	for level in 3:
		b._drop_strips(level,1)
	b.step(1.0/60)
	for g in b.debris.active:
		b.clashes._add(g.body,g.body.global_position,Vector3.UP,6000)
	for i in 3:
		b.clashes.resolve(b)
		check(b.clashes.queue.size()==2-i,"FIFO budget")
	check(b.clashes.delayed_panels==2 and b.clashes.max_panels==1,"bounded contact work")
	check(absf(b.balance())<0.001,"mass after deferred work")
	print("BUDGET jobs=",b.clashes.processed," delayed=",b.clashes.delayed_panels," max=",b.clashes.max_panels)


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	for b in scene.models:
		patch_test(b)
	edge_test()
	pile_test()
	budget()
	print("OPTIMIZATION failures=",errors)
	scene.free()
	quit(1 if errors else 0)
