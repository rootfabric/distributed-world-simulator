extends "res://scripts/research/fabric_planet/workshop.gd"

const ChestStock = preload("res://scripts/research/fabric_planet/chest_stock.gd")


func _initialize() -> void:
	super._initialize()
	view_path = "res://scripts/research/fabric_planet/chest_view.gd"
	if OS.get_environment("DWS_TOOLBOX") == "1":
		view_path = "res://scripts/research/fabric_planet/toolbox_view.gd"


func _new_workshop() -> RefCounted:
	if OS.get_environment("DWS_TOOLBOX") == "1":
		return load("res://scripts/research/fabric_planet/toolbox_stock.gd").new()
	return ChestStock.new()


func _input_tick() -> void:
	if view == null or not view.menu.visible or not seen.has(role):
		return super._input_tick()
	# The relay polls physical keys independently of Control._input.
	auto_run = false
	for key in _key_actions():
		held[key] = Input.is_physical_key_pressed(key)
	var msg: Dictionary = view.consume_placement()
	msg.axis = Vector2.ZERO
	_send_controls(msg)
