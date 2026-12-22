extends SceneTree
## Unchanged driver for both implementations, with fresh panels per series.
const Rig = preload("res://scripts/research/fabric_planet/layers_world.gd")
const Scene = preload("res://scripts/research/fabric_planet/layers_range.tscn")
var errors := 0
var rig: Rig
var scene


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	if not ok:
		print("FAIL ",label)
		errors += 1


func signature() -> Array:
	var result := []
	for panel in rig.panels:
		# Canonical triangle multiset independent of patch traversal order.
		var triangles := PackedInt64Array()
		for node in panel.get_children():
			if not node is CollisionShape3D or not node.shape:
				continue
			var faces: PackedVector3Array = node.shape.get_faces()
			for i in range(0,faces.size(),3):
				triangles.append(hash([faces[i],faces[i+1],faces[i+2]]))
		triangles.sort()
		result.append([panel.hits,panel.lost,panel.bakes,roundi(panel.peak*1e6),roundi(panel.mass()*1e6),triangles.size(),hash(triangles)])
	return result


func series(label: String,energy: float,stacked := true,ids := ["glass","card"]) -> void:
	rig = Rig.new(stacked,ids)
	root.add_child(rig)
	var kg := rig.total()
	var calls := []
	var impact := []
	var count := 1 if label.begins_with("single") else 6
	for i in count:
		var point := Vector2(1.4,1.2) if count==1 else Vector2(0.35+0.42*i,1.2)
		var uid := 0 if stacked else i%2
		var start := Time.get_ticks_usec()
		var ok := rig.fire(uid,point,energy,0.21 if energy==67600 else 1.0)
		calls.append(Time.get_ticks_usec()-start)
		impact.append(rig.elapsed)
		check(ok and absf(kg-rig.accounted())<0.00001,label)
	print("BENCH ",JSON.stringify({"case":label,"calls":calls,"impact":impact,"state":signature()}))
	rig.free()


func burst(tool: int) -> void:
	scene._reset()
	rig = scene.world
	scene._select(tool)
	var kg := rig.total()
	scene._burst()
	var frames := []
	for i in 120:
		var hits := rig.shots
		var start := Time.get_ticks_usec()
		scene._physics_process(1.0/60)
		var us := Time.get_ticks_usec()-start
		if hits!=rig.shots:
			frames.append(us)
		if not scene.flights.active and not scene.burst:
			break
		await physics_frame
	check(rig.shots==6 and absf(kg-rig.accounted())<0.00001,"burst")
	print("BENCH ",JSON.stringify({"case":"B"+str(tool+1),"calls":frames,"state":signature(),"peak":scene.flights.peak}))


func run() -> void:
	scene = Scene.instantiate()
	root.add_child(scene)
	scene.set_physics_process(false)
	await physics_frame
	series("warmup",1200)
	for energy in [1200,43008,67600]:
		series("single"+str(energy),energy)
		series("six"+str(energy),energy)
	series("glass_card",1200,false)
	series("iron_steel",1200,false,["iron","steel"])
	for tool in [1,2,6]:
		await burst(tool)
	scene.queue_free()
	await process_frame
	await process_frame
	print("PATCH_BENCH errors ",errors)
	quit(int(errors>0))
