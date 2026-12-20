extends "res://tests/research/fabric_planet/menu_input.gd"

const ToolView = preload("res://scripts/research/fabric_planet/toolbox_view.gd")
const ToolStore = preload("res://scripts/research/fabric_planet/toolbox_stock.gd")


func _ready() -> void:
	view.free()
	view = ToolView.new()
	stock = ToolStore.new()
	super._ready()


func _physics_process(_dt: float) -> void:
	var pending := view.consume_placement()
	if not pending.is_empty():
		_send(pending.spec)
	stock.advance_platforms()
	var mine := {"storage":stock.storage_view("P1",POS,false,0),"placed":stock.projections(stock.walls,0),
		"change":stock.bags.P1.change,"scrap":stock.bags.P1.scrap.size(),"kits":stock.bags.P1.kit.size(),
		"notice":"","chest_held":0}
	view._latest = {"P1":mine}
	view._update_menu(mine)
	var ui := view.menu
	var c: Dictionary = mine.placed[0].chest
	var state := {"visible":ui.visible,"mode":c.mode,"kg":c.kg,"tray":mine.storage.tray,
		"rig":c.rig,"valid":stock.audit(),"buttons":{}}
	if ui.visible:
		for b in ui.find_children("*","Button",true,false):
			if b.is_visible_in_tree() and not b.disabled:
				state.buttons[b.text if b.text else b.tooltip_text] = _at(b)
	status = JSON.stringify(state)
