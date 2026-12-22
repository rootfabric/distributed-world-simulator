extends SceneTree
const Flex = preload("res://scripts/research/fabric_planet/crash_flex.gd")
var errors := 0
var checks := 0


func check(ok: bool, title: String) -> void:
	checks += 1
	if not ok:
		print("FAIL ",title)
		errors += 1


func _initialize() -> void:
	call_deferred("run")


func owners(d: Flex) -> void:
	var seen := {}
	for b in d.bodies:
		for i in b.ids.size():
			var owner_id: int = b.shape_find_owner(i)
			var id: int = b.part_by_owner[owner_id]
			var node: CollisionShape3D = b.shape_owner_get_owner(owner_id)
			check(not seen.has(id) and id in b.ids,"unique owner")
			seen[id] = true
			check(d.shapes[id]==node and d.cells[id].active_surface==node.shape,"live collider")
			var at: Vector3 = d.stock.parts[id].at+d.cells[id].spring*0.5
			check((node.position+b.pivot).distance_to(at)<1e-6,"collider offset")
	check(seen.size()==d.cells.size(),"coverage")


func actual(k: int, mode: int, level: int, expected: int) -> void:
	var d := Flex.new()
	d.materials = false
	root.add_child(d)
	var p := Flex.preset(mode,level)
	var kg: float = Flex.Stock.new(k).kg
	d.setup(k,p.height,p.v*kg/0.2,p.tilt,p.barrier)
	var original := {}
	for id in d.cells:
		original[id] = d.shapes[id].shape
	owners(d)
	await physics_frame
	d.launch()
	var touched := false
	var first := -1
	for i in 1100:
		d.step(1.0/60)
		if not touched and d.hits:
			touched = true
			owners(d)
			first = d.hits[0].part
			check(d.hits[0].stage==expected,"severity at first contact")
			var cell: Flex.Cage = d.cells[first]
			check(cell.spring.length()>0.0 and cell.active_surface!=cell.surface,"temporary compression")
			if expected==1:
				var bottom := INF
				for vertex in cell.active_surface.points:
					bottom = minf(bottom,vertex.y)
				check(bottom>-cell.size.y*0.5 and cell.depth==0.0,"squash without yield")
			if expected==2:
				check(cell.surface!=original[first] and cell.depth>0.005,"dent")
				check(d.cells[0].depth==0.0 and d.rebuilds==4,"local response")
			if expected==3:
				var frame: Flex.Cage = d.cells[0]
				var middle := frame.displacement(Vector3.ZERO)
				var end: Vector3 = Vector3.RIGHT*frame.size.x*0.5
				var chord := (frame.displacement(end)+frame.displacement(-end))/2.0
				check(middle.distance_to(chord)>0.001,"curved frame")
				check(frame.surface!=original[0] and d.lost==0,"bent without split")
			if expected==4:
				check(d.lost>0 and d.lost<d.cells.size()/2,"localized fracture")
				for id in d.hits[0].broken:
					check(d.cells[id].surface!=original[id],"detached part keeps dent")
		await physics_frame
		if not d.busy():
			break
	check(touched and not d.busy() and not d.springs,"settled")
	owners(d)
	for id in d.cells:
		var cell: Flex.Cage = d.cells[id]
		check(cell.compression==Vector3.ZERO and cell.spring==Vector3.ZERO,"relaxed")
		check(d.shapes[id].shape==cell.surface,"residual shape")
		if expected==1:
			check(cell.surface==original[id] and cell.depth==0.0,"full elastic recovery")
	if expected>=2:
		check(d.cells[first].depth>0 and d.cells[first].surface!=original[first],"survives rest")
	d.free()
	await physics_frame


func isolate() -> void:
	var d := Flex.new()
	d.materials = false
	root.add_child(d)
	d.setup(1,8,Vector3.ZERO,Vector3.ZERO,false)
	var b = d.bodies[0]
	b.freeze = false
	b.rotation = Vector3(0.16,-0.3,0.77)
	b.linear_velocity = Vector3(0.4,1.2,-2.3)
	b.angular_velocity = Vector3(1.0,2.1,-1.0)
	var momentum: Vector3 = b.mass*b.linear_velocity
	var center: Vector3 = b.position
	var id := 2
	var point: Vector3 = d.stock.parts[id].at+Vector3.RIGHT*0.13
	var event := {"point":point,"id":id,"normal":Vector3.LEFT,"speed":29.0,
		"energy_v2":841.0,"surface":"Barrier"}
	for i in 6:
		b.impacts.append(event)
	d._impact(b)
	var after := Vector3.ZERO
	var moment := Vector3.ZERO
	for body in d.bodies:
		after += body.mass*body.linear_velocity
		moment += body.mass*body.position
	check(momentum.distance_to(after)<0.001,"momentum")
	check((moment/d.stock.kg).distance_to(center)<0.00001,"centroid")
	check(d.hits[0].patches==[id] and d.hits[0].broken==[id],"contact coalescing")
	check(absf(d.hits[0].work-0.275*841*d.stock.kg)<0.001,"single work budget")
	owners(d)
	d.free()


func run() -> void:
	for k in 3:
		await actual(k,0,0,1)
		await actual(k,0,1,2)
		await actual(k,1,1,3)
		await actual(k,2,2,4)
	isolate()
	print("FLEX_TEST ",checks," errors ",errors)
	quit(int(errors>0))
