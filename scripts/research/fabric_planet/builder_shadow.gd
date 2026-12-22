extends RefCounted
## Gateway-only. At most one private solve and one newer input, no job backlog.
const Model = preload("res://scripts/research/fabric_planet/builder_model.gd")
var generation := 0
var _report := Model.evaluate({})
var _next := {}
var _queued := false
var _thread := Thread.new()
var _running := 0


func changed(walls: Dictionary) -> void:
	generation += 1
	_report = {"status":"pending"}
	_next = {}
	_queued = false
	if walls.size() > Model.LIMIT:
		_report = Model.failure("LIMIT")
		return
	for id in walls:
		var plan = walls[id].get("plan")
		if not plan is Dictionary:
			_report = Model.failure("INVALID_PLAN")
			return
		_next[id] = plan.duplicate(true)
	_queued = true
	poll()


func poll() -> void:
	if _thread.is_started():
		if _thread.is_alive():
			return
		var result = _thread.wait_to_finish()
		if _running == generation:
			_report = result if result is Dictionary else Model.failure("WORKER")
	if _queued:
		_running = generation
		_queued = false
		if _thread.start(Model.evaluate.bind(_next)) != OK:
			_report = Model.failure("WORKER")
		_next = {}


func snapshot() -> Dictionary:
	poll()
	var copy := _report.duplicate(true)
	copy.generation = generation
	return copy


func close() -> void:
	if _thread.is_started():
		_thread.wait_to_finish()
