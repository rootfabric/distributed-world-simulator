extends SceneTree

const Physics = preload("res://scripts/world/earth/earth_fabric_compiler.gd")
const Hill = preload("res://scripts/world/earth/hill/hill_session.gd")
const App = preload("res://scripts/app/earth_char1_avatar_app.gd")
const Shell = preload("res://scripts/ui/inventory/networked/earth_pack_shell.gd")
const Space = preload("res://scripts/world/earth/earth_fabric_space.gd")


func _initialize() -> void:
	var hill := Hill.new()
	var iron := Hill.M.IRON
	hill.h.accounts = {"a/0":{iron:2}, "a/3":{iron:1}, "b/0":{iron:7}}
	var ore: Dictionary = hill.backpack("a")[iron]
	assert(ore.units == 3 and ore.litres == 46.875)
	assert(is_equal_approx(ore.kg, 192.1875))
	hill.h.accounts["a/0"][iron] = 0
	assert(hill.backpack("a")[iron].units == 1)
	var shell := Shell.new()
	shell._actor = "a"
	shell._hill = hill
	assert(shell.command(["status"]).details.deposits[iron].units == 1)
	hill.h.accounts["a/3"][iron] = 0
	hill.h.revision += 1
	assert(shell.command(["status"]).details.deposits.is_empty())
	shell.board.free()
	shell.free()
	var items := {
		"root":{"definition_id":"item/grip/crate","location":{"kind":"WORLD"}},
		"box":{"definition_id":"item/grip/crate","location":{"kind":"CONTAINER","container_id":"outer"}},
		"ore":{"definition_id":"item/ore","quantity":3,"location":{"kind":"CONTAINER","container_id":"inner"}}
	}
	var containers := {"outer":{"owner_item_id":"root"}, "inner":{"owner_item_id":"box"}}
	var cargo := Physics.cargo_masses(items, containers)
	assert(cargo.root == 28.0 and cargo.box == 24.0)
	items.ore.location = {"kind":"INVENTORY"}
	assert(Physics.cargo_masses(items, containers).root == 4.0)
	var lamp := App.new()
	lamp._preview_light("one", true, "op")
	assert(lamp._local_light("one", false))
	lamp._light_preview.accepted = true
	assert(lamp._local_light("one", true) and lamp._light_preview.is_empty())
	lamp._preview_light("one", false, "op2")
	assert(lamp._local_light("two", true))
	lamp._preview_light("one", true, "op3")
	lamp._light_preview.until = 0
	assert(not lamp._local_light("one", false))
	lamp.free()
	print("INV PHYSICAL PASS")
	quit()
