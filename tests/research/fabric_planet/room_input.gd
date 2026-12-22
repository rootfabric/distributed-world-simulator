extends Node
## Single viewport for MCP input. The regular ENet pair has its bridges disabled.
const View = preload("res://scripts/research/fabric_planet/room_view.gd")
const Room = preload("res://scripts/research/fabric_planet/room_stock.gd")
const POS := Vector2(-8.4,-2.55)
var view := View.new()
var stock := Room.new()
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
	stock.frame.tick()
	var mine := {"pos":POS,"owner":"A","placed":stock.projections(stock.walls,0),
		"scrap":stock.bags.P1.scrap.size(),"kits":0,"notice":notice,"partner_online":true,
		"loose":[],"phase":"LOAD"}
	view._latest = {"P1":mine}
	view._sync_items(mine,0.0)
	view._aim(view._latest)
	view._refresh_hud(mine,{},false)
	var targets := []
	for p in [Vector3(0,0.105,0),Vector3(0,0.655,0),Vector3(0,0.38,0.27)]:
		var point := view.camera.unproject_position(view.base.position+p)
		targets.append([roundi(point.x),roundi(point.y)])
	status = JSON.stringify({"targets":targets,"selected":view.selected,"seq":seq,"blocks":view.tiles.size(),
		"kg":stock.frame.mass,"failures":stock.frame.failures,"repairs":stock.frame.repairs,"valid":stock.audit()})
