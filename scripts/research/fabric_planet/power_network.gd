extends "grid_assembly.gd"
## Ideal shared supply. All energy belongs to modules, never to a group id.
## Generator reserves are expressed in deliverable electrical joules.
const EPS := 1.0e-8
var stores := {}
var generators := {}
var enabled := {}
var priorities := {}
var rates := {}
var dispatches := 0
var deadline := INF
var work_j := {}
var motors := {}


func device(key: String,at: Vector3,size: Vector3,kg: float,stock: Stock,kind: String) -> int:
	var id := part(key,at,size,kg,stock)
	graph.parts[id].kind = kind
	enabled[id] = true
	return id


func storage(id: int,capacity_j: float,initial_j: float) -> void:
	stores[id] = {"capacity":capacity_j,"joules":clampf(initial_j,0.0,capacity_j)}


func generator(id: int,max_w: float,reserve_j: float) -> void:
	generators[id] = {"limit":max_w,"joules":reserve_j}


func load_device(id: int,demand_w: float,priority := 0) -> void:
	graph.parts[id].load = demand_w
	priorities[id] = priority
	work_j[id] = 0.0


func drive(id: int,demand_w: float,efficiency: float,angular_speed: float) -> void:
	# Steady loaded motor. The shaft works against a constant resisting torque.
	load_device(id,demand_w)
	motors[id] = {"efficiency":efficiency,"speed":angular_speed,
		"torque":demand_w*efficiency/angular_speed}


func shaft_w(id: int) -> float:
	return motors[id].speed*motors[id].torque if lit.has(id) else 0.0


func shaft_j(id: int) -> float:
	return work_j[id]*motors[id].efficiency


func switch_device(id: int) -> void:
	if enabled.has(id):
		enabled[id] = not enabled[id]
		groups[owner[id]].erase("plan")
		_power()


func _power() -> void:
	deadline = INF
	watts = 0.0
	lit.clear()
	rates.clear()
	# Keep the admission decision on each island until its own supply,
	# wiring or enabled devices change. A remote event may only move the
	# global wake-up time; it must not restart a shed load on this island.
	for g in groups.values():
		if not g.has("plan"):
			_dispatch(g)
		watts += g.draw
		lit.append_array(g.running)
		for id in g.plan:
			var rate: float = g.plan[id]
			rates[id] = rate
			var remaining: float = stores[id].capacity-reserve(id) if rate>0 else reserve(id)
			deadline = minf(deadline,remaining/absf(rate))


func _dispatch(g: Dictionary) -> void:
	dispatches += 1
	g.running = []
	g.plan = {}
	var available := 0.0
	var sources := []
	var charging := []
	var discharging := []
	for id in g.ids:
		if not enabled[id]:
			continue
		if generators.has(id) and generators[id].joules>EPS:
			available += generators[id].limit
			sources.append(id)
		if stores.has(id):
			if stores[id].joules<stores[id].capacity-EPS:
				charging.append(id)
			if stores[id].joules>EPS:
				discharging.append(id)
	g.online = available>0 or not discharging.is_empty()
	g.demand = 0.0
	g.draw = 0.0
	# Higher priority first, then stable part id. A battery can cover any deficit.
	g.loads.sort_custom(func(a,b):return priorities[a]>priorities[b] if priorities[a]!=priorities[b] else a<b)
	for id in g.loads:
		if not enabled[id]:
			continue
		var demand: float = graph.parts[id].load
		g.demand += demand
		if discharging or g.draw+demand<=available:
			g.running.append(id)
			g.draw += demand
	# Throttle generation when no store has headroom.
	g.generation = available if charging else minf(available,g.draw)
	g.balance = g.generation-g.draw
	for id in sources:
		var use: float = g.generation*generators[id].limit/available
		if use>0:
			g.plan[id] = -use
	var bank: Array = charging if g.balance>0 else discharging
	if not bank or g.balance==0:
		return
	var rate: float = g.balance/bank.size()
	for id in bank:
		g.plan[id] = rate


func supplied(id: int) -> bool:
	return owner.has(id) and groups[owner[id]].online


func reserve(id: int) -> float:
	return stores[id].joules if stores.has(id) else generators[id].joules


func preview(id: int,elapsed: float) -> float:
	return maxf(0.0,reserve(id)+rates.get(id,0.0)*minf(elapsed,deadline))


func consume(seconds: float) -> void:
	if not is_finite(seconds) or seconds<=0:
		return
	while seconds>0 and is_finite(deadline):
		var dt := deadline if seconds+1.0e-12>=deadline else seconds
		for id in rates:
			var s: Dictionary = stores[id] if stores.has(id) else generators[id]
			var next: float = s.joules+rates[id]*dt
			if dt==deadline and rates[id]>0 and next>=s.capacity-EPS:
				next = s.capacity
				groups[owner[id]].erase("plan")
			elif dt==deadline and rates[id]<0 and next<=EPS:
				next = 0.0
				groups[owner[id]].erase("plan")
			s.joules = next
		for id in lit:
			work_j[id] += graph.parts[id].load*dt
		seconds -= dt
		deadline -= dt
		if deadline<=0:
			_power()


func split() -> Dictionary:
	return cut(ids.foot,Vector3.ZERO,Vector3.RIGHT,500)


func bench() -> void:
	var roots := []
	for side: int in [-1,1]:
		var left := side<0
		var x := side*2.0
		var root := device("foot" if left else "sled",Vector3(x,0.18,0),Vector3(4.0,0.36,1.2),42.0,Stock.STEEL,"base")
		roots.append(root)
		var cell := device("cell_a" if left else "cell_b",Vector3(side*0.67,0.76,0.06),Vector3(0.95,0.8,0.86),6.0,Stock.ALLOY,"battery")
		storage(cell,1200,600)
		join_parts(root,cell,Stock.STEEL,0.042)
		var unit := device("gen" if left else "motor",Vector3(side*2.55,1.10,0.04),Vector3(1.85,1.48,0.90),14.0,Stock.ALLOY,"generator" if left else "motor")
		if left:
			generator(unit,80,7200)
		else:
			drive(unit,40,0.8,5.0)
		join_parts(root,unit,Stock.STEEL,0.055)
		for i in 2:
			var index := i+1 if left else i+3
			var pole_x := x+(-1.48 if i==0 else 1.48)
			var pole := device("pole"+str(index),Vector3(pole_x,1.70,-0.48),Vector3(0.14,2.68,0.18),1.3,Stock.STEEL,"pole")
			var lamp_id := device("lamp"+str(index),Vector3(pole_x,3.25,-0.39),Vector3(0.92,0.42,0.47),0.7,Stock.GLASS,"lamp")
			load_device(lamp_id,5,10)
			join_parts(root,pole,Stock.STEEL,0.027)
			join_parts(pole,lamp_id,Stock.GLASS,0.018)
	join_parts(roots[0],roots[1],Stock.STEEL,0.090)
	compile()
