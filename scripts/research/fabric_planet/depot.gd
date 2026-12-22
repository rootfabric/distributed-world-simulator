extends "res://scripts/runtime/networked_gameplay/planet_duo/builder.gd"

const Depot = preload("res://scripts/research/fabric_planet/depot_stock.gd")


func _initialize() -> void:
	super._initialize()
	# This mode owns one synchronous gateway evaluation. Never combine it
	# with a delayed SHADOW report or accept a client-supplied force.
	_fabric = null
	view_path = "res://scripts/research/fabric_planet/depot_view.gd"


func _new_workshop() -> RefCounted:
	return Depot.new()


func _advance(now: int) -> void:
	stock.sample(router.routes, peers)
	super._advance(now)
	for id in stock.advance_platforms():
		_record("DEPOT_BREAK %d %d %d" % [id, stock.platforms[id].breaks, router.ticks])


func fabric_snapshot() -> Dictionary:
	var rows := []
	for id in stock.platforms:
		var report: Dictionary = stock.platforms[id].report.duplicate()
		report.id = id
		rows.append(report)
	return {"profile":"depot-v1","status":"ready","generation":router.ticks,"parts":rows}
