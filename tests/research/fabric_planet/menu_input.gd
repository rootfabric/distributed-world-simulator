extends Node

# A single viewport for runtime_inject_input. The ordinary two-client
# launcher disables the runtime bridge to avoid a port collision.
const View = preload("res://scripts/research/fabric_planet/chest_view.gd")
const Store = preload("res://scripts/research/fabric_planet/chest_stock.gd")
const POS := Vector2(-7.2,-1)
var view := View.new()
var stock := Store.new()
var status := ""
var uid := 0
var id := 0


func _send(spec: Dictionary) -> Dictionary:
	uid += 1
	return stock.construct("P1","build",str(uid),spec,POS,false,0,[])


func _ready() -> void:
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	get_window().size = Vector2i(800,520)
	stock.setup(["P1","P2"])
	id = _send({"piece":"floor","cell":Vector2i(-5,-1),"turn":0,"deck":false}).id
	for action in ["make","lid"]:
		_send({"id":id,"revision":stock.platforms[id].revision,"chest":action})
	add_child(view)
	view.me = "P1"
	view.building = false
	var parent := PanelContainer.new()
	view.add_child(parent)
	parent.add_child(view.hud)
	view._overlay()


func _at(button: Control) -> Array:
	var v := button.get_global_rect().get_center()
	return [int(v.x),int(v.y)]


func _physics_process(_dt: float) -> void:
	var pending := view.consume_placement()
	if not pending.is_empty():
		_send(pending.spec)
	stock.advance_platforms()
	var mine := {"storage":stock.storage_view("P1",POS,false,0),"placed":stock.projections(stock.walls,0),
		"change":stock.bags.P1.change,"notice":"","chest_held":0}
	view._latest = {"P1":mine}
	view._update_menu(mine)
	var ui := view.menu
	var state := {"visible":ui.visible,"mode":mine.placed[0].chest.mode,
		"items":mine.storage.nearby[id].get("items",[]),"count":mine.storage.bag.size(),
		"valid":stock.audit(),"request":view.build_requested}
	if ui.visible:
		state.bag = _at(ui.find_child("bag",true,false).get_child(0))
		if ui.actions.get_child_count():
			state.act = _at(ui.actions.get_child(0))
		if ui.opened:
			var box := ui.find_child("box",true,false)
			state.last = _at(box.get_child(3))
			state.second = _at(box.get_child(1))
	status = JSON.stringify(state)
