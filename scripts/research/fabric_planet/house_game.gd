extends "res://scripts/runtime/networked_gameplay/planet_duo/builder.gd"
const Houses = preload("res://scripts/research/fabric_planet/house_stock.gd")


func _initialize() -> void:
	super._initialize()
	_fabric = null
	view_path = "res://scripts/research/fabric_planet/house_view.gd"


func _new_workshop() -> RefCounted:
	var s := Houses.new()
	root.add_child(s.home)
	return s


func _spawn_position(p: String) -> Vector2:
	return Vector2(-9.2 if p=="P1" else -6.8,-1.1)


func _build_barriers(_ship_x: float) -> Array:
	return stock.home.barriers


func _advance(now: int) -> void:
	super._advance(now)
	if stock.step_house():
		var h = stock.home
		if not h.balanced():
			return fail("house balance")
		if h.phase==0:
			_record("COLLAPSE %d %d %d %d %d" % [h.shots,h.secondary,h.pierced,h.reactivated,h.taken.size()])
			_record("HOUSE_IDLE %d %d %d %d %d %d %d %d" % [h.revision,h.decks,h.roofs,
				h.rest.size(),h.pile.get_child_count(),h.groups,h.bakes,h.compactions])
