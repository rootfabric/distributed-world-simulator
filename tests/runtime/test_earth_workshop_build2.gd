extends SceneTree

const Client = preload("res://scripts/construction/workshop/client.gd")
const Board = preload("res://scripts/construction/workshop/draft_board.gd")
const Plan = Client.Blueprint
const Model = Client.Model
const Parts = Model.Parts
const Snap = Client.Snap
const PLAYER := Vector3(12,0,3)
var total := 0
var errors := 0
var model := Model.new()


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	total += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func act(args: Array,allow := true,who := "a") -> void:
	var before := model.snapshot()
	var reason := model.execute(who,model.revision,args,PLAYER,[PLAYER])
	check(reason.is_empty()==allow,str(args)+" "+reason)
	if not allow:
		check(before==model.snapshot(),"reject is atomic")


func mouse(board: Control, at: Vector2i,down: bool,shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.shift_pressed = shift
	event.pressed = down
	var point: Vector2 = board.base()+Vector2(at.x,-at.y)*board.pixels()
	event.position = board._origin()+point*board._scale()
	board.handle(event)


func run() -> void:
	var board := Board.new()
	root.add_child(board)
	board.open([],false)
	await process_frame
	# Draw manually with mouse events. No ready-made window or assistant recipe.
	for rect in [[0,0,200,75],[0,75,25,200],[175,75,200,200],[0,200,200,250]]:
		mouse(board,Vector2i(rect[0],rect[1]),true)
		mouse(board,Vector2i(rect[2],rect[3]),false)
	check(board.pieces.size()==4 and Plan.validate(board.pieces)=="","freehand window")
	mouse(board,Vector2i(15,25),true,true)
	mouse(board,Vector2i(15,25),false,true)
	check(board.marked==[0],"partial selection")
	board.marked.clear()
	var dimensions := Plan.size_cm(board.pieces)
	check(dimensions==Vector3i(200,250,20),"dimensions")
	var save := ["save","Окно"]
	for p in board.pieces:
		save.append(Plan.encode(p))
	var path := ProjectSettings.globalize_path("res://artifacts/build2-lib-%d" % Time.get_ticks_usec())
	model.library.directory = path
	act(save)
	act(save,false)
	act(["save","Bad","box,0,0,0,0,1,1,trim,"],false)
	act(["save","NotTogether","box,0,0,0,20,20,10,trim,","box,20,20,0,20,20,10,trim,"],false)
	act(["save","Overlap","box,0,0,0,30,20,10,trim,","box,25,0,0,20,20,10,trim,"])
	act(["forget","Overlap"])
	act(["save","Shape","cylinder,0,0,0,30,30,10,trim,"],false)
	act(["use","Окно"],false,"b")
	var next := Model.new()
	next.library.directory = path
	model = next
	act(["use","Окно"])
	var source: Dictionary = model.books.a[0]
	check(source.pieces==board.pieces,"survives restart")
	board.insert(source.pieces)
	check(board.pieces.size()==8 and Plan.validate(board.pieces)=="" and board.pieces[4][8]!="","nested insert")
	act(["put","copy","1200","0","650","0","0"])
	var wall: Dictionary = model.rows[0]
	var view := Client.new()
	root.add_child(view)
	view.model = model
	view.apply(model,false)
	check(view.ray(Vector3(12,1.4,4),Vector3.BACK).id==0,"ray through air")
	check(view.ray(Vector3(12,.5,4),Vector3.BACK).id==1,"sill blocks")
	check(view.ray(Vector3(12.9,1.4,4),Vector3.BACK).id==1,"jamb blocks")
	check(view.ray(Vector3(12,2.4,4),Vector3.BACK).id==1,"lintel blocks")
	var body := view.part(wall,true)
	check(body.get_child_count()==4,"real compound collision")
	body.free()
	for rot in 4:
		var base: Dictionary = wall.duplicate(true)
		base.t = rot
		for side in [-1,1]:
			var hit := Parts.pose(base)*Vector3(side,1,0)
			for t in 4:
				var at := Snap.join(base,source,hit,t)
				var piece: Dictionary = source.duplicate(true)
				piece.merge({"x":int(at.x),"y":int(at.y),"z":int(at.z),"t":t},true)
				var ab := Parts.envelope(base)
				var bb := Parts.envelope(piece)
				check(not ab.grow(-.0001).intersects(bb) and Model.contact(ab,bb,true),"flush edge %d %d %d"%[rot,side,t])
	check(Snap.grid(Vector3(1.24,0,1.4),Vector3(11,0,12),1,25)==Vector3(136,0,137),"local origin")
	act(["undo"])
	for t in 4:
		act(["cabin","1200","675",str(t),"2","2"])
		check(model.rows.size()==15,"four floor and four roof tiles")
		for row in model.rows.slice(-8):
			check(abs(row.x-1200)==100 and abs(row.z-675)==100,"tiles fit")
		act(["undo"])
		act(["room","1200","675",str(t),"2","2"])
		check(model.rows.size()==7,"perimeter count")
		var ids := {}
		for row in model.rows:
			ids[row.id] = true
			check(row.pieces==source.pieces,"exact template")
		check(ids.size()==7,"unique identities")
		act(["room","1200","675",str(t),"2","2"],false)
		act(["undo"])
	act(["room","1200","675","2","2","2"])
	var ids := ["group","Двойная"]
	for row in model.rows:
		if row.t==0:
			ids.append(str(row.id))
	act(ids)
	check(model.books.a[0].pieces.size()==8,"world capture")
	act(["forget","Окно"])
	check(model.rows[0].pieces==source.pieces,"instance isolated")
	act(["use","Окно"],false)
	var fresh := Plan.new()
	fresh.directory = path
	check(fresh.list_for("a").keys()==["Двойная"],"durable deletion")
	for kind in Plan.SHAPES:
		var p := Plan.prototype(kind,[[kind,0,0,0,50,125,50,"frame",""]])
		var node := view.part(p,true)
		check(node.get_child(0).shape!=null,"collision "+kind)
		node.free()
		var visual := view.part(p,false)
		check(visual.get_child(0).mesh!=null,"mesh "+kind)
		visual.free()
	view.free()
	board.free()
	print("BUILD2 ",total," checks, ",errors," failures")
	quit(1 if errors else 0)
