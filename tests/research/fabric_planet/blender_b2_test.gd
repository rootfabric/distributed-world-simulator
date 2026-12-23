extends SceneTree
const Car = preload("res://scripts/research/fabric_planet/sedan_car.gd")
const Assembly = preload("res://scripts/research/fabric_planet/blender_assembly.gd")
const Sheet = Assembly.TriangleSheet
const Session = preload("res://scripts/research/fabric_planet/sedan_session.gd")
const Scene = preload("res://scripts/research/fabric_planet/blender_b2.tscn")
var errors := 0
var checks := 0


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func _initialize() -> void:
	call_deferred("run")


func fixture() -> void:
	# Two almost touching sides of one folded sheet. The first shot must
	# perforate only the near side, then pass through to the second side.
	var root_mesh := Node3D.new()
	root.add_child(root_mesh)
	var points := PackedVector3Array()
	for z in [.05,0.0]:
		for p in [Vector2(-1,-.45),Vector2(1,-.45),Vector2(1,.45),Vector2(-1,.45)]:
			points.append(Vector3(p.x,p.y,z))
	var ids := PackedInt32Array([0,2,1,0,3,2,4,5,6,4,6,7,1,2,6,1,6,5])
	var mat := Assembly.Catalog.get_profile("steel")
	var sheet := Sheet.new(root_mesh,points,ids,mat,1.0,Color.WHITE)
	var thick := Sheet.new(root_mesh,points,ids,mat,4.0,Color.WHITE)
	check(sheet.live.size()>6 and not sheet.limited,"coarse geometry refined")
	check(is_equal_approx(sheet.mass,3.645*7.85),"area preserved")
	var ray := Vector3.FORWARD
	var start := Vector3(.17,.04,2)
	var h := sheet.hit(start,ray,5)
	check(h and is_equal_approx(h.point.z,.05),"nearest face")
	var original := sheet.mass
	sheet.strike(h,ray,320,true)
	thick.strike(thick.hit(start,ray,5),ray,320,true)
	var back := sheet.hit(start,ray,5)
	check(sheet.lost>0 and sheet.mass<original,"perforation")
	check(back and absf(back.point.z)<1e-7,"next hit reaches the return")
	check(thick.lost==0 and thick.depth>0,"gauge matters")
	check(sheet.updated<sheet.tiles.size(),"local tiles")
	check(not sheet.strike(h,ray,320,true),"no repeated work on missing triangle")
	print("folded_faces=",sheet.live.size()," removed=",sheet.lost," thick_removed=",thick.lost)
	root_mesh.free()


func loose_sheet() -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string(Assembly.SAMPLE))
	var path := "user://fabric_b2_single.fabric.json"
	data.joints = []
	data.parts = [{"id":"tab","grade":"steel","mm":.8,"measure":.0016,"center":[0,0,0],
		"vertices":[[-.02,-.02,0],[.02,-.02,0],[.02,.02,0],[-.02,.02,0]],"indices":[0,2,1,0,3,2]}]
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()
	var item := Assembly.new()
	root.add_child(item)
	check(item.load_file(path)=="" and item.bodies.size()==1,"import single sheet")
	var h := item.pick(Vector3.BACK,Vector3.FORWARD)
	item.strike(h,1500)
	check(item.bodies.is_empty() and item.body_for.is_empty(),"no empty body")
	check(not item.pick(Vector3.BACK,Vector3.FORWARD) and not item.strike(h,1500),"no stale hit")
	check(is_equal_approx(item.shed,item.total),"full mass shed once")
	item.free()


func run() -> void:
	fixture()
	loose_sheet()
	var c := Car.new(10000,false,true,true)
	root.add_child(c)
	var id: int = c.spec.ids.front_cover
	var panel: Sheet = c.panels[id]
	var copy := Car.new(10000,false,true,true)
	root.add_child(copy)
	check(c.panels.size()==7 and c.bodies.size()==1 and c.forms.size()==43,"compiled car")
	check(panel.tiles[0].node.mesh==copy.panels[id].tiles[0].node.mesh,"pristine resources shared")
	var twin: Sheet = copy.panels[id]
	var paint := twin.colors.duplicate()
	var normals := twin.normals.duplicate()
	var base := c.main.mass
	var pose := c.frame(0)
	var from := pose*Vector3(2.17,3,.23)
	var ray := Vector3.DOWN
	var hit := c.pick(from,ray)
	check(hit.get("id")==id,"hit imported lid")
	c.impact(hit,ray,216,1.0)
	var again := c.pick(from,ray)
	check(panel.lost==0 and panel.depth>0 and again.id==id,"dent")
	check(again.world.y<hit.world.y-.005,"ray follows dent")
	c.impact(again,ray,1200,1.0)
	check(panel.lost>0 and c.pick(from,ray).get("id")!=id,"through lid")
	check(panel.bakes==2 and c.panels[c.spec.ids.roof].bakes==0,"no global rebake")
	check(copy.panels[id].lost==0 and copy.pick(from,ray).id==id,"independent car")
	check(twin.colors==paint and twin.normals==normals,"independent shading")
	check(not panel.colors==paint and not panel.normals==normals,"shading changed")
	check(c.loose_kg>0 and is_equal_approx(c.main.mass+c.loose_kg,base),"removed mass")
	print("hood_initial=",base," lost_kg=",c.loose_kg," faces_removed=",panel.lost," tiles=",panel.updated,"/",panel.tiles.size())
	var path := "user://fabric_b2_test.bin"
	check(Session.new(c).save_file(path),"saved")
	var data := Session.read_file(path)
	check(Session.new(copy).restore(data) and copy.hit_faces==c.hit_faces,"material replay")
	check(copy.pick(from,ray).get("id")!=id,"saved hole")
	var old := Car.new(10000,false,true)
	root.add_child(old)
	check(not Session.new(old).restore(data),"version check")
	old.free()
	copy.free()
	c.free()
	var scene := Scene.instantiate()
	root.add_child(scene)
	c = scene.rig
	for i in 120:
		await physics_frame
	check(c.visits==0 and c.rebuilds==1 and not c.is_physics_processing(),"asleep")
	scene.held = {KEY_W:true}
	for i in 120:
		await physics_frame
	check(c.speed()>2 and c.local_bakes==0,"drive without rebaking")
	scene.launch_crash(16)
	for i in 120:
		await physics_frame
	var total := c.loose_kg
	for b in c.bodies.values():
		total += b.mass
	print("crash_bodies=",c.bodies.size()," severed=",c.spec.graph.broken," holes=",c.hit_faces," shed=",c.loose_kg," total=",total)
	check(c.crash.count==1 and c.crash.pending.is_empty() and c.bodies.size()>1,"crash")
	check(c.hit_faces>0 and is_equal_approx(total,base),"crash mass")
	scene.free()
	print("B2 checks=",checks," errors=",errors)
	quit(int(errors>0))
