extends SceneTree
const Flex = preload("res://scripts/research/fabric_planet/crash_flex.gd")
var failed := false


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		print("FAIL ",label)


func assemble(k: int, preset: Dictionary, pressure := 220, joint := 0, plies := 4) -> Flex:
	var d := Flex.new()
	d.layers = Flex.Layers.new()
	d.layers.pressure = pressure
	d.layers.joint_mode = joint
	d.layers.plies = plies
	root.add_child(d)
	d.setup(k,preset.height,preset.v*Flex.Stock.new(k).kg/Flex.PUSH_TIME,preset.tilt,preset.barrier)
	check(d.bodies.size()==1 and d.shapes.size()==d.layers.original,"one body")
	return d


func settle(d: Flex) -> void:
	await physics_frame
	if not d.busy():
		d.launch()
	check(not d.service() and not d.relaunch(),"in flight")
	for i in 1500:
		d.step(1.0/60)
		await physics_frame
		if not d.busy():
			break
	check(not d.busy() and d.hits and d.layers.moving.is_empty(),"settle")
	var mass := 0.0
	for body in d.bodies:
		check(body.freeze and body.ids.size()==body.get_shape_owners().size(),"owners")
		mass += body.mass
	check(absf(mass-d.stock.kg)<0.001,"mass")


func run() -> void:
	var depths := []
	for pressure in [120,220,320]:
		var p := Flex.preset(0,1)
		p.height = 9.0
		var d := assemble(1,p,pressure)
		var l := d.layers
		await settle(d)
		depths.append(d.rim_set)
		print("pressure ",pressure," tyre_mm ",1000*d.peak_tyre," rim_mm ",1000*d.rim_set," damper_mm ",1000*l.peak_travel)
		check(not l.leaks and is_equal_approx(l.peak_travel,0.115) and l.stop_hits==4,"end stop")
		for id in l.wheels:
			check(l.records[id].stroke==0 and l.records[id].pressure==pressure,"damper return")
		d.free()
	check(depths[0]>depths[1] and depths[1]>depths[2],"pneumatics")
	var hard := assemble(1,Flex.preset(0,2))
	await settle(hard)
	var stack := hard.layers
	check(stack.leaks==4 and stack.peak_hub==1.0 and stack.peak_axle==1.0,"progressive damage")
	for id in stack.wheels:
		check(stack.records[id].pressure==0 and absf(hard.shapes[id].rotation.x)>0.1,"camber")
	check(not hard.relaunch(),"no reassembly")
	print("burst ",stack.leaks," hub ",stack.peak_hub," shaft ",stack.peak_axle)
	hard.free()
	for severity in [1,2]:
		var d := assemble(1,Flex.preset(1,severity))
		var l := d.layers
		var initial := d.stock.parts.duplicate(true)
		await settle(d)
		var shards := 0
		for id in d.stock.parts.size():
			var part: Dictionary = d.stock.parts[id]
			if part.style=="shard":
				shards += 1
				var pane: int = id if id<l.original else part.parent
				check(is_equal_approx(initial[pane].kg,part.kg*3),"glass mass")
		print("side ",severity," cracks ",l.cracked," broken panes ",l.shattered," shards ",shards)
		check(l.cracked>=2 and shards==l.shards and shards==6*(severity-1),"glazing")
		d.free()
	var reference := []
	for plies in [1,4,64]:
		var d := assemble(2,Flex.preset(2,1),220,0,plies)
		var l := d.layers
		await settle(d)
		var result := [l.visits,d.rebuilds,d.ticks,d.peak_stage,d.lost,snappedf(d.frame_bend,0.000001)]
		print("plies ",plies," logical ",l.nodes," shapes ",d.shapes.size()," core ",l.peak_core," response ",result)
		if not reference:
			reference = result
		check(l.peak_core==1.0 and d.shapes.size()==25 and d.bodies.size()==1 and result==reference,"equivalent plies")
		d.free()
	for repaired in [false,true]:
		var d := assemble(1,{"height":0.6,"v":Vector3.RIGHT*11,"tilt":Vector3.ZERO,"barrier":true})
		await settle(d)
		var l := d.layers
		var id: int = l.bumpers[1]
		var first := l.spent
		check(first>0.75 and first<0.85 and not d.cells[id].local_depth,"insert first hit")
		if repaired:
			var wear := d.wear.duplicate()
			var before: float = d.shapes[id].position.x
			check(d.service()==1 and d.service()==0 and l.spent==0.0,"replace")
			check(d.wear==wear and d.shapes[id].position.x>before+0.06,"restore geometry")
		check(d.relaunch(),"second hit")
		await settle(d)
		print("repair ",repaired," first ",first," second ",l.spent," dent_mm ",1000*d.cells[id].local_depth)
		check((d.cells[id].local_depth==0.0)==repaired,"renewable protection")
		d.free()
	var failures := []
	for joint in [1,2,3]:
		var d := assemble(1,Flex.preset(1,1),220,joint)
		var l := d.layers
		var count := 0
		while d.wear[5]<1.0 and count<10:
			l.joint_load(5,115.0,5000.0,90.0,Vector3.RIGHT,5600.0,d.wear)
			count += 1
		print("joint ",joint," hits ",count," wear ",d.wear[5]," slip ",l.records[5].slip)
		failures.append(count)
		if joint==1:
			check(d.wear[5]==0.0,"weld endurance")
			l.joint_load(5,270.0,18000.0,90.0,Vector3.RIGHT,5600.0,d.wear)
		check(l.break_modes[joint]==1 and d.wear[5]==1.0,"joint failure")
		d.free()
	check(failures[0]>failures[1] and failures[1]>failures[2],"joint modes")
	print("LAYERS_TEST failed=",failed)
	quit(int(failed))
