extends SceneTree
const Rig = preload("res://scripts/research/fabric_planet/crash_rig.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
var schedule := Schedule.new()
var failed := false
const Flex = preload("res://scripts/research/fabric_planet/crash_flex.gd")
var loaded := "--loaded" in OS.get_cmdline_user_args()
var layered := "--plain" not in OS.get_cmdline_user_args()
var materials := "--uniform" not in OS.get_cmdline_user_args()
var flex := "--rigid" not in OS.get_cmdline_user_args()


func _initialize() -> void:
	call_deferred("run")


func check(value: bool, title: String) -> void:
	if not value:
		print("FAIL ",title)
		failed = true


func stats(samples: Array) -> Dictionary:
	samples.sort()
	return {"p50":samples[samples.size()/2],"p95":samples[ceili(0.95*samples.size())-1],
		"max":samples.back(),"n":samples.size()}


func idle() -> int:
	var n := schedule.visits
	var samples := []
	for j in 130:
		var start := Time.get_ticks_usec()
		schedule.step(1.0/60)
		await physics_frame
		if j>=10:
			samples.append(Time.get_ticks_usec()-start)
	check(n==schedule.visits and not schedule.active,"idle activity")
	return stats(samples).p50


func verify_groups(rig: Rig) -> void:
	var total := 0.0
	var owner := {}
	for b in rig.bodies:
		total += b.mass
		var pivot := Vector3.ZERO
		for id in b.ids:
			pivot += rig.stock.parts[id].kg*rig.stock.parts[id].at
		if rig.payload and b.ids[0]==0:
			pivot += rig.stock.parts[0].at*rig.payload.kg+rig.payload.moment
		check(pivot.distance_to(b.mass*b.pivot)<0.001,"centroid")
		check(b.transform.is_finite() and b.position.y>=-0.03,"escape")
		check(not rig.wall or b.position.x<Rig.WALL_X+0.03,"barrier")
		for id in b.ids:
			check(not owner.has(id),"duplicate")
			owner[id] = b
	check(owner.size()==rig.stock.parts.size() and absf(total-rig.stock.kg)<0.001,"loss")
	check(owner.size()==rig.wear.size() and rig.lost+1==rig.bodies.size(),"count")
	for i in range(1,rig.stock.parts.size()):
		check((owner[i]!=owner[rig.stock.parts[i].parent])==(rig.wear[i]>=1.0),"connectivity")


func trial(k: int, mode: int, level: int) -> Dictionary:
	var preset := Rig.preset(mode,level)
	var mass: float = Rig.Stock.new(k).kg
	var start_setup := Time.get_ticks_usec()
	var rig: Rig = Flex.new() if flex else Rig.new()
	if flex:
		(rig as Flex).materials = materials
		if layered and materials:
			(rig as Flex).layers = Flex.Layers.new()
	if loaded and flex and layered and materials:
		rig.payload = Rig.Payload.new(k)
		mass += rig.payload.kg
	var force: Vector3 = preset.v*mass/Rig.PUSH_TIME
	root.add_child(rig)
	rig.setup(k,preset.height,force,preset.tilt,preset.barrier)
	var setup_us := Time.get_ticks_usec()-start_setup
	check(rig.bodies.size()==1 and rig.bodies[0].get_shape_owners().size()==rig.stock.parts.size(),"compiled")
	var data := {"setup_us":setup_us,"kind":k,"mode":mode,"level":level,"kg":mass,"height":rig.height,
		"force_n":[force.x,force.y,force.z],"links":rig.wear.size()-1,"before":await idle()}
	var samples := []
	var split := []
	var old := 0
	var impact := []
	var count := 0
	var visits := schedule.visits
	rig.launch()
	schedule.wake(rig)
	for j in 1500:
		var start := Time.get_ticks_usec()
		schedule.step(1.0/60)
		await physics_frame
		var elapsed := Time.get_ticks_usec()-start
		samples.append(elapsed)
		if count!=rig.hits.size():
			count = rig.hits.size()
			impact.append(elapsed)
		if rig.lost!=old:
			old = rig.lost
			split.append(elapsed)
			verify_groups(rig)
		if not rig.busy():
			break
	check(not rig.busy() and rig.hits.size()>0,"contact and rest")
	check(schedule.visits-visits==rig.ticks,"visits")
	verify_groups(rig)
	for b in rig.bodies:
		check(b.freeze,"moving")
	if mode==0 and not rig.hits.is_empty():
		check(absf(rig.hits[0].speed-sqrt(2*Rig.GRAVITY*rig.height))<0.5,"free fall")
		if flex:
			var d := rig as Flex
			if d.layers:
				check(d.peak_stage==[1,2 if k==2 else 1,4][level],"layer drop")
			else:
				check(d.peak_stage==[1,2,4][level],"drop response")
		else:
			check(rig.lost==0 if level==0 else rig.lost>0,"drop response")
	if mode==1:
		check(rig.hits.size()>0 and rig.hits[0].surface=="Barrier","side hit")
	if flex:
		var d := rig as Flex
		if d.payload:
			data.payload = d.payload.report()
			check(data.payload.visits>0 and data.payload.kg>0.0,"internal load")
		if d.layers:
			var l := d.layers
			check(l.moving.is_empty() and l.nodes>=l.original,"recompiled")
			if level==2:
				check(d.peak_stage==4 and rig.lost>0,"severe separation")
			if not d.payload and k==1 and mode==1 and level==1:
				check(l.cracked==2 and not l.shattered,"cracked only")
			check(l.shards==3*l.shattered and l.shattered<=l.cracked,"fragment count")
			data.layers = {"logical":l.nodes,"parts":l.original,"visits":l.visits,
				"leaks":l.leaks,"cracks":l.cracked,"shattered":l.shattered,"shards":l.shards,
				"damper":l.peak_travel,"stops":l.stop_hits,"hub":l.peak_hub,"axle":l.peak_axle,
				"insert":l.spent,"core":l.peak_core,"joint_failures":l.break_modes,
				"external":rig.lost-2*l.shattered}
		data.stage = d.peak_stage
		data.peak_tyre = d.peak_tyre
		data.tyre_set = d.tyre_set
		data.rim_set = d.rim_set
		data.shell_set = d.shell_set
		data.stages = d.stages
		data.spring = d.peak_spring
		data.permanent = d.permanent
		data.rebuilds = d.rebuilds
		data.bend = d.frame_bend
		data.elastic_updates = 0
		for id in d.cells:
			var cell: Flex.Cage = d.cells[id]
			data.elastic_updates += cell.compression_steps
			check(cell.spring==Vector3.ZERO and cell.surface==d.shapes[id].shape,"full relaxation")
		check(data.elastic_updates>0,"no compression")
		if mode==0 and level==0:
			check(data.permanent==0 and data.rebuilds==0 and rig.lost==0,"elastic only")
		if not d.layers and mode!=0 and level==1:
			check(d.peak_stage==3 and d.frame_bend>0 and rig.lost==0,"frame bend")
		if not d.layers and level==2:
			check(d.peak_stage==4 and rig.lost>0,"local separation")
		check(d.springs.is_empty() and d.peak_spring>0.0,"spring recovery")
		check(d.peak_stage==1 or d.permanent>0.0,"permanent deformation")
		for hit in d.hits:
			check(hit.joint_work+hit.inner_work+hit.tyre_work+hit.layer_work<=hit.work+0.001,"joint budget")
			for id in hit.broken:
				check(id in hit.patches or (d.layers and d.stock.parts[id].style=="shard"),"remote tear")
	data.impact_peak = impact.max() if impact else 0
	data.lost = rig.lost
	data.hits = rig.hits
	data.total_us = samples.reduce(func(a,b):return a+b,0)
	data.frame = stats(samples)
	data.split_peak = 0 if split.is_empty() else split.max()
	data.after = await idle()
	if rig.payload:
		check(data.payload==rig.payload.report(),"payload at rest")
	if data.has("layers"):
		check(data.layers.visits==(rig as Flex).layers.visits,"layer activity at rest")
	print("TRIAL ",k," ",mode," ",level," lost ",rig.lost," ticks ",rig.ticks,
		" stage ",data.get("stage",0)," mm ",roundi(1000*data.get("permanent",0))," peak ",data.frame.max)
	schedule.active.clear()
	rig.free()
	await physics_frame
	return data


func run() -> void:
	var trials := []
	for k in 3:
		for mode in 3:
			var previous := -1
			for level in 3:
				var data := await trial(k,mode,level)
				if not data.has("layers"):
					check(data.lost>=previous if flex else data.lost>previous,"severity ordering")
				previous = data.lost
				trials.append(data)
	print("CRASH_BENCH ",JSON.stringify({"loaded":trials[0].has("payload"),"layered":layered and materials and flex,"materials":materials and flex,"flex":flex,"cpu":OS.get_processor_name(),"unit":"us",
		"failed":failed,"trials":trials}))
	quit(int(failed))
