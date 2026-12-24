extends SceneTree

const Board = preload("res://scripts/construction/workshop/draft_board.gd")
const Renderer = preload("res://scripts/construction/workshop/projection.gd")
const Plan = Board.Plan
const Geo = Plan.Geo
const Model = Renderer.Model
const EXPORTED = '{"schema":"earth.parts.v1","pieces":["box,0,0,0,80,20,40,trim,,xy","cylinder,10,20,10,60,20,20,zinc,,Yx"]}'
var board := Board.new()
var space = board.space
var total := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	total += 1
	if not ok:
		print("FAIL ",label)
		errors += 1


func key(code: int,ctrl := false,shift := false) -> void:
	var event := InputEventKey.new()
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	event.keycode = code
	board.handle(event)


func button(at: Vector2,which: int,down := true) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = which
	event.pressed = down
	event.position = board._origin()+at*board._scale()
	board.handle(event)


func motion(at: Vector2,relative: Vector2,shift := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = board._origin()+at*board._scale()
	event.relative = relative
	event.shift_pressed = shift
	board.handle(event)


func run() -> void:
	root.add_child(board)
	board.open([],false)
	await process_frame
	key(KEY_TAB)
	check(board.spatial,"switch to 3D")
	board.click("kind:0")
	await process_frame
	var center := Vector2(685,401)
	check(space.pick(board.pieces,center).index==0,"3D pick")
	var before: Transform3D = space.camera.transform
	button(center,MOUSE_BUTTON_MIDDLE)
	motion(center,Vector2(32,-9))
	check(space.camera.transform!=before,"orbit")
	var old_focus: Vector3 = space.focus
	motion(center,Vector2(-20,25),true)
	check(space.focus!=old_focus,"pan")
	button(center,MOUSE_BUTTON_MIDDLE,false)
	var span: float = space.span
	button(center,MOUSE_BUTTON_WHEEL_UP)
	check(space.span<span,"zoom")
	key(KEY_F)
	check(space.focus==Vector3(25,25,25),"focus")
	key(KEY_7)
	check(space.ortho and space.camera.basis.z.is_equal_approx(Vector3.UP),"top")
	var round_part := [["cylinder",0,0,0,50,50,50,"zinc",""]]
	check(space.pick(round_part,center).index==0,"pick cylinder cap")
	check(space.pick(round_part,space.project(Vector3(2,50,2))).is_empty(),"miss empty cylinder corner")
	key(KEY_3)
	check(space.camera.basis.z.is_equal_approx(Vector3.RIGHT),"right")
	var wedge := [["wedge",0,0,0,50,50,50,"trim",""]]
	check(space.pick(wedge,space.project(Vector3(50,40,40))).is_empty(),"miss empty wedge corner")
	check(space.pick(wedge,space.project(Vector3(50,10,10))).index==0,"pick wedge")
	key(KEY_5)
	check(not space.ortho,"perspective")
	key(KEY_1)
	check(space.ortho and space.camera.basis.z==Vector3.BACK,"front")
	var tip: Vector2 = space._handle(space.focus,0)
	button(tip,MOUSE_BUTTON_LEFT)
	motion(tip+Vector2(160,0),Vector2(160,0))
	button(tip+Vector2(160,0),MOUSE_BUTTON_LEFT,false)
	check(board.pieces[0][1]==25,"drag X handle")
	key(KEY_Z,true)
	check(board.pieces[0][1]==0,"undo drag")
	key(KEY_G)
	key(KEY_Z)
	key(KEY_1)
	key(KEY_2)
	key(KEY_ENTER)
	check(board.pieces[0][3]==12,"numeric move")
	key(KEY_S)
	key(KEY_Y)
	key(KEY_8)
	key(KEY_0)
	key(KEY_ENTER)
	check(board.pieces[0][5]==80,"numeric size")
	key(KEY_R)
	key(KEY_X)
	key(KEY_ENTER)
	check(board.pieces[0][6]==80 and board.pieces[0][9]=="xz","rotate X")
	var committed := board.pieces.duplicate(true)
	key(KEY_R)
	key(KEY_Y)
	key(KEY_ESCAPE)
	check(board.pieces==committed and board.visible,"cancel rotate")
	key(KEY_D,false,true)
	check(board.pieces.size()==2,"duplicate")
	key(KEY_J)
	button(space.project(Geo.bounds(board.pieces[0]).get_center()),MOUSE_BUTTON_LEFT)
	check(not space.mating and board.pieces[1][3]==board.pieces[0][3]+80,"mate face Z")
	check(Plan.validate(board.pieces)=="","mates connected")
	key(KEY_DELETE)
	check(board.pieces.size()==1,"delete")
	board.click("battery")
	await process_frame
	check(board.pieces.size()==10 and Plan.validate(board.pieces)=="","device example")
	var device := board.pieces.duplicate(true)
	for malformed in ["{}",'{"schema":"earth.parts.v1","pieces":[["box"]]}','{"schema":"earth.parts.v1","pieces":["box,0,0,0,3,4,2,zinc,,xX"]}']:
		board.import_parts(malformed)
		check(board.pieces==device,"bad import keeps work")
	board.import_parts(EXPORTED)
	check(board.pieces.size()==2 and Plan.validate(board.pieces)=="","Blender fixture")
	check(Geo.radial_axis(board.pieces[1])==0,"horizontal cylinder")
	board._set_value(5,18)
	check(board.pieces[1][6]==18 and board.pieces[1][4]==60,"rotate cylinder diameter")
	board.click("undo")
	check(board.pieces[1][6]==20,"undo diameter")
	check(board.agent_edit(["pick","2"]),"agent pick")
	check(board.agent_edit(["move","Y","20"]) and board.pieces[1][2]==40,"agent move")
	check(board.agent_edit(["mate","1","+Y"]) and board.pieces[1][2]==20,"agent mate")
	check(not board.agent_edit(["rotate","Y","17"]),"agent rejects non-orthogonal rotation")
	check(board.agent_edit(["rotate","X","90"]),"agent rotate")
	check(board.agent_edit(["undo"]) and board.pieces[1][9]=="Yx","agent undo")
	check(board.agent_edit(["size","X","50"]) and board.pieces[1][4]==50,"agent size")
	board.click("undo")
	var args := ["save","Модуль"]
	for p in board.pieces:
		args.append(Plan.encode(p))
	var model := Model.new()
	var feet := Vector3(12,0,3)
	model.library.directory = ProjectSettings.globalize_path("res://artifacts/editor3-lib-%d"%Time.get_ticks_usec())
	check(model.execute("a",0,args,feet,[feet])=="","save")
	var fresh := Model.new()
	fresh.library.directory = model.library.directory
	check(fresh.execute("a",0,["use","Модуль"],feet,[feet])=="","reload")
	var source: Dictionary = fresh.books.a[0]
	check(source.pieces==board.pieces,"orientation preserved")
	var view := Renderer.new()
	var body := view.part(source,true)
	var shape = body.get_child(1)
	check(shape.basis.y==Vector3.RIGHT and is_equal_approx(shape.shape.height,.6),"collider")
	var visual := view.part(source,false)
	check(visual.get_child(1).basis==shape.basis,"same visual and collision axes")
	visual.free()
	body.free()
	view.free()
	for a in Geo.AXES:
		for b in Geo.AXES:
			var p := ["wedge",100,100,100,41,60,83,"frame","",a+b]
			if a.to_lower()==b.to_lower():
				check(not Plan.validate([p]).is_empty(),"invalid axis pair")
				continue
			check(Plan.validate([p])=="","valid basis")
			var basis := Geo.orientation(p)
			check(basis.determinant()==1,"right handed")
			for k in 3:
				var rotated := p.duplicate()
				for i in 4:
					Geo.rotate(rotated,k,1)
				check(Geo.orientation(rotated)==basis and rotated.slice(0,9)==p.slice(0,9),"full turn")
	for normal in Geo.UNITS:
		var p := ["panel",0,0,0,20,30,40,"frame",""]
		var support := ["box",80,80,80,50,50,50,"zinc",""]
		Geo.mate(p,support,normal,true)
		check(Plan.validate([p,support])=="","mate "+str(normal))
	var magnet := ["box",54,0,0,50,50,50,"frame",""]
	Geo.snap_axis(magnet,[["box",0,0,0,50,50,50,"frame",""],magnet],1,0,6)
	check(magnet[1]==50,"edge magnet")
	board.free()
	print("EDITOR3 ",total," checks, ",errors," failures")
	quit(1 if errors else 0)
