extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/building_range.gd")
const Tower = Scene.Tower
var errors := 0
var checks := 0
var scene: Scene


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",why)


# Rendering uploads single-precision coordinates even in a double build.
func same_shape(faces: PackedVector3Array,vertices: PackedVector3Array) -> bool:
	if faces.size()!=vertices.size():
		return false
	for i in faces.size():
		if not faces[i].is_finite() or not vertices[i].is_finite() or faces[i].distance_to(vertices[i])>0.000001:
			return false
	return true


func verify(b: Tower) -> void:
	check(absf(b.balance())<0.001,"mass at rest")
	check(not b.busy() and b._watch.is_empty(),"rest")
	check(b.deck_losses+b.decks.size()==b.levels,"deck count")
	for item in b.debris.parked:
		check(item.batch is StaticBody3D and item.body.position.is_finite() and not item.owners.is_empty(),"parked shape")
	for e in b.history:
		if e.cause=="impact":
			var seen := false
			for hit in b.events:
				if hit.shot==e.shot and hit.floor==e.floor and hit.tick==e.tick:
					seen = true
			check(seen and e.joules>0 and e.ratio>1,"contact caused failure")
	for w in b.walls:
		if not w.live:
			continue
		for tile in w.tiles:
			if tile.get_child_count()>0:
				check(same_shape(tile.get_child(0).shape.get_faces(),tile.get_child(1).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]),"collision triangles")


func trial(levels: int,upper: bool,power: int,secondary := true) -> void:
	scene.floors = levels
	scene.power = power
	scene.top = upper
	scene.reset(false)
	var index := 2*(levels-1) if upper else 0
	var data := []
	for b in scene.models:
		b.secondary = secondary
		check(b.walls.size()==2*levels and b.decks.size()==levels,"blueprint")
		check(absf(b.balance())<0.001,"initial mass")
		check(b.walls[index].slab.density==b.debris.density,"density")
		check(not b.impact(index,Vector2(1.4,1.4),24192),"window")
		check(b.hits==0,"window remains open")
		data.append({"material":b.material_id,"stock_kg":b.stock,"results":[]})
	await physics_frame
	var worst := 0.0
	for k in 3:
		scene._guide()
		var steps := 0
		while scene._busy() and steps<2100:
			await physics_frame
			steps += 1
			for b in scene.models:
				worst = maxf(worst,absf(b.balance()))
		check(not scene._busy(),"settling timeout")
		if scene._busy():
			print("TIMEOUT ",scene.status)
			return
		for j in 3:
			var b := scene.models[j]
			var wall := b.walls[index]
			var slab := wall.slab
			var landed: bool = b.hits>(0 if k==0 else data[j].results[k-1].hits)
			var row := {"hits":b.hits,"lost":b.deck_losses,"holes":slab.holes-slab.voids.size(),
				"cracks":slab.broken,"impact_us":b.last.impact if landed else 0,
				"peak":b.peak,"contacts":b.contacts,"direct_tiles":b.last.tiles if landed else 0,
				"peak_dent_mm":slab.peak*1000 if slab is Tower.Steel else 0}
			data[j].results.append(row)
			if k==0:
				check(b.hits==1,"first hit")
				if power==0 and b.material_id=="steel":
					check(row.peak_dent_mm>0 and row.holes==0 and row.cracks==0,"ductile response")
					check(row.direct_tiles>0 and row.direct_tiles<8,"local publication")
					check(absf(slab.mass-slab.material_kg)<0.001,"bend preserves mass")
				for i in b.walls.size():
					if i!=index:
						check(b.walls[i].builds==8,"other walls not recompiled")
	var before := scene.schedule.visits
	for tick in 120:
		await physics_frame
	check(scene.schedule.visits==before,"idle")
	check(worst<0.001,"transient mass")
	for j in 3:
		var b := scene.models[j]
		verify(b)
		data[j].history = b.history
		if b.material_id=="steel":
			check((b.deck_losses>0)==(power==1),"steel needs higher energy")
		if not upper and b.material_id!="steel":
			check(b.deck_losses==levels,"lost base")
		if upper and secondary and power==0 and b.material_id=="concrete":
			check(b.deck_losses==levels and b.history.size()==levels,"progressive collapse")
			for n in levels:
				check(b.history[n].floor==levels-n and b.history[n].cause==("shot" if n==0 else "impact"),"contact order")
		if upper and not secondary:
			check(b.deck_losses<=1,"secondary disabled")
		print("CASE ",levels," ",b.material_id," top=",upper," p=",power," secondary=",secondary," fallen=",b.deck_losses," contacts=",b.contacts," actions=",b.history.map(func(e):return str(e.floor)+e.cause))
	print("TRIAL ",JSON.stringify({"levels":levels,"upper":upper,"energy":Scene.ENERGIES[power],
		"secondary":secondary,"worst_mass_error_kg":worst,"houses":data}))


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	for levels in [3,5]:
		for power in 2:
			for upper in [true,false]:
				await trial(levels,upper,power)
		await trial(levels,true,0,false)
	print("BUILDING_TEST ",checks," errors ",errors)
	scene.free()
	quit(1 if errors else 0)
