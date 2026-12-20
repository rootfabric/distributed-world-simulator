extends "res://scripts/runtime/networked_gameplay/planet_duo/relay.gd"

const Rules = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_rules.gd")
const Store = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_stock.gd")
const Yard = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_space.gd")
const ACTIONS := {KEY_Q:"handle", KEY_C:"craft", KEY_G:"give", KEY_T:"sail", KEY_ENTER:"again"}


func _initialize() -> void:
	super._initialize()
	space = Yard.new()
	view_path = "res://scripts/runtime/networked_gameplay/planet_duo/build_view.gd"


func _new_workshop() -> RefCounted:
	return Store.new()


func _key_actions() -> Dictionary:
	return ACTIONS


func _input_tick() -> void:
	if view != null and seen.has(role):
		if view.take_manual():
			auto_run = false
		var command: Dictionary = view.consume_placement()
		if not command.is_empty():
			auto_run = false
			command.axis = view.read_axis()
			_send_controls(command)
	super._input_tick()


func _handle_input(p: String, m: Dictionary) -> void:
	var count: int = jobs[p].size()
	super._handle_input(p, m)
	if jobs[p].size() > count and m.action in ["build", "remove"]:
		jobs[p].back().spec = m.spec if m.get("spec") is Dictionary else {}


func _action(p: String, cmd: Dictionary) -> void:
	if cmd.kind not in ["build", "remove"]:
		return super._action(p, cmd)
	jobs[p].pop_front()
	if cmd.round != round_id:
		return
	var route: Dictionary = router.routes[p]
	var state: Dictionary = route.state
	# Protect both committed positions and the destinations of outstanding steps.
	var bodies := []
	for r in router.routes.values():
		bodies.append(r.state.pos)
		if r.wait == "step":
			bodies.append(r.expected)
	var result: Dictionary = stock.construct(p, cmd.kind, cmd.op, cmd.spec, state.pos,
		route.owner == "C", state.ship_x, bodies)
	_notice(p, result.notice)
	_record("ASSEMBLY %s %s %d %s %s %s %s" % [
		p, cmd.kind, result.id, route.owner, result.ok, result.replay, cmd.op])


func _advance(now: int) -> void:
	super._advance(now)
	if phase == "FLIGHT" or stock.walls.is_empty():
		return
	# Filter the requested direction once at the gateway. Both the regional
	# worker and the gateway verifier then integrate exactly the same axis.
	var ship_x := Map.ship(router.layout)
	var barriers := Rules.barriers(stock.projections(stock.walls, ship_x), ship_x)
	for r in router.routes.values():
		if r.wait != "" or r.axis == Vector2.ZERO:
			continue
		var pos: Vector2 = r.state.pos
		var axis: Vector2 = r.axis
		if Rules.blocked(barriers, space.integrate(pos, Vector2(axis.x, 0), router.layout)):
			axis.x = 0
		if Rules.blocked(barriers, space.integrate(pos, axis, router.layout)):
			axis.y = 0
		r.axis = axis
