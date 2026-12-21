extends SceneTree
const Store = preload("res://scripts/research/fabric_planet/room_stock.gd")
const Frame = Store.Frame
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
var stock := Store.new()
var model := stock.frame
var count := 0
var errors := 0
var serial := 0


func check(ok: bool, label: String) -> void:
	count += 1
	if not ok:
		push_error(label)
		errors += 1


func command(at: Vector3i, tool: int, player := "P1") -> Dictionary:
	serial += 1
	var spec := {"cell":at,"tool":tool,"revision":model.version}
	return stock.construct(player,"build",str(serial),spec,Frame.ORIGIN,false,0,[])


const BASE := Vector3i.ZERO
const TOP := Vector3i.UP
const TIP := Vector3i(1,1,0)
const FOOT := Vector3i(0,0,1)
const CARGO := Vector3i(0,4,1)


func _initialize() -> void:
	call_deferred("run")


func reset() -> void:
	stock = Store.new()
	model = stock.frame
	check(stock.setup(["P1","P2"]) and stock.units == 80 and stock.audit(),"base")


func advance(n: int) -> void:
	for i in n:
		model.tick()
	check(stock.audit(),"audit after tick")


func raw(spec: Dictionary, op: String, pos := Frame.ORIGIN, bodies := []) -> Dictionary:
	return stock.construct("P1","build",op,spec,pos,false,0,bodies)


func guards() -> void:
	reset()
	var a := {"cell":BASE,"tool":1,"revision":model.version}
	check(not raw(a,"remote",Vector2.ZERO).ok,"remote")
	check(not raw(a,"body",Frame.ORIGIN,[Frame.ORIGIN]).ok,"occupied")
	check(not raw({"cell":BASE,"tool":1,"revision":1,"force":1},"extra").ok,"client force")
	check(not raw({"cell":BASE,"tool":1.0,"revision":1},"malformed").ok,"float tool")
	check(not command(Vector3i(0,-1,0),0).ok,"below ground")
	check(not command(Vector3i(4,0,0),0).ok,"off grid")
	check(not command(TOP,1).ok,"no floating")
	check(raw(a,"put").ok and raw(a,"put").replay,"retry")
	check(not raw(a,"late").ok,"stale version")
	check(not stock.construct("P2","build","put",a,Frame.ORIGIN,false,0,[]).ok,"wrong owner")
	check(not command(BASE,2).ok and stock.audit(),"already placed")
	check(not command(BASE,7).ok,"empty brace")
	check(command(BASE,3).ok and not command(TOP,1).ok,"cargo clearance")
	check(command(BASE,3).ok and command(TOP,1).ok,"unload")
	check(not command(BASE,3).ok,"occupied above")
	var r := stock.report()
	check(Index.valid_extra("room",{"model":"floor","room":r}),"shape accepted")
	var copy := r.duplicate(true)
	copy.private_id = 47
	check(not Index.valid_extra("room",{"model":"floor","room":copy}),"no metadata")
	copy = r.duplicate(true)
	copy.blocks[0] = 5
	check(not Index.valid_extra("room",{"model":"floor","room":copy}),"bad projection")
	check(stock.report() == r,"detached projection")
	check(not command(BASE,42).ok and stock.audit(),"unknown command")


func contacts() -> void:
	for j in 3:
		reset()
		check(command(BASE,j).ok and command(TOP,j).ok,"column")
		check(absf(model.reaction-39.24) < 1e-5 and model.groups.size()==1,"gravity")
		check(model.center.is_equal_approx(Vector3.UP*Frame.PITCH),"centre of mass")
		var result := command(TIP,j)
		check(result.ok == (j != Frame.DRY),"dry has no shear")
		if j == Frame.DRY:
			continue
		check(command(TIP,3).ok,"cantilever")
		var before := model.rebakes
		advance(29)
		check(model.failures==0 and model.rebakes==before,"cached and no early break")
		advance(1)
		check((model.failures == 1) == (j==Frame.MORTAR),"mortar breaks before bolts")
		if j==Frame.MORTAR:
			check(model.severed.size()==1 and model.falls.size()==1,"joint separated")
			check(not command(BASE,6).ok,"repair during flight")
			advance(30)
			check(is_equal_approx(model.cells[TIP].drop,Frame.PITCH),"landed")
			check(not command(Vector3i.RIGHT,2).ok,"rubble clearance")
			check(command(TIP,5).ok and stock.audit(),"recover cargo")
		else:
			check(model.peak < 1 and model.groups.size()==1,"bolted cantilever")
	reset()
	check(command(BASE,2).ok and command(TOP,2).ok and command(TIP,2).ok,"arch")
	check(command(BASE,4).ok and command(BASE,4).ok,"two hits")
	check(model.falls.size()==1 and model.falls[0].parts.size()==2,"rigid pair")
	advance(3)
	check(model.cells[TOP].drop>0 and model.cells[TOP].drop<Frame.PITCH,"gravity step")
	check(model.cells[TOP].drop==model.cells[TIP].drop,"preserve offsets")
	advance(30)
	check(model.falls.is_empty() and model.mass==0.0,"unanchored")
	check(command(BASE,6).ok and model.mass==6 and model.valid,"restore")
	check(command(Vector3i.RIGHT,2).ok,"second support")
	check(absf(model.cells[BASE].reaction-39.24)<1e-5,"symmetry")
	check(command(BASE,5).ok and model.mass==6 and model.lifts==1,"alternate load path")
	check(absf(model.cells[Vector3i.RIGHT].reaction-58.86)<1e-5,"redistribution")


func missing_foot() -> void:
	reset()
	for y in 4:
		check(command(Vector3i(0,y,0),2).ok,"build upright")
	check(command(BASE,5).ok,"dismantle bottom block")
	advance(35)
	var before := stock.report()
	var denied := command(BASE,6)
	check(not denied.ok and stock.report()==before,"refuse repair in midair")
	check(not command(BASE,2).ok,"landed blocks occupy the footprint")
	for y in range(3,0,-1):
		check(command(Vector3i(0,y,0),5).ok,"pick up rubble")
	check(command(BASE,2).ok and stock.audit(),"rebuild lost support")


func cargo_contact(before: bool) -> void:
	reset()
	var canopy := Vector3i(0,3,0)
	for y in 4:
		check(command(Vector3i(1,y,0),2).ok,"side post")
	check(command(BASE,2).ok and command(canopy,2).ok,"canopy with vertical gap")
	if before:
		check(command(BASE,3).ok,"load before fall")
	check(command(Vector3i(1,3,0),5).ok,"release canopy")
	advance(30)
	var expected := Frame.PITCH if before else 2*Frame.PITCH
	check(is_equal_approx(model.cells[canopy].drop,expected),"cargo stops falling canopy")
	if not before:
		var state := stock.report()
		check(not command(BASE,3).ok and stock.report()==state,"reject load inside rubble")
	check(command(Vector3i(1,3,0),2).ok and command(BASE,6).ok and stock.audit(),"canopy repair")


func scenario(props: int) -> void:
	reset()
	for p in preload("res://tests/research/fabric_planet/room_layout.gd").layout():
		check(command(p[0],p[1],p[2]).ok and stock.audit() and model.peak<=1,"place "+str(p))
	check(command(CARGO,3,"P2").ok and model.mass==120,"load")
	if props >= 1:
		var spec := {"cell":Vector3i(-1,4,1),"tool":7,"revision":model.version}
		var pos := Frame.world(spec.cell)
		check(not raw(spec,"body",pos,[pos]).ok and model.cells.size()==55,"blocked brace")
		check(command(spec.cell,7).ok,"shore left")
	if props == 2:
		check(command(Vector3i(1,4,1),7,"P2").ok,"shore right")
	var before: PackedInt32Array = stock.report().blocks
	var kg := model.mass
	check(command(FOOT,4).ok and model.failures==0,"local damage")
	check(command(FOOT,4).ok and model.failures==1,"initial failure")
	var peak := model.peak
	advance(180)
	print("SHORES ",props," peak ",peak," failures ",model.failures," groups released ",model.lifts)
	check(model.falls.is_empty() and model.peak<1,"settled")
	if props==2:
		check(model.failures==1 and peak<1 and model.intact(CARGO),"protected")
	else:
		check(model.failures>1 and peak>1 and not model.intact(CARGO),"cascade")
	check(command(BASE,6).ok and model.mass==kg and not model.dirty(),"repair")
	check(stock.report().blocks==before and stock.audit(),"exact reconstruction")


func run() -> void:
	guards()
	contacts()
	missing_foot()
	cargo_contact(false)
	cargo_contact(true)
	for n in 3:
		scenario(n)
	print("ROOM_TEST ",count," errors ",errors)
	quit(int(errors>0))
