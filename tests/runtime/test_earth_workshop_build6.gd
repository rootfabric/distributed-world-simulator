extends SceneTree

const View = preload("res://scripts/construction/workshop/client.gd")
const Model = View.Model
const Parts = Model.Parts
const Plan = Parts.Blueprint
const Stock = Plan.Stock
const FEET := Vector3(12,0,3)
var checks := 0
var failures := 0


class Net:
	signal workshop_changed
	var workshop_frame := {"book":[],"held":[],"note":""}


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ",what)


func key(view,code: int,ctrl := false,shift := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	check(view.input(event),"hotkey "+str(code))


func run() -> void:
	var view := View.new()
	view.net = Net.new()
	root.add_child(view)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = FEET+Vector3.UP*1.65
	camera.look_at(Vector3(12.13,0,.17))
	camera.force_update_transform()
	for pair in [[KEY_PAGEUP,KEY_PAGEDOWN],[KEY_INSERT,KEY_DELETE],[KEY_HOME,KEY_END]]:
		key(view,pair[0])
		check(view.turn!=0,"forward turn")
		key(view,pair[1])
		check(view.turn==0,"inverse turn")
	key(view,KEY_G)
	check(view.grid_cm==1,"1 cm mode")
	view.aim(camera,FEET)
	check(view.preview.slice(2,5)==["1213","0","17"],"precise ground")
	key(view,KEY_G,false,true)
	check(view.grid_cm==0,"return to auto")
	var poses := {}
	view.selected = "beam"
	for t in 24:
		var basis := Parts.rotation(t)
		var token := Parts.turn_token(t)
		check(Parts.parse_turn(token)==t and basis.determinant()==1.,"valid pose "+token)
		poses[Plan.Geo.encode(basis)] = true
		view.turn = t
		view.aim(camera,FEET)
		var world := Model.new()
		var reason := world.execute("a",0,view.preview,FEET,[FEET])
		check(view.invalid=="" and reason=="","ground "+token+" "+reason)
		if world.rows.is_empty():
			continue
		check(absf(Parts.envelope(world.rows[0]).position.y)<.001,"ground contact")
		var light := Model.expand({"k":"light","t":t,"x":0,"y":0,"z":0,"parent":0},30)
		for i in light.size():
			var desired := Transform3D(basis,Vector3.ZERO)*Parts.pose(Model.LIGHT[i])
			check(Parts.pose(light[i]).is_equal_approx(desired),"rotated rig")
		var back := Model.expand({"k":"held","t":0,"x":0,"y":0,"z":0,"parent":0},60,light,true)
		check(back[1].id==32 and back[1].parent==31 and Parts.pose(back[1])==Parts.pose(Model.LIGHT[1]),"inverse rig")
	check(poses.size()==24,"unique poses")
	check(not Model.valid(["put","cube","1","0","1","xx","0"]),"invalid pose")
	key(view,KEY_BACKSPACE)
	view.model.seed_room()
	var original := view.model.snapshot()
	view.last_feet = Vector3(12,0,-2)
	view.target = 1
	key(view,KEY_C,true)
	var board = view.board
	print("CAPTURE ",view.model.connected_ids(1).size()," rows, ",board.pieces.size()," solids ",Plan.validate(board.pieces))
	check(board.visible and board.spatial and board.pieces.size()>32 and Plan.validate(board.pieces)=="","seed room captured")
	var plan: Array = board.pieces.duplicate(true)
	check(board.agent_edit(["material","steel"]) and board.agent_edit(["color","rose"]),"edit selection")
	check(view.model.snapshot()==original,"source untouched")
	board.click("close")
	view.target = 19
	key(view,KEY_C,false,true)
	check(board.visible and board.pieces.size()==22,"table with light rig")
	board.click("close")
	var chamber := Model.new()
	var book := Plan.prototype("Room",plan)
	chamber.books.a = [book]
	var msg := chamber.execute("a",0,["put","copy","1300","0","600","0","0"],Vector3(13,0,1),[])
	check(msg=="","place whole room "+msg)
	var saved := Plan.new()
	saved.directory = ProjectSettings.globalize_path("res://artifacts/r6-%d"%Time.get_ticks_usec())
	check(saved.change("a","Room",plan)=="","room saved")
	var fresh := Plan.new()
	fresh.directory = saved.directory
	check(fresh.list_for("a").get("Room")==plan,"saved room read")
	var old := ["box",0,0,0,50,50,50,"oak",""]
	board.open([],false)
	board.replace([old])
	check(board.agent_edit(["color","blue"]) and Stock.of(board.pieces[0])=="wood","repaint old wood")
	check(Plan.COLORS.size()==24 and Parts.PALETTE.size()==24,"palette")
	for color in Plan.COLORS:
		check(board.agent_edit(["color",color]) and board.pieces[0][7]==color,"paint "+color)
	for id in Stock.IDS:
		check(board.agent_edit(["material",id]),"material "+id)
		board.click("turn:0")
		var p: Array = board.pieces[0]
		check(Plan.decode(Plan.encode(p))==p and Stock.of(p)==id and Plan.validate([p])=="","wire "+id)
		var item: Array = Plan.solids(Plan.prototype(id,[p]))[0]
		var law = Stock.profile(id)
		var dent := Stock.impact(item,{},Vector3.BACK,law.dent*40.)
		check(dent.stage=="dented" and Stock.compressed(item,dent).size.z<.5,"deforms "+id)
		check(Stock.impact(item,dent,Vector3.BACK,law.tear*40.).stage=="broken","ruptures "+id)
	check(Plan.validate([old+["xy","fake"]])!="","unknown material")
	_test_damage(view)
	camera.free()
	view.free()
	print("BUILD6 ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)


func _test_damage(view: Node) -> void:
	var m := Model.new()
	var pieces := [["box",0,0,0,50,50,50,"blue","","xy","sheet"],["box",50,0,0,50,50,50,"blue","","xy","steel"]]
	m.books.a = [Plan.prototype("test",pieces)]
	check(m.execute("a",0,["put","copy","1225","0","100","0","0"],FEET,[])=="","pair")
	var ray := Vector3.FORWARD
	for i in 3:
		var pick := m.ray(Vector3(12,.25,3),ray,3.3)
		check(pick.id==1 and pick.index==0,"nearest piece")
		var hit := m.impact(pick,1200)
		check(hit.work==30*(i+1) and m.revision==i+2,"cumulative")
		check(m.books.a[0].pieces==pieces and m.undo.is_empty(),"plan and undo")
		if i==0:
			var shape = view.part(m.rows[0],true)
			check(is_equal_approx(shape.get_child(0).shape.size.z,m.shapes[1][0].size.z) and m.shapes[1][0].size.z<.5,"dent collider")
			shape.free()
	check(m.shapes[1].size()==1 and m.ray(Vector3(12,.25,3),ray).id==0,"hole after failure")
	var other := m.ray(Vector3(12.5,.25,3),ray)
	check(other.index==1 and m.impact(other,1200).stage=="intact","steel resists, index stable")
	var copy := m.capture(["1"],FEET)
	check(copy.size()==1 and Stock.of(copy[0])=="steel","capture surviving piece")
	var replica := Model.new()
	replica.load_frame(m.snapshot())
	check(replica.shapes==m.shapes,"replica")
	for i in 6:
		m.impact(other,1200)
	check(m.rows.is_empty() and m.shapes.is_empty(),"last piece removed")
	var sample := [AABB(Vector3.ZERO,Vector3.ONE),"frame"]
	var damage := Stock.impact(sample,{},Vector3.BACK,2400.)
	var first := Stock.compressed(sample,damage)
	damage = Stock.impact(sample,damage,Vector3.LEFT,2400.)
	var second := Stock.compressed(sample,damage)
	check(second.size.z==first.size.z and second.size.x<first.size.x,"successive axes retain both dents")
	var stack := [["box",0,0,0,50,50,50,"trim","","xy","sheet"],["box",0,50,0,50,50,50,"blue","","xy","steel"]]
	m.books.a = [Plan.prototype("column",stack)]
	check(m.execute("a",m.revision,["put","copy","1200","0","100","0","0"],FEET,[])=="","column")
	check(m.execute("a",m.revision,["put","cube","1200","100","100","0",str(m.rows[0].id)],FEET,[])=="","dependent cube")
	check(m.ray(Vector3(12,.25,6),ray,3.3).id==0,"beyond pickaxe reach")
	for i in 3:
		m.impact(m.ray(Vector3(12,.25,3),ray),1200)
	check(m.rows.size()==1 and m.rows[0].k=="cube" and m.rows[0].parent==0 and m.rows[0].y==0,"dependent cube survives destroyed column and lands")
