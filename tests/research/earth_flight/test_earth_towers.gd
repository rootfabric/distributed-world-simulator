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


func drain(peer: Buildings) -> void:
	for i in 600:
		if peer.towers.pending_count()==0:
			return
		await process_frame
	check(false,"bounded mesh queue")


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
	await drain(client)
	verify(client)


func steel_shot(b: Tower,x: float) -> void:
	var eye := b.position+Vector3(x,0.66,2.8)
	var hit := server.towers.intersect(eye,eye+Vector3.FORWARD*1.5)
	check(hit.get("tower")==b and hit.kind=="wall","steel bearing")
	if hit.has("tower"):
		server.towers.impact(hit,Vector3.FORWARD,67600)


func test_terrain() -> void:
	# Place a parked fragment and a moving fragment in a previously cut cell.
	# A voxel reset must not refill the hole around either piece or heal them.
	var b := server.towers.models[0]
	var soil := server._soil
	var group: Dictionary = b.debris.parked[0]
	var form = group.panel
	var count := b.deck_losses
	var point := Vector3(31,-0.5,6)
	group.body.global_position = point
	var other: Dictionary = b.debris.parked[1]
	b._unload(other)
	b.debris.unpark(1)
	var live: Dictionary = b.debris.active.back()
	b._monitor(live)
	live.body.global_position = point+Vector3.RIGHT*0.25
	soil.field.add_cut(point*1000,{})
	check(server.reset_range("voxels"),"terrain reset")
	check(b.deck_losses==count,"do not heal collapsed storeys")
	var both := 0
	for g in b.debris.active:
		if g.panel==form or g.panel==live.panel:
			both += 1
			var bounds: AABB = g.body.global_transform*Tower.Cut.bounds(g.parts)
			check(bounds.position.y>=0,"lift buried geometry")
	check(both==2,"same two panels after reset")
	print("RESTORED lifted=",both," lost=",count)


func test_foundation() -> void:
	var b := server.towers.models[1]
	var at := b.position+Vector3(0,0,2.25)
	for x in [-2.25,-0.75,0.75,2.25]:
		server._soil.field.add_cut((at+Vector3.RIGHT*x)*1000,{})
	server.towers.foundations()
	check(b.deck_losses==5 and b.history[0].cause=="support","unsupported tower")
	check(server.towers.models[0].deck_losses==0,"neighbour unaffected")
	print("FOUNDATION lost=",b.deck_losses)


func test_stream() -> void:
	const Stream = Buildings.Row.Frame.Stream
	const Wire = preload("res://scripts/network/contracts/network_contract_utils.gd")
	var src := Stream.new()
	var dst := Stream.new()
	var other := Stream.new()
	var rows := server.towers.frames[0].stream.rows.duplicate()
	var key: String = rows.keys()[0]
	var full := src.publish(rows,{"count":rows.size()},true)
	check(Wire.canonicalize(full).success,"M3 snapshot JSON")
	check(dst.accept(full) and other.accept(full),"initial snapshots")
	var moved := rows.duplicate()
	var pose: Transform3D = rows[key][0].translated(Vector3.UP)
	moved[key] = [pose,false,rows[key][2]]
	var delta := src.publish(moved,{"count":moved.size()},false)
	check(Wire.canonicalize(delta).success,"M3 delta JSON")
	var changes = bytes_to_var(Marshalls.base64_to_raw(delta.blob).decompress(delta.size,FileAccess.COMPRESSION_ZSTD))
	check(changes[0].is_empty() and changes[1].keys()==[key] and changes[2].is_empty(),"one pose without forms")
	var bad := delta.duplicate()
	bad.blob += "AAAA"
	check(not dst.accept(bad) and dst.revision==1,"corrupt update")
	check(dst.accept(delta) and dst.rows[key][0]==pose,"ordered update")
	check(not dst.accept(delta),"duplicate")
	check(not dst.accept(full) and dst.revision==2,"stale snapshot")
	var smaller := moved.duplicate()
	smaller.erase(key)
	var drop := src.publish(smaller,{"count":smaller.size()},false)
	check(dst.accept(drop) and not dst.rows.has(key),"retire key")
	check(not other.accept(drop) and other.rows.has(key),"gap is atomic")
	check(other.accept(src.snapshot()) and other.rows==dst.rows and other.stats==dst.stats,"resync")
	print("STREAM full=",full.blob.length()," pose=",delta.blob.length()," gap recovered")


func test_missing_contacts() -> void:
	var b := Tower.new(5,"stone")
	server.add_child(b)
	b.position = Vector3(0,0,12)
	b.layer = 1
	b.setup({})
	# Same stationary poses, only the lower sample has real terrain support.
	b.sample_box("stone",Vector3.ONE,b.position+Vector3(7,0.51,0),false)
	b.sample_box("stone",Vector3.ONE,b.position+Vector3(7,4,0),false)
	b.debris.frames = 300
	b.frames = 300
	server.towers._settle_supported(b)
	check(b.debris.active.size()==2,"no instant sleep")
	b.frames += 120
	server.towers._settle_supported(b)
	check(b.debris.parked.size()==1 and b.debris.active.size()==1,"missing contact recovery")
	if not b.debris.active.is_empty():
		check(b.debris.active.back().body.position.y>3,"no support in mid-air")
	b.free()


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
	test_stream()
	test_missing_contacts()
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
	# Leave the last steel pier intact. No energetic fragment pair is
	# required for the chips to stop. Aim close so the other pile cannot
	# intercept the ray between the firing point and this wall.
	var steel := server.towers.models[2]
	for x in [2.56,1.4,-1.4,0.5,-0.5]:
		steel_shot(steel,x)
	await wait_pile()
	check(steel.deck_losses==0 and not steel.debris.parked.is_empty(),"partial steel")
	print("PARTIAL steel parked=",steel.debris.parked.size()," pairs=",steel.clashes.pairs)
	steel_shot(steel,-2.56)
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
	await drain(late)
	verify(late)
	check(late.reports.slice(3)==client.reports.slice(3),"late join")
	late.free()
	var previous := frames
	for i in 120:
		await physics_frame
	check(frames==previous,"idle")
	test_terrain()
	check(server.reset_range("buildings"),"reset")
	check(client.reports[3].packed==0 and client.reports[3].hits==0,"intact after reset")
	test_foundation()
	print("TOWERS frames=",frames," peak_blob=",peak," errors=",errors)
	client.free()
	server.free()
	quit(1 if errors else 0)
