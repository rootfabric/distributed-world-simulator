extends Node
## Single viewport for MCP input. The regular ENet pair has its bridges disabled.
const View = preload("res://scripts/research/fabric_planet/house_view.gd")
const Stock = preload("res://scripts/research/fabric_planet/house_stock.gd")
const POS := Vector2(-9.2,-1.1)
var view := View.new()
var stock := Stock.new()
var status := ""
var seq := 0
var notice := ""


func _ready() -> void:
	get_window().size = Vector2i(800,520)
	add_child(stock.home)
	stock.setup(["P1","P2"])
	add_child(view)
	view.setup("P1")


func _physics_process(_dt: float) -> void:
	var cmd := view.consume_placement()
	if not cmd.is_empty():
		seq += 1
		notice = stock.construct("P1","build",str(seq),cmd.spec,POS,false,0,[POS]).notice
	if Engine.get_physics_frames()%2 == 0:
		stock.step_house()
	var mine := {"pos":POS,"owner":"A","placed":stock.projections(stock.walls,0),
		"scrap":stock.bags.P1.scrap.size(),"kits":0,"notice":notice,"partner_online":true,
		"loose":[],"phase":"LOAD"}
	view._latest = {"P1":mine}
	view._sync_items(mine,0.0)
	view._aim(view._latest)
	view._refresh_hud(mine,{},false)
	var p := stock.home.plan
	var point := p.pose[p.cells[Vector3i(0,5,2)]].origin+Vector3.BACK*p.T*0.5
	var pixel := view.camera.unproject_position(view.site.position+point)
	var second := view.camera.unproject_position(view.site.position+p.pose[p.cells[Vector3i(0,11,2)]].origin)
	status = JSON.stringify({"right":[roundi(second.x),roundi(second.y)],"target":[roundi(pixel.x),roundi(pixel.y)],"selected":view.selected,
		"seq":seq,"shots":stock.home.shots,"wake":stock.home.reactivated,"phase":stock.home.phase,"hits":stock.home.hits,"holes":stock.home.rest.size(),
		"decks":stock.home.decks,"cut":view.cut,"valid":stock.audit()})
