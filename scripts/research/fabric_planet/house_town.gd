extends Node3D
## One World3D, a shared immutable blueprint, a common ground and an active
## set. No per-house script callback is registered on sleeping structures.
const House = preload("res://scripts/research/fabric_planet/house.gd")
const EDGE := 10
const COUNT := EDGE*EDGE
const SPACING := 12.0
const WAVE_LIMIT := 16
var plan := House.Plan.new()
var homes: Array[House] = []
var active := []
var peak := 0
var ticks := 0
var visits := 0
var queued := 0
var per_tick := 0
var released := 0
var failed := false


func setup() -> void:
	for i in COUNT:
		var h := House.new()
		h.position = Vector3((i%EDGE-4.5)*SPACING,0,(floori(i/10.0)-4.5)*SPACING)
		add_child(h)
		h.setup(plan,false)
		homes.append(h)
	homes[0].add_ground(512.0)


func busy() -> bool:
	return not active.is_empty() or queued>0


func reset() -> void:
	if busy():
		return
	for h in homes:
		if h.shots:
			h.reset()
	peak = 0
	released = 0
	ticks = 0
	visits = 0


func shoot(i: int, target: int) -> bool:
	if i<0 or i>=homes.size() or i in active:
		return false
	if not homes[i].fire(Vector3(-1.2,1.18,4.9),target,2):
		return false
	active.append(i)
	return true


func volley(n: int, batch := 0) -> bool:
	if busy() or n<1 or n>COUNT or batch<0:
		return false
	reset()
	if batch>0:
		queued = n
		per_tick = batch
		return true
	for i in n:
		if not shoot(COUNT-1-i,plan.cells[Vector3i(0,5,2)]):
			return false
	return true


func tick() -> void:
	if queued>0 and active.size()<WAVE_LIMIT:
		for j in mini(mini(per_tick,queued),WAVE_LIMIT-active.size()):
			queued -= 1
			if not shoot(queued,plan.cells[Vector3i(0,5,2)]):
				failed = true
	if active.is_empty():
		return
	ticks += 1
	var live := 0
	for j in range(active.size()-1,-1,-1):
		var h := homes[active[j]]
		visits += 1
		var before := h.bodies
		h.tick()
		released += h.bodies-before
		live += h.moving.size()
		if not h.balanced():
			failed = true
		if h.phase==House.SLEEP:
			active.remove_at(j)
	peak = maxi(peak,live)
