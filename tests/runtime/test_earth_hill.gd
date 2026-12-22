extends SceneTree
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Hill = Soil.Hill
var failed := false


func check(value: bool, label: String) -> void:
	if not value:
		failed = true
		printerr("FAILED ",label)


func _initialize() -> void:
	var soil := Soil.new()
	var h := Hill.new()
	h.seed()
	var start := Time.get_ticks_msec()
	soil.install_hill(h)
	print("hill ms=",Time.get_ticks_msec()-start," tiles=",soil.tiles.size())
	for i in 6:
		var x: float = h.CENTERS[i]
		var feet := Vector3(x,0,-14.5)
		check(soil.distance(feet+Vector3.UP) > 0.2, "entrance %d" % i)
		var p := Vector3(x if i == 5 else x+0.75,1.55,-17)
		var roof := soil.trace(p, Vector3.UP,5)
		print(i, " roof=",roof)
		var f := Hill.new()
		f.seed()
		if i == 4:
			var ram := Hill.Ram.apply(f,Vector3(x,0.85,-16.5),feet)
			print("ram ",ram.get("compaction",{}))
			check(ram.has("compaction"),"ram")
			continue
		if i == 5:
			var count := 0
			for side in [-1,1]:
				var undermined := f.edit(Vector3(x+side,1.25,-16.625),Vector3.BACK,feet,false)
				check(f.blocks.size() > count,"second span")
				count = f.blocks.size()
				print("two supports ",side," ",undermined.get("changed")," blocks ",f.blocks.size()," ",undermined.get("support",{}).get("risk"))
			continue
		var last := {}
		for tick in 6:
			last = f.strike(roof,Vector3.DOWN,feet)
			var support: Dictionary = last.get("support",{})
			print("blow ",tick," d=",support.get("peak_damage")," ratio=",support.get("risk")," blocks=",f.blocks.size()," ",last.get("error",""))
			if not f.blocks.is_empty() or last.has("error"):
				break
		check(not f.blocks.is_empty(),"fracture %d" % i)
		if i == 0:
			f = Hill.new()
			f.seed()
			var cut := f.edit(Vector3(x,1.25,-16.625), Vector3.BACK, feet,false)
			print("pillar: ",cut.get("changed")," rocks=",f.blocks.size()," ",cut.get("error",""))
			check(f.blocks.size()>1,"undercut")
	var Session = preload("res://scripts/world/earth/hill/hill_session.gd")
	var s = Session.new()
	s.h = h
	var base := soil.hill_hash
	for x in [-51.5,-10.5]:
		check(absf(soil.distance(Vector3(x,0,-12))) < .01,"apron")
	# Impact is in the hill domain, but the brush extends through its edge.
	for p in [Vector3(-34,0,-8.05),Vector3(-34,0,-8.5),Vector3(-34,0,-9.5),
			Vector3(-51.95,0,-21),Vector3(-10.05,0,-21),Vector3(-34,0,-33.95),
			Vector3(-51.95,0,-8.05),Vector3(-10.05,0,-33.95)]:
		var f := Hill.new()
		f.seed()
		var dig := f.edit(p,Vector3.UP,p+Vector3.BACK*2,false)
		check(dig.get("changed",0) > 0,"apron cut %s" % p)
		var crossed := false
		for q in f.changes:
			var site: Vector3 = Hill.ORIGIN + Vector3(q)*Hill.FINE
			if not Hill.AREA.has_point(site) and f.changes[q] > 0 and f.base(q) < 0:
				crossed = true
				check(soil.is_hill_tile(Soil.Field.tile_of(site)),"outside mesh %s" % site)
		if p.z != -9.5:
			check(crossed,"full stroke %s" % p)
		var fill := f.edit(p-Vector3.UP*0.92,Vector3.UP,p+Vector3.BACK*2,true)
		check(fill.get("changed",0) > 0,"apron fill %s" % p)
	var row := {"position":{"x":-16.0,"y":0.0,"z":-14.4},"orientation_yaw":0.0,"transport_session_id":"trial"}
	var slot := "user://hill-%s" % OS.get_process_id()
	s.path = slot+".hill-v1"
	var hit: Dictionary = s.act(soil,"a",row,-.12,1,"shovel",[])
	check(hit.has("notice") and h.blocks.size() > 1,"save")
	var after := soil.hill_hash
	var units := 0
	for b in h.blocks.values():
		units += b.units
	for n in h.accounts["a/0"].values():
		units += n
	var original := Hill.new()
	original.seed()
	check(original.placed.size() == h.placed.size()+units,"conservation")
	var replica = Session.new()
	replica.h = original
	for packet in s.frames():
		replica.receive(packet,soil)
	check(replica.h.blocks == h.blocks and replica.h.accounts == h.accounts,"join")
	# Late motion during graceful leave must not touch freed view nodes.
	replica.root = Node3D.new()
	replica._sync()
	replica.root.free()
	var poses := PackedFloat32Array()
	for piece in h.blocks.values():
		var p: Vector3 = piece.pose.origin + Vector3.DOWN
		poses.append_array(PackedFloat32Array([p.x,p.y,p.z,0,0,0,1]))
	for packet in s._split(poses.to_byte_array(),"hill_motion"):
		replica.receive(packet,soil)
	var tail = h.blocks.keys().back()
	check(replica.h.blocks[tail].pose.origin.is_equal_approx(h.blocks[tail].pose.origin+Vector3.DOWN),"late motion")
	var restarted = Session.new()
	var scene := Node3D.new()
	check(restarted.setup(soil,scene,slot),"reload")
	check(soil.hill_hash == after and restarted.h.blocks == h.blocks and scene.get_child_count() == h.blocks.size(),"rebuilt")
	for g in ["moon","zero","asteroid","earth"]:
		check(restarted.reset(soil,"hill "+g),"change gravity")
		check(scene.get_child(0).acceleration == restarted.h.gravity,"fragment gravity")
	var revision: int = restarted.h.revision
	check(not restarted.reset(soil,"hill 1",[Vector3(-16,1,-17)]) and restarted.occupied,"occupied pillar")
	check(restarted.h.revision == revision and soil.hill_hash == after,"atomic rejection")
	check(restarted.reset(soil,"hill 1") and soil.hill_hash == base and not scene.get_child_count(),"restore")
	scene.free()
	DirAccess.remove_absolute(s.path)
	print("reload, replica, mass and gravity checked, failed=",failed)
	quit(int(failed))
