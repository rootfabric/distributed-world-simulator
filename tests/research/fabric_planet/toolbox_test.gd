extends "res://tests/research/fabric_planet/chest_test.gd"

const RigStock = preload("res://scripts/research/fabric_planet/toolbox_stock.gd")
const RigView = preload("res://scripts/research/fabric_planet/toolbox_view.gd")
const Box = RigStock.Box
const SIZE := Vector3i(56,32,24)
const RIGHT := Vector2i(4,0)
const TOOL := Vector2i(1,1)
const START := Vector2i(0,3)
const END := Vector2i(3,3)
var bank := RigStock.new()


func cmd(fit: String, at := Vector2i.ZERO, p := "P1", tool := "hammer") -> Dictionary:
	return {"fit":fit,"id":id,"revision":bank.platforms[id].revision,"change":bank.bags[p].change,
		"at":at,"tool":tool,"turn":false,"dims":SIZE}


func clearance(dims: Vector3i, clears: bool) -> void:
	bank = RigStock.new()
	stock = bank
	check(stock.setup(["P1","P2"]),"clearance setup")
	id = send(plan("floor")).id
	tick(1)
	check(act("make"),"case under shelf")
	var resize := cmd("resize")
	resize.dims = dims
	check(send(resize).ok and act("lid") and act("open"),"open resized case")
	tick(60)
	var wall: int = send(plan("wall")).id
	check(send({"work":"pine"}).ok,"shelf material")
	var install := {"work":"mount","id":wall,"rev":bank.sockets[wall].revision}
	check(send(install).ok==clears,"late shelf vs resized lid")
	check(act("lower"),"lower resized lid")
	tick(60)
	if bank.sockets[wall].part.is_empty():
		check(send(install).ok,"fit shelf when closed")
	check(act("open"),"lift under shelf")
	tick(60)
	check(bank.stands[id].accessible()==clears and bank.audit(),"clearance at actual dimensions")
	check(not send(cmd("left")).ok,"no tilt underneath shelf")
	if not clears:
		check(is_equal_approx(bank.stands[id].lid.angle,asin(0.64)),"full size contact")


func mixed_removal() -> void:
	bank = RigStock.new()
	stock = bank
	check(stock.setup(["P1","P2"]),"removal setup")
	id = send(plan("floor")).id
	tick(1)
	var stale := request("lid")
	var previous: int = bank.bags.P1.change
	var denied := send(stale,"P1",WEST,"remove")
	check(not denied.ok and bank.bags.P1.change==previous and bank.platforms.has(id) and (
		bank.receipts.has("op%d"%nonce)),"malformed removal rejected before mutation")
	stale.erase("chest")
	check(send(stale,"P1",WEST,"remove").ok and not bank.platforms.has(id) and bank.audit(),"normal removal")


func _initialize() -> void:
	quit(1)
	stock = bank
	check(bank.setup(["P1","P2"]),"setup")
	id = send(plan("floor")).id
	tick(1)
	check(act("make"),"build")
	var box: Box = bank.stands[id]
	var bad := cmd("resize")
	bad.dims.x = 60
	check(not send(bad).ok and send(cmd("resize")).ok and box.dims==SIZE,"resize")
	check(Box.grid(box.dims)==Vector2i(7,4),"pitch")
	var first := cmd("scrap",START)
	check(not send(first,"P1",Vector2.ZERO).ok and not send(first,"P1",WEST,"build",true).ok,"distance and deck")
	check(send(first).ok and bank.construct("P1","build","op%d"%nonce,first,WEST,false,0,[]).replay,"replay")
	check(not send(first).ok and not send(cmd("resize")).ok,"stale and occupied")
	check(not act("salvage") and not act("wheels") and not act("take"),"legacy bypass")
	check(not send({"id":id,"move":"all","item":0,"slot":-1,"revision":bank.platforms[id].revision,
		"change":bank.bags.P1.change}).ok,"old menu denied")
	var loose: int = box.mounts[START].item.id
	check(send(cmd("holder",TOOL)).ok and send(cmd("fasten",TOOL)).ok,"fixed hammer")
	var hammer: int = box.mounts[TOOL].clips[0].item.id
	check(not send(cmd("divide",Vector2i(2,0))).ok,"cut through holder")
	check(send(cmd("divide",RIGHT)).ok and box.boundary==4,"divider")
	check(not send(cmd("divide",RIGHT)).ok and box.boundary==4,"explicit removal only")
	check(not send(cmd("holder",Vector2i(3,2))).ok,"cross divider")
	var rotated := cmd("loose",Vector2i(6,2))
	check(not send(rotated).ok,"overhang")
	rotated.turn = true
	check(send(rotated).ok and send(cmd("remove",Vector2i(6,3))).ok,"rotate and remove by footprint")
	check(send(cmd("assemble")).ok and send(cmd("clip")).ok and (
		send(cmd("clip",Vector2i.RIGHT,"P1","wrench")).ok),"assemble")
	var parts := Box.tokens(bank.hand.P1).duplicate(true)
	var kg: float = box.load_at_base().kg
	check(not send(cmd("tray",Vector2i(2,0))).ok and bank.hand.has("P1"),"tray collides")
	var installed := cmd("tray",RIGHT)
	check(send(installed).ok and bank.audit() and not bank.hand.has("P1"),"mount")
	check(box.load_at_base().kg==kg+8 and box.rigid.count==7,"compiled frame")
	check(box.load_at_base().inertia.x>0 and box.load_at_base().inertia.y>0,"moments")
	check(not send(cmd("scrap",RIGHT)).ok and not send(cmd("fasten",RIGHT)).ok,"overlap")
	var old := cmd("remove",RIGHT,"P2")
	check(act("lid") and not send(old,"P2").ok and not send(cmd("remove",RIGHT)).ok,"closure")
	check(not bank.storage_view("P1",WEST,false,0).nearby[id].has("pieces") and (
		box.report().rig.shapes.is_empty()),"closed privacy")
	check(not send(cmd("right")).ok and act("bolt"),"bolt")
	var centre: Vector3 = box.load_at_base().center
	var compiled := box.rigid.duplicate()
	check(send(cmd("right")).ok and not act("carry"),"incline")
	tick(1)
	check(box.mounts.has(START),"no teleport")
	tick(100)
	check(box.mounts[END].item.id==loose and box.mounts[TOOL].clips[0].item.id==hammer,"stops at divider")
	check(compiled==box.rigid and box.load_at_base().center.x>centre.x,"rigid cache and movable mass")
	check(send(cmd("level")).ok and act("carry","P2") and bank.audit(),"carry")
	var payload := box.load_at_base()
	id = send(plan("floor",1)).id
	var place := request("place")
	place.carried = box.body.id
	check(send(place,"P2",EAST).ok and bank.stands[id].load_at_base()==payload,"place intact")
	check(act("bolt","P2",EAST) and act("open","P2",EAST),"reopen")
	tick(60)
	var state := {"model":"floor","depot":bank.platforms[id].report,"chest":box.report()}
	check(Index.valid_extra("chest",state),"schema")
	state.chest.rig.shapes[0].append(hammer)
	check(not Index.valid_extra("chest",state),"unknown public field")
	check(bank.storage_view("P2",EAST,false,0).nearby[id].pieces[RIGHT].clips[0].id==parts[1].id,"private serial")
	var before := box.rigid.duplicate()
	var race := cmd("remove",RIGHT)
	check(send(cmd("remove",RIGHT,"P2"),"P2",EAST).ok and not send(race,"P1",EAST).ok,"race")
	check(Box.tokens(bank.hand.P2)==parts and box.load_at_base().kg==payload.kg-8,"extract intact")
	check(send(cmd("tray",RIGHT,"P2"),"P2",EAST).ok and box.rigid==before,"recompile")
	check(send(cmd("remove",RIGHT,"P2"),"P2",EAST).ok and send(cmd("unpack",RIGHT,"P2"),"P2",EAST).ok,"disassemble")
	check(bank.tools.P2.size()==2 and bank.bags.P2.kit.back().id==parts[0].id,"tray parts recovered")
	check(send(cmd("remove",TOOL),"P1",EAST).ok and box.mounts[TOOL].clips[0].is_empty(),"unclip")
	check(send(cmd("remove",TOOL),"P1",EAST).ok and not box.mounts.has(TOOL),"remove holder")
	check(send(cmd("undivide"),"P1",EAST).ok and send(cmd("right"),"P1",EAST).ok,"free path")
	tick(120)
	check(box.mounts[Vector2i(6,3)].item.id==loose and bank.audit() and bank.units==80,"right wall and conservation")
	clearance(Vector3i(24,16,16),true)
	clearance(Vector3i(56,42,34),false)
	mixed_removal()
	print("TOOLBOX checks=",checks," errors=",errors)
	quit(1 if errors else 0)
