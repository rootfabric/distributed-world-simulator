extends SceneTree
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Tower = Buildings.Row.Tower
var server := Buildings.new()
var client := Buildings.new()
var errors := 0
var frames := 0
var peak := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	if not ok:
		errors += 1
		print("FAIL ",label)


func apply(packet: Dictionary) -> void:
	if packet.stats.site<3:
		return
	frames += 1
	peak = maxi(peak,packet.blob.length())
	client.receive(packet)
	check(client.reports[packet.stats.site]==packet.stats,"identical projection")


func verify(peer: Buildings) -> void:
	for i in 3:
		var frame := peer.towers.frames[i]
		var b := server.towers.models[i]
		check(frame.visuals.size()==server.reports[i+3].count,"all parts")
		check(absf(b.balance())<0.001,"mass")
		for g in b.debris.parked:
			var key := "p"+str(g.panel.get_instance_id())
			var pair: Array = frame.visuals[key]
			check(pair[0].transform.is_equal_approx(g.body.transform),"pose")
			check(pair[1]==g.panel.shapes,"collision intervals")
			var j := 0
			for patch in g.panel.trace.tiles.values():
				if patch.mesh==null:
					continue
				var mesh: ArrayMesh = pair[0].get_child(j).mesh
				check(mesh.get_faces()==patch.mesh.get_faces(),"same faces")
				check(mesh.surface_get_material(0).shader==patch.mesh.surface_get_material(0).shader,"finish")
				j += 1


func wait_pile() -> void:
	for i in 2400:
		await physics_frame
		if server.towers.schedule.active.is_empty() and server.towers.dirty.is_empty():
			break
	check(server.towers.schedule.active.is_empty(),"settle")
	verify(client)


func run() -> void:
	root.add_child(server)
	server.setup(true)
	server.bind_terrain(Buildings.Excavation.new())
	root.add_child(client)
	client.setup(false)
	server.changed.connect(apply)
	for packet in server.join_frames():
		apply(packet)
	check(frames==3,"three intact houses")
	await physics_frame
	var start := frames
	for i in 3:
		var b := server.towers.models[i]
		var eye := b.position+Vector3(0,0.66,6)
		var hit := server.towers.intersect(eye,eye+Vector3.FORWARD*5)
		check(hit.get("kind")=="wall" and hit.tower==b,"front")
		if hit.has("tower"):
			server.towers.impact(hit,Vector3.FORWARD,43008)
	await wait_pile()
	print("FIRST ",JSON.stringify(server.reports.slice(3)))
	check(frames>start,"activity published")
	for i in 3:
		var b := server.towers.models[i]
		for x in [2.56,-2.56,1.4,-1.4,0.5,-0.5]:
			if b.deck_losses>0:
				break
			var eye := b.position+Vector3(x,0.66,6)
			var hit := server.towers.intersect(eye,eye+Vector3.FORWARD*5)
			if hit.has("tower"):
				server.towers.impact(hit,Vector3.FORWARD,67600)
	await wait_pile()
	print("COLLAPSE ",JSON.stringify(server.reports.slice(3)))
	for i in 3:
		var b := server.towers.models[i]
		check(b.deck_losses==5,"collapse "+b.material_id)
		var found := false
		for g in b.debris.parked:
			if g.kg<200:
				continue
			var at: Vector3 = g.body.to_global(g.parts[0].get_center())
			var hit := server.towers.intersect(at+Vector3.UP*22,at-Vector3.UP)
			if hit.get("kind")=="parked" and hit.tower==b:
				server.towers.impact(hit,Vector3.DOWN,24192)
				found = true
				break
		check(found,"repeat "+b.material_id)
	await wait_pile()
	var late := Buildings.new()
	root.add_child(late)
	late.setup(false)
	for packet in server.join_frames():
		late.receive(packet)
	verify(late)
	check(late.reports.slice(3)==client.reports.slice(3),"late join")
	late.free()
	var previous := frames
	for i in 120:
		await physics_frame
	check(frames==previous,"idle")
	check(server.reset_range("buildings"),"reset")
	check(client.reports[3].packed==0 and client.reports[3].hits==0,"intact after reset")
	print("TOWERS frames=",frames," peak_blob=",peak," errors=",errors)
	client.free()
	server.free()
	quit(1 if errors else 0)
