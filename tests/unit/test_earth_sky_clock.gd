extends SceneTree

const SkyClock = preload("res://scripts/world/earth/earth_sky_clock.gd")
var failures := 0


func check(ok: bool, description: String) -> void:
	if not ok:
		failures += 1
		printerr("FAILED ", description)


func request(serial: int, op: String, value: int) -> Dictionary:
	return {"serial": serial, "op": op, "value": value,
		"proof": SkyClock.proof("a", "session", serial, op, value)}


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_PROBE_KEY", "1".repeat(64))
	OS.set_environment("DWS_EARTH_DAY_CYCLE", "1")
	var clock := SkyClock.new()
	var freeze := request(1, "speed", 0)
	check(not clock.apply_request("b", "session", freeze, 60), "only operator")
	check(not clock.apply_request("a", "other", freeze, 60), "session binding")
	check(clock.apply_request("a", "session", freeze, 60), "freeze")
	check(SkyClock.elapsed(clock.anchor, 120) == 600.0, "freeze at current instant")
	check(not clock.apply_request("a", "session", freeze, 121), "stale edit")
	check(clock.apply_request("a", "session", request(2, "time", -3600000), 150), "before epoch")
	check(SkyClock.elapsed(clock.anchor, 180) == -3600.0, "set while frozen")
	check(clock.apply_request("a", "session", request(3, "speed", 60500), 180), "resume")
	check(SkyClock.elapsed(clock.anchor, 240) == -3539.5, "fractional rate")
	check(clock.apply_request("a", "session", request(4, "speed", 1000), 240), "normal")
	check(SkyClock.elapsed(clock.anchor, 300) == -3538.5, "no jump on rate change")
	check(not clock.apply_request("a", "session", request(5, "speed", 18000001), 301), "rate limit")
	print("Earth sky clock failures=", failures)
	quit(1 if failures else 0)
