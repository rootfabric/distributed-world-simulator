extends Node
## Single viewport for MCP input. The regular ENet pair has its bridges disabled.
const View = preload("res://scripts/research/fabric_planet/brick_view.gd")
const Stock = preload("res://scripts/research/fabric_planet/brick_stock.gd")
const POS := Vector2(-8.2,-1.7)
var view := View.new()
var stock := Stock.new()
var status := ""
var seq := 0
var notice := ""


func _ready() -> void:
	get_window().size = Vector2i(800,520)
	stock.setup(["P1","P2"])
	add_child(view)
	view.setup("P1")


func _physics_process(_dt: float) -> void:
	var cmd := view.consume_placement()
	if not cmd.is_empty():
		seq += 1
		notice = stock.construct("P1","build",str(seq),cmd.spec,POS,false,0,[POS]).notice
	if Engine.get_physics_frames()%2 == 0:
		stock.step_wall()
	var mine := {"pos":POS,"owner":"A","placed":stock.projections(stock.walls,0),
		"scrap":stock.bags.P1.scrap.size(),"kits":0,"notice":notice,"partner_online":true,
		"loose":[],"phase":"LOAD"}
	view._latest = {"P1":mine}
	view._sync_items(mine,0.0)
	view._aim(view._latest)
	view._refresh_hud(mine,{},false)
	var p := Stock.Wall.center(170)+Vector3.BACK*Stock.Wall.SIZE.z*0.5
	var pixel := view.camera.unproject_position(view.site.position+p)
	status = JSON.stringify({"target":[roundi(pixel.x),roundi(pixel.y)],"selected":view.selected,
		"seq":seq,"phase":stock.wall.phase,"hits":stock.wall.impacts,"holes":stock.wall.rubble.size(),
		"valid":stock.audit()})
