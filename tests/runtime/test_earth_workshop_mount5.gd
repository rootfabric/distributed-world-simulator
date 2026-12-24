extends SceneTree

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const View = preload("res://scripts/construction/workshop/client.gd")
const Model = View.Model
const Plan = View.Blueprint
const Parts = View.Parts
var total := 0
var errors := 0
var client := View.new()
var camera := Camera3D.new()
var buildings := Buildings.new()
var server := Model.new()
var template: Dictionary


class Net:
	signal workshop_changed
	var workshop_frame := {"book":[],"held":[]}


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,description: String) -> void:
	total += 1
	if not ok:
		errors += 1
		print("FAIL ",description)


func aim(eye: Vector3,direction: Vector3,kind: String,site: int) -> Array:
	camera.position = eye
	camera.look_at(eye+direction,Vector3.BACK if absf(direction.y)>.99 else Vector3.UP)
	camera.force_update_transform()
	client.selected = kind
	client.turn = 0
	client.aim(camera,eye-Vector3.UP*1.65)
	check(client.target==site,"ray expected %d got %d at %s"%[site,client.target,eye])
	check(client.invalid=="","preview "+str(client.preview)+" "+client.invalid)
	return client.preview.duplicate()


func submit(args: Array,feet: Vector3,accept := true) -> void:
	var old := server.snapshot()
	var reason := server.execute("a",server.revision,args,feet,[feet])
	check(reason.is_empty()==accept,"submit "+str(args)+" "+reason)
	if not accept:
		check(old==server.snapshot(),"atomic rejection")
	client.model.load_frame(server.snapshot())


func run() -> void:
	root.add_child(buildings)
	buildings.setup(true)
	server.surfaces.bind(buildings)
	root.add_child(client)
	client.net = Net.new()
	root.add_child(camera)
	var replica := Buildings.new()
	root.add_child(replica)
	replica.setup(false)
	client.model.surfaces.bind(replica)
	for packet in buildings.join_frames():
		replica.receive(packet)
	client.board.click("digits")
	template = Plan.prototype("Sign",client.board.pieces)
	client.net.workshop_frame.book = [template]
	server.books.a = [template]
	check(server.surfaces.sites.size()==6 and client.model.surfaces.anchors()==server.surfaces.anchors(),"6 replicated buildings")
	print("SITES ",server.surfaces.anchors())
	for site in server.surfaces.sites:
		var data: Dictionary = server.surfaces.sites[site]
		var eye: Vector3 = data.origin+Vector3(-1.6 if site>=-3 else 0,1.7,6)
		var feet := eye-Vector3.UP*1.65
		var ray := client.ray(eye,Vector3.FORWARD)
		var args := aim(eye,Vector3.FORWARD,"copy",site)
		print("SITE ",site," ",args," ",client.invalid)
		check(int(args[6])==site and int(args[5])==0,"site id and front")
		submit(args,feet)
		if not server.rows.is_empty():
			var placed: Dictionary = server.rows.back()
			var face := Parts.envelope(placed)
			check(absf(face.position.z-ray.at.z)<.011,"flush on building "+str(site))
			check(client.ray(eye,Vector3.FORWARD).id==placed.id,"placed part wins ray")
			submit(["take",str(placed.id)],feet)
			var moved := args.duplicate()
			moved[1] = "held"
			submit(moved,feet)
			check(server.rows.back().id==placed.id,"stable identity on remount")
			submit(["remove",str(placed.id)],feet)
		var wrong := args.duplicate()
		wrong[6] = "-88"
		submit(wrong,feet,false)
		var buried := args.duplicate()
		buried[4] = str(int(args[4])-4)
		submit(buried,feet,false)
		var floating := args.duplicate()
		floating[4] = str(int(args[4])+10)
		submit(floating,feet,false)
		var opening: Vector3 = data.origin+Vector3(0 if site>=-3 else -1.6,1.65,6)
		check(client.ray(opening,Vector3.FORWARD).id==0,"opening unobstructed "+str(site))
	# A lower wall hit does not accidentally become a ceiling bearing.
	var eye := Vector3(5,1.65,-6)
	var feet := Vector3(5,0,-6)
	for kind in ["switch","lamp","cube","plate","shelf","light"]:
		var placement := aim(eye,Vector3.FORWARD,kind,-2)
		submit(placement,feet)
		submit(["undo"],feet)
	# A platform on a wall is a new bearing, not the ground plane.
	var platform := aim(eye,Vector3.FORWARD,"floor",-2)
	submit(platform,feet)
	var deck_eye := Vector3(5,3,-6)
	var deck_feet := deck_eye-Vector3.UP*1.65
	var deck_id: int = server.rows.back().id
	var on_deck := aim(deck_eye,Vector3(0,-1.3,-2).normalized(),"cube",deck_id)
	check(on_deck[3]==platform[3] and int(on_deck[6])==deck_id,"raised floor supports cube")
	submit(on_deck,deck_feet)
	submit(["remove",str(server.rows.back().id)],deck_feet)
	submit(["remove",str(deck_id)],feet)
	var above := Vector3(6.6,4.6,-12)
	var tile := aim(above,Vector3(.65,-1,0).normalized(),"cube",-2)
	check(int(tile[3])==296,"physical slab height")
	submit(tile,above-Vector3.UP*1.65)
	submit(["undo"],above-Vector3.UP*1.65)
	var under := Vector3(6.6,1.65,-12)
	var lamp := aim(under,Vector3.UP,"lamp",-2)
	check(int(lamp[3])==250,"lamp below ceiling")
	submit(lamp,under-Vector3.UP*1.65)
	submit(["undo"],under-Vector3.UP*1.65)
	var high := Vector3(16.4,10.55,-12)
	var upper := aim(high,Vector3.FORWARD,"switch",-3)
	submit(upper,high-Vector3.UP*1.65)
	submit(["undo"],high-Vector3.UP*1.65)
	# A sign on a standard workshop wall clears the projecting frame.
	var first := server.serial
	server.seed_room()
	client.model.load_frame(server.snapshot())
	var sign := aim(Vector3(12,1.65,-2),Vector3.LEFT,"copy",first+15)
	check(int(sign[2])==912,"clear both frame posts")
	submit(sign,Vector3(12,0,-2))
	submit(["undo"],Vector3(12,0,-2))
	# A real support disappearing invalidates attachments, child mounts and undo.
	var support := aim(eye,Vector3.FORWARD,"cube",-2)
	submit(support,feet)
	var parent: int = server.rows.back().id
	var child := aim(eye,Vector3.FORWARD,"switch",parent)
	submit(child,feet)
	check(server.rows.size()==30,"root and new child")
	var old_rev := server.revision
	for id in buildings.plans[1].columns[Vector2i(0,2)]:
		buildings.houses[1].hp[id] = 0
		buildings.houses[1].taken[id] = true
	buildings._publish(1)
	replica.receive(buildings._frames[1])
	check(server.reconcile_mounts(),"lost bearing")
	check(server.revision==old_rev+1 and server.rows.size()==28,"only affected tree removed")
	check(server.undo.is_empty(),"undo not resurrecting orphaned items")
	client.model.load_frame(server.snapshot())
	check(client.ray(eye,Vector3.FORWARD).id==0,"damaged facade absent on replica")
	submit(support,feet,false)
	replica.free()
	buildings.free()
	camera.free()
	client.free()
	print("MOUNT5 ",total," checks, ",errors," failures")
	quit(1 if errors else 0)
