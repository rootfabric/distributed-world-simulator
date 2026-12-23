extends SceneTree

const Board = preload("res://scripts/construction/workshop/draft_board.gd")
const Client = preload("res://scripts/construction/workshop/client.gd")
const Plan = Board.Plan
const Catalog = Plan.Catalog
const Geo = Plan.Geo
var board := Board.new()
var total := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	total += 1
	if not ok:
		print("FAIL ",label)
		errors += 1


func right(at: Vector2,down: bool,shift := false) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.position = board._origin()+at*board._scale()
	mouse.button_index = MOUSE_BUTTON_RIGHT
	mouse.pressed = down
	mouse.shift_pressed = shift
	board.handle(mouse)


func move(at: Vector2,delta: Vector2) -> void:
	var mouse := InputEventMouseMotion.new()
	mouse.position = board._origin()+(at+delta)*board._scale()
	mouse.relative = delta*board._scale()
	board.handle(mouse)


func run() -> void:
	root.add_child(board)
	board.open([],false)
	board.click("spatial")
	board.click("meshes")
	board.click("mesh:0")
	await process_frame
	var space := board.space
	var zero: Array = board.pieces[0]
	var midpoint := Geo.bounds(zero).get_center()
	var center := space.project(midpoint)
	var basis := space.camera.basis
	var saved := board.pieces.duplicate(true)
	right(center,true)
	move(center,Vector2(120,40))
	check(space.camera.basis!=basis and space.focus==midpoint,"right orbit around centre")
	check(board.pieces==saved,"orbit leaves part untouched")
	right(Vector2(-30,-10),false)
	var stopped := space.camera.transform
	move(center,Vector2(40,40))
	check(space.camera.transform==stopped,"release outside")
	right(center,true,true)
	move(center,Vector2(61,0))
	check(Geo.bounds(board.pieces[0]).get_center()==midpoint,"rotation pivot")
	right(center,false)
	check(board.pieces[0].slice(4,7)==[7,40,25],"horizontal right drag rotates Y")
	check(space.project(Geo.bounds(board.pieces[0]).get_center()).is_equal_approx(center),"renormalisation preserves pivot on screen")
	board.click("undo")
	check(board.pieces==saved,"single gesture single undo")
	right(center,true,true)
	move(center,Vector2(0,60))
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	board.handle(esc)
	right(center,false)
	check(board.pieces==saved and board.visible,"cancel drag")
	board.click("digits")
	await process_frame
	check(board.pieces.size()==11 and Plan.validate(board.pieces)=="","overlapping sign")
	for p in board.pieces.slice(1):
		check(Geo.bounds(board.pieces[0]).intersects(Geo.bounds(p)),"embedded "+p[0])
	var panel := ["panel",0,0,0,60,50,20,"paint",""]
	check(Plan.validate([panel,panel.duplicate()])=="","coincident allowed")
	check(Plan.validate([panel,["box",2,3,4,5,5,5,"trim",""]])=="","nested allowed")
	check(Plan.validate([panel,["box",99,3,4,5,5,5,"trim",""]])!="","island refused")
	check(Plan.validate([["digit_10",0,0,0,5,5,5,"trim",""]])!="","catalogue is closed")
	var model := Client.Model.new()
	model.library.directory = ProjectSettings.globalize_path("res://artifacts/mesh4-lib-%d"%Time.get_ticks_usec())
	var args := ["save","Знаки"]
	for p in board.pieces:
		args.append(Plan.encode(p))
	var player := Vector3(12,0,3)
	check(model.execute("a",0,args,player,[player])=="","save")
	var fresh := Client.Model.new()
	fresh.library.directory = model.library.directory
	check(fresh.execute("a",0,["use","Знаки"],player,[player])=="","reload")
	check(fresh.books.a[0].pieces==board.pieces,"mesh ids stay intact")
	check(fresh.execute("a",0,["put","copy","1200","0","300","0","0"],player,[player])!="","player protected")
	check(fresh.execute("a",0,["put","copy","1200","0","100","0","0"],player,[player])=="","place")
	check(fresh.execute("a",1,["put","copy","1200","0","100","0","0"],player,[player])!="","external overlap refused")
	var client := Client.new()
	root.add_child(client)
	for kind in Catalog.NAMES:
		var dim := Catalog.dimensions(kind)
		var p := [kind,0,0,0,dim.x,dim.y,dim.z,"oak",""]
		var part := Plan.prototype("Detail",[p])
		var visual := client.part(part,false)
		var body := client.part(part,true)
		var geometry: MeshInstance3D = visual.get_child(0)
		var shape: CollisionShape3D = body.get_child(0)
		check(geometry.mesh is ArrayMesh and geometry.mesh.get_faces().size()>36,"triangles "+kind)
		check(shape.shape is ConcavePolygonShape3D and shape.shape.get_faces().size()==geometry.mesh.get_faces().size(),"collision "+kind)
		check((geometry.transform*geometry.mesh.get_aabb()).is_equal_approx(Client.Parts.boxes(part)[0]),"bounds "+kind)
		visual.free()
		body.free()
	# An 0 has an actual bore. Rays at the rim hit, rays down the bore miss.
	space.yaw = 0
	space.pitch = 0
	space.ortho = true
	space.frame([zero])
	check(space.pick([zero],space.project(midpoint)).is_empty(),"zero hole")
	var rim := Vector3(2.5,20,3.5)
	check(not space.pick([zero],space.project(rim)).is_empty(),"zero rim")
	var row := Plan.prototype("Zero",[zero])
	client.model.rows = [row]
	client.model.rebuild()
	check(client.ray(Vector3(.005,.2,2),Vector3.FORWARD).id==0,"scene hole")
	check(client.ray(Vector3(-.095,.2,2),Vector3.FORWARD).id==1,"scene rim")
	var indexed = Plan.Catalog.hit("gear",AABB(-Vector3.ONE*.5,Vector3.ONE),Basis.IDENTITY,Vector3.BACK,Vector3.FORWARD)
	check(indexed==null,"gear bore")
	client.free()
	board.free()
	print("MESH4 ",total," checks, ",errors," failures")
	quit(1 if errors else 0)
