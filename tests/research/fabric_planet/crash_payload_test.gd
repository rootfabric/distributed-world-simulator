extends SceneTree
const Flex = preload("res://scripts/research/fabric_planet/crash_flex.gd")
var failed := false


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	if not ok:
		print("FAIL ",label)
		failed = true


func verify(d: Flex) -> void:
	var total := 0.0
	var roots := 0
	for b in d.bodies:
		total += b.mass
		check(b.ids.size()==b.get_shape_owners().size(),"extra shapes")
		if not b.ids.has(0):
			continue
		roots += 1
		var pieces := []
		for id in b.ids:
			pieces.append(d.stock.parts[id])
		for m in d.payload.modules:
			check(m.offset.abs().max(m.clearance)==m.clearance,"bay clearance")
			check(m.wear==1.0 or m.offset==Vector3.ZERO,"restraint")
			pieces.append({"at":d.stock.parts[0].at+m.at+m.offset,"kg":m.kg,"size":m.size})
		var moment := Vector3.ZERO
		var inertia := Vector3.ZERO
		var mass := 0.0
		for p in pieces:
			mass += p.kg
			moment += p.at*p.kg
			for axis in 3:
				for j in 3:
					if j!=axis:
						inertia[axis] += p.kg*(pow(p.at[j]-b.pivot[j],2)+pow(p.size[j],2)/12.0)
		check(absf(mass-b.mass)<0.001 and moment.distance_to(b.pivot*b.mass)<0.001,"group mass center")
		check(inertia.distance_to(b.inertia)<0.001,"inertia")
	check(absf(total-d.stock.kg)<0.001 and roots==1,"exactly one payload")


func assemble(kind: int, mode: int, level: int, mounts := 0, cells := 64) -> Flex:
	var p := Flex.preset(mode,level)
	var d := Flex.new()
	d.layers = Flex.Layers.new()
	d.payload = Flex.Payload.new(kind,mounts,cells)
	root.add_child(d)
	var mass: float = Flex.Stock.new(kind).kg+d.payload.kg
	d.setup(kind,p.height,p.v*mass/Flex.PUSH_TIME,p.tilt,p.barrier)
	check(d.bodies.size()==1 and d.bodies[0].pivot.is_equal_approx(d.stock.center),"one loaded body")
	check(d.start_speed.is_equal_approx(p.v) and d.stock.kg==[118,1336,4392][kind],"start conditions")
	verify(d)
	return d


func settle(d: Flex) -> void:
	await physics_frame
	if not d.busy():
		d.launch()
	var n := 0
	for i in 1500:
		d.step(1.0/60)
		await physics_frame
		if n!=d.hits.size():
			verify(d)
			n = d.hits.size()
		if not d.busy():
			break
	check(not d.busy() and n>0,"contact and rest")
	for event in d.hits:
		var sum: float = event.inner_work+event.tyre_work+event.layer_work+event.joint_work
		check(event.inner_work>=0 and sum<=event.work+0.001,"work")
	verify(d)


func run() -> void:
	for kind in 3:
		for level in [0,2]:
			var d := assemble(kind,0,level)
			var p := d.payload
			await settle(d)
			print("drop ",kind," level ",level," kg ",d.stock.kg," loose ",p.loose," failures ",p.failures," stops ",p.strikes)
			if level==0:
				check(p.loose==0 and p.failures==0 and p.peak_shift==0.0,"minor impact")
			else:
				check(p.loose==p.modules.size() and p.strikes>0 and d.bodies.size()>1,"split with load")
				check(p.modules.back().damage==1.0,"broken cargo")
				if kind:
					check(p.isolated and p.leak and not p.drive,"supply shutoff")
			d.free()
	for mounts in [0,1,2]:
		var d := assemble(1,1,1,mounts)
		var p := d.payload
		await settle(d)
		print("mounts ",mounts," first ",JSON.stringify(p.report()))
		check(d.bodies.size()==1,"intact shell")
		if mounts==0:
			check(p.loose==2 and p.drive and p.strikes>0,"loose but operational")
			var previous: float = p.modules[1].damage
			check(d.relaunch(),"repeat")
			await settle(d)
			print("second ",JSON.stringify(p.report()))
			check(p.modules[1].damage>previous and p.isolated and not p.drive and d.bodies.size()==1,"internal failure")
		elif mounts==1:
			check(p.loose>2,"weak mounts")
		else:
			check(p.loose==0 and p.failures==0 and p.drive,"reinforced")
		d.free()
	var baseline := []
	for cells in [8,64,2048]:
		var times := []
		for i in 35:
			var start := Time.get_ticks_usec()
			var package := Flex.Payload.new(1,0,cells)
			times.append(Time.get_ticks_usec()-start)
			check(package.elements==cells+24,"logical count")
		times.sort()
		var d := assemble(1,1,1,0,cells)
		await settle(d)
		var p := d.payload
		var result := [d.shapes.size(),d.bodies.size(),d.ticks,p.visits,p.loose,p.failures,
			snappedf(p.modules[1].damage,0.000001),snappedf(p.peak_shift,0.000001)]
		print("cells ",cells," elements ",p.elements," compile_us ",times[17]," response ",result)
		if not baseline:
			baseline = result
		check(result==baseline and p.modules.size()==4 and d.shapes.size()==16,"compiled battery")
		d.free()
	print("PAYLOAD_TEST failed=",failed)
	quit(int(failed))
