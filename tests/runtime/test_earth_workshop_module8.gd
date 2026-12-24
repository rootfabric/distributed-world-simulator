extends SceneTree

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Client = preload("res://scripts/construction/workshop/client.gd")
const Model = Client.Model
const Plan = Client.Blueprint
const Parts = Model.Parts
const Stream = preload("res://scripts/construction/workshop/snapshot_stream.gd")
const Movement = Client.Movement
var checks := 0
var failures := 0


class Net:
	signal workshop_changed
	var workshop_frame := {"book":[],"held":[],"note":""}
	var sent := []

	func workshop_edit(args: Array,_revision: int) -> bool:
		sent = args
		return true


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ",what)


func run() -> void:
	var buildings := Buildings.new()
	var replica := Buildings.new()
	var view := Client.new()
	var server := Model.new()
	root.add_child(buildings)
	root.add_child(replica)
	root.add_child(view)
	buildings.setup(true)
	replica.setup(false)
	server.surfaces.bind(buildings)
	view.model.surfaces.bind(replica)
	for packet in buildings.join_frames():
		replica.receive(packet)
	view.net = Net.new()
	server.library.directory = ProjectSettings.globalize_path("res://artifacts/mod8-lib-%d"%Time.get_ticks_usec())
	server.seed_room()
	view.model.load_frame(server.snapshot())
	var initial := server.rows.duplicate(true)
	for site in range(-1,-7,-1):
		var data: Dictionary = server.surfaces.sites[site]
		var feet: Vector3 = data.origin+Vector3(-1.6 if site>=-3 else 0,0,6)
		var eye := feet+Vector3.UP*1.65
		view.last_feet = feet
		view.target = site
		var key := InputEventKey.new()
		key.physical_keycode = KEY_C
		key.ctrl_pressed = true
		key.pressed = true
		check(view.input(key) and view.board.visible,"Ctrl+C on "+str(site))
		var pieces: Array = view.board.pieces
		var size := Plan.size_cm(pieces)
		print("SITE ",site," parts=",pieces.size()," cm=",size," token=",view.board.source_stamp.left(8))
		check(pieces.size()==[560,275,699,93,93,93][-site-1],"complete site")
		check(view.board.source_id==site and view.board.source_stamp==server.surfaces.signature(site),"source identity")
		check(Plan.validate(pieces)=="","valid seams "+Plan.validate(pieces))
		check(view.board.agent_edit(["color","scarlet"]),"change color")
		view.board.title = "Site"+str(-site)
		check(view.board.agent_edit(["replace"]),"replacement request")
		var args: Array = view.net.sent
		view.pending = ""
		view.editor_request = ""
		var old := server.snapshot()
		check(server.execute("a",server.revision,args,feet+Vector3.RIGHT*60,[] )!="","remote replacement denied")
		var stale := args.duplicate()
		stale[3] = "0".repeat(64)
		check(server.execute("a",server.revision,stale,feet,[])!="","changed site denied")
		var inside: Vector3 = data.boxes.front().get_center()
		inside.y = 0
		check(server.execute("a",server.revision,args,feet,[inside])!="","protect player in wall")
		check(server.snapshot()==old and not server.library.list_for("a").has(view.board.title),"rejection atomic")
		var debris := Vector3(0,.2,4)
		var wall_key := Vector2(data.origin.x,data.origin.z)
		var before_walls := []
		if site==-1:
			var hp: PackedByteArray = buildings.mount_masks[0].duplicate()
			hp[0] = 0
			buildings.update_walls(0,hp,PackedVector3Array([debris,Vector3.ZERO]))
			before_walls = Movement.earth_walls[wall_key].duplicate()
		elif site==-4:
			buildings.towers.frames[0].stream.rows["parked"] = [Transform3D(Basis.IDENTITY,debris),true,[[],[AABB(Vector3(-.2,-.2,-.2),Vector3.ONE*.4)]]]
		var error := server.execute("a",server.revision,args,feet,[feet])
		check(error=="","replace site "+str(site)+" "+error)
		if error!="":
			view.board.waiting = false
			view.board.click("close")
			continue
		var module: Dictionary = server.rows[0]
		check(module.pieces.size()==pieces.size() and module.pieces[-1][7]=="scarlet","edits applied")
		check(server.rows.size()==initial.size()+1 and server.surfaces.retired==[site],"one module")
		var body := view.part(module,true)
		check(body.get_child_count()==pieces.size(),"physics shapes")
		if site==-1:
			check(absf(body.get_child(-1).basis.y.z)>.3,"sloped roof retained")
		body.free()
		view.model.load_frame(server.snapshot())
		check(replica.workshop_sites==[site] and buildings.workshop_sites==[site],"synchronised replacement")
		check(view.model.ray(eye,Vector3.FORWARD).id==module.id,"new module picked")
		check(server.surfaces.ray(eye,eye+Vector3.FORWARD*8).is_empty(),"old site not picked")
		var origin := Parts.envelope(module)
		check(origin.position.distance_to(data.extent.position)<.011 and origin.end.distance_to(data.extent.end)<.011,"same footprint")
		if site>=-3:
			check(not replica.views[-site-1].visible and buildings.houses[-site-1].process_mode==Node.PROCESS_MODE_DISABLED,"old shell dormant")
		else:
			check(not replica.towers.frames[-site-4].visible and replica.towers.frames[-site-4]._cells.is_empty(),"old tower dormant")
		check(server.execute("a",server.revision,["undo"],feet,[inside])!="","unsafe undo denied")
		if site==-1:
			var repeated := Model.new()
			repeated.rows = [module.duplicate(true)]
			for n in 10:
				repeated.rebuild()
				var again := repeated.grid_draft(module.id,feet)
				repeated.rows[0].pieces = again.pieces
			check(Plan.validate(repeated.rows[0].pieces)=="" and repeated.rows[0].pieces==module.pieces,"ten generations retain roof joints")
		if site in [-1,-4]:
			check(server.execute("a",server.revision,["undo"],feet,[data.origin+debris])!="","do not restore rubble around player "+str(site))
		if not server.surfaces.retired.is_empty():
			check(server.execute("a",server.revision,["undo"],feet,[feet])=="","restore source")
		if site==-1:
			check(before_walls==Movement.earth_walls[wall_key],"restore fallen brick obstacles")
			var hp: PackedByteArray = replica.mount_masks[0].duplicate()
			hp[0] = 0
			replica.update_walls(0,hp,PackedVector3Array([debris,Vector3.ZERO]))
			check(not Movement.earth_walls.has(wall_key),"late frame while replaced")
		view.model.load_frame(server.snapshot())
		if site==-1:
			check(before_walls==Movement.earth_walls[wall_key],"late frame on client restored")
		check(replica.workshop_sites.is_empty() and buildings.workshop_sites.is_empty() and server.rows==initial,"restored")
		check(server.ray(eye,Vector3.FORWARD).id==site,"restored picking")
		view.board.waiting = false
		view.board.click("close")
	var fresh := Plan.new()
	fresh.directory = server.library.directory
	check(fresh.list_for("a").size()==6,"reload all six modules")
	if fresh.list_for("a").has("Site3"):
		var large: Array = fresh.list_for("a").Site3
		check(large.size()==699 and Plan.size_cm(large).y>1200,"tall module stored")
		var feet := Vector3(13,0,1)
		var reason := server.execute("a",server.revision,["use","Site3"],feet,[])
		check(reason=="","reuse")
		var stream := Stream.new()
		var payload := {"rows":[],"rev":4,"title":"Кирпич"}
		for i in 15:
			payload.rows.append(Plan.prototype("Башня",large))
		var tower_pages := Stream.pages({"rows":[Plan.prototype("Tower",large)],"rev":1})
		check(tower_pages.size()>1,"split single tower for the observing peer")
		for page in tower_pages:
			check(JSON.stringify(page).to_utf8_buffer().size()<65536,"leave room for the transport envelope")
		var pages := Stream.pages(payload)
		check(pages.size()>=3,"state beyond single packet")
		check(stream.accept(pages[0]).is_empty() and stream.accept(pages[-1]).is_empty(),"incomplete state rejected")
		for i in pages.size():
			var frame := stream.accept(JSON.parse_string(JSON.stringify(pages[i])))
			if i+1==pages.size():
				check(Plan.Utils.canonicalize(frame).value==payload,"complete paginated state")
			else:
				check(frame.is_empty(),"never apply partial state")
		check(stream.accept(server.snapshot())==server.snapshot(),"unsegmented state")
		var copy := ["put","copy","1300","0","700","0","0"]
		reason = server.execute("a",server.revision,copy,feet,[feet])
		check(reason=="","place independent module "+reason)
		if reason=="":
			var id: int = server.rows.back().id
			var next := server.grid_draft(id,feet)
			check(next.pieces.size()==699 and next.site==id,"recapture module")
			var replace := ["replace","Adjusted",str(id),next.stamp]
			next.pieces[0][7] = "lime"
			for piece in next.pieces:
				replace.append(Plan.encode(piece))
			check(server.execute("a",server.revision,replace,feet,[feet])=="","edit installed copy")
			check(server.get_part(id).pieces[0][7]=="lime","copy changed")
			check(server.execute("a",server.revision,replace,feet,[feet])!="","deny stale edit")
			check(server.execute("a",server.revision,["undo"],feet,[feet])=="","undo edit of module")
			check(server.get_part(id).pieces[0][7]!="lime","prior revision restored")
	var long_part := ["box",0,0,0,15000,100,100,"oak",""]
	check(Plan.validate([long_part])=="" and Plan.decode(Plan.encode(long_part))==long_part,"no 12 m or 4 digit limit")
	var wide := Model.new()
	wide.rows = [Plan.prototype("Wall",[long_part])]
	wide.rebuild()
	view.apply(wide,true)
	var before := Vector3(68,0,-1)
	check(Movement.slide_walls(before,Vector3(68,0,0)).z<-.7,"long wall blocks away from centre")
	view.clear_bins()
	check(Movement.slide_walls(before,Vector3(68,0,0)).z==0,"long wall removed")
	replica.free()
	buildings.free()
	view.free()
	print("MODULE8 ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
