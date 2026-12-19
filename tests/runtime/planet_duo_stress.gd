extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

# Exercise the same five processes, changing only client input and two
# explicitly opted-in worker scheduling delays. Never edit player state.
var probe := OS.get_cmdline_user_args().has("probe")
var stop_seq := -1
var done := false
var held := {}
var due := 0
var injected := {}
var peer_seq := 0
var max_frame_ms := 0
var last_frame := 0
var max_step := 0.0
var seam_step := 0.0
var seam_frame_ms := 0
var last_shown := {}
var pending_visual := {}
var step_start := {}


func _input_tick() -> void:
	var axis := Vector2.ZERO
	if seen.size() == 2:
		var s: Dictionary = seen[role]
		if s.epoch <= 12:
			# Reverse on the first snapshot after each handoff, with a
			# tangential component to catch accidental Z resets.
			axis = Vector2(1.0 if s.owner == "A" else -1.0, 0.35 if role == "P1" else -0.35).normalized()
		elif not probe and s.epoch <= 16:
			# Both run east through X=100, reverse beyond it, return
			# through X=0. P2 then crosses X=0 once more.
			if role == "P1":
				axis.x = 1.0 if s.epoch <= 14 else -1.0
			else:
				axis.x = 1.0 if s.epoch in [13, 16] else -1.0
		elif stop_seq == -1:
			stop_seq = s.seq
		elif not done and s.seq >= stop_seq + 45:
			print("FINISH ", role, " ", s.epoch, " ", s.seq, " ", s.pos)
			print("PRESENT ", max_frame_ms, " ", max_step, " ", seam_frame_ms, " ", seam_step)
			done = true
	send_to("gateway", {"axis": axis})


func _worker(m: Dictionary) -> void:
	if probe and m.p == "P1" and not injected.has(m.epoch):
		var delay := false
		if m.epoch == 3 and m.op == "step":
			var pos: Vector2 = slots.P1.state.pos
			delay = zone(pos + m.axis * SPEED * STEP) != role
		if m.epoch == 5 and m.op == "warm":
			delay = true
		if delay:
			injected[m.epoch] = true
			held = m
			due = Time.get_ticks_msec() + 240
			print("DELAY ", m.op, " ", m.epoch)
			return
	super._worker(m)


func _process(delta: float) -> bool:
	var now := Time.get_ticks_msec()
	if not held.is_empty() and now >= due:
		_worker(held)
		held = {}
	var result := super._process(delta)
	if view != null and seen.size() == 2:
		var frame_ms := now - last_frame if last_frame > 0 else 0
		max_frame_ms = maxi(max_frame_ms, frame_ms)
		last_frame = now
		for p in PLAYERS:
			var pos: Vector2 = view.shown[p]
			if pending_visual.has(p) and zone(pos) == seen[p].owner:
				print("VISUAL ", p, " ", seen[p].epoch, " ", now - pending_visual[p])
				pending_visual.erase(p)
			var prev: Vector2 = last_shown.get(p, pos)
			var distance := pos.distance_to(prev)
			max_step = maxf(max_step, distance)
			if zone(prev) != zone(pos) or minf(absf(pos.x), absf(pos.x - 100.0)) <= 0.5:
				seam_step = maxf(seam_step, distance)
				seam_frame_ms = maxi(seam_frame_ms, frame_ms)
			last_shown[p] = pos
	return result


func _request(p: String, dest: String, op: String, body: Dictionary) -> void:
	if op == "step":
		step_start[p] = Time.get_ticks_msec()
	super._request(p, dest, op, body)


func _gateway(sender: int, m: Dictionary) -> void:
	if m.get("event") == "step" and zone(m.state.pos) != routes[m.p].owner:
		print("STEP_MS ", m.p, " ", m.epoch + 1, " ", last_packet - step_start[m.p])
	super._gateway(sender, m)


func _snapshot(states: Dictionary) -> void:
	if view != null and seen.size() == 2:
		for p in PLAYERS:
			if states[p].epoch != seen[p].epoch:
				if pending_visual.has(p):
					print("MISSED_VISUAL ", p, " ", seen[p].epoch)
				pending_visual[p] = last_packet
	if probe and seen.size() == 2 and states.P1.epoch != seen.P1.epoch:
		print("PEER_PROGRESS ", states.P1.epoch, " ", states.P2.seq - peer_seq)
	if seen.size() == 2 and states.P1.seq != seen.P1.seq:
		peer_seq = states.P2.seq
	super._snapshot(states)
