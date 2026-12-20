extends "res://scripts/research/fabric_planet/workshop.gd"

const ChestStock = preload("res://scripts/research/fabric_planet/chest_stock.gd")


func _initialize() -> void:
	super._initialize()
	view_path = "res://scripts/research/fabric_planet/chest_view.gd"


func _new_workshop() -> RefCounted:
	return ChestStock.new()
