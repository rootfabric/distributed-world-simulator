extends SceneTree
const Rig = preload("res://scripts/research/fabric_planet/crash_rig.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
var schedule := Schedule.new()
var failed := false
const Flex = preload("res://scripts/research/fabric_planet/crash_flex.gd")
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
	var rig: Rig = Flex.new() if flex else Rig.new()
	if flex:
		(rig as Flex).materials = materials
	root.add_child(rig)
	var preset := Rig.preset(mode,level)
	var mass: float = Rig.Stock.new(k).kg
	var force: Vector3 = preset.v*mass/Rig.PUSH_TIME
	rig.setup(k,preset.height,force,preset.tilt,preset.barrier)
	var data := {"kind":k,"mode":mode,"level":level,"kg":mass,"height":rig.height,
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
			check(d.peak_stage==[1,2,4][level],"drop response")
		else:
			check(rig.lost==0 if level==0 else rig.lost>0,"drop response")
	if mode==1:
		check(rig.hits.size()>0 and rig.hits[0].surface=="Barrier","side hit")
	if flex:
		var d := rig as Flex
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
		if mode!=0 and level==1:
			check(d.peak_stage==3 and d.frame_bend>0 and rig.lost==0,"frame bend")
		if level==2:
			check(d.peak_stage==4 and rig.lost>0,"local separation")
		check(d.springs.is_empty() and d.peak_spring>0.0,"spring recovery")
		check(d.peak_stage==1 or d.permanent>0.0,"permanent deformation")
		for hit in d.hits:
			check(hit.joint_work+hit.tyre_work<=hit.work+0.001,"joint budget")
			for id in hit.broken:
				check(id in hit.patches,"remote tear")
	data.impact_peak = impact.max() if impact else 0
	data.lost = rig.lost
	data.hits = rig.hits
	data.total_us = samples.reduce(func(a,b):return a+b,0)
	data.frame = stats(samples)
	data.split_peak = 0 if split.is_empty() else split.max()
	data.after = await idle()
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
				check(data.lost>=previous if flex else data.lost>previous,"severity ordering")
				previous = data.lost
				trials.append(data)
	print("CRASH_BENCH ",JSON.stringify({"materials":materials and flex,"flex":flex,"cpu":OS.get_processor_name(),"unit":"us",
		"failed":failed,"trials":trials}))
	quit(int(failed))
