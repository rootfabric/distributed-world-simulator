extends RefCounted
## One finite source and identical LEDs with individual ballast resistors.
## The switch selects an already compiled operating point.
const Law = preload("res://scripts/research/fabric_bake0/fabric_physics_r2_material_law_v1.gd")
const Graph = preload("res://scripts/research/fabric_bake0/fabric_composition_r3_general_graph_v1.gd")
const CAPACITY_J := 1800.0
const LED_DROP := 3.0
const LEDS := ["led1","led2","led3","led4"]
const WIRES := ["lower","upper","return"]
const OFF := {"watts":0.0,"amps":0.0,"heat":0.0,"branches":{}}
var parts := {}
var energy := CAPACITY_J
var closed := true
var compiled := OFF
var builds := 0
var solves := 0
var last_us := 0
var kg := 0.0
var error := ""


func _part(id: String,kind: String,at: Vector3,size: Vector3,mass: float) -> void:
	parts[id] = {"kind":kind,"at":at,"size":size,"kg":mass,"intact":true}


func _edge(id: String,a: String,b: String,ohms: float) -> void:
	parts[id].edge = {"element_id":id,"node_a":a,"node_b":b,"resistance_ohm":ohms,"active":true}


func _wire(id: String,a: String,b: String,x: float,y0: float,y1: float,rho: float,area: float) -> void:
	var length := y1-y0
	_part(id,"wire",Vector3(x,(y0+y1)*0.5,0.19),Vector3(0.052,length,0.052),length*0.035)
	_edge(id,a,b,rho*length/area)


func _init(area_m2 := 0.35e-6) -> void:
	var law := Law.resolve("material/copper",Law.DOMAIN_ELECTRICAL_RESISTIVE)
	var rho: float = law.details.law.parameters.resistivity_ohm_m
	_part("base","frame",Vector3(0,0.09,0),Vector3(1.05,0.18,0.86),12.0)
	_part("post","frame",Vector3(0,1.82,0),Vector3(0.38,3.28,0.30),9.0)
	_part("head","frame",Vector3(0,3.69,0),Vector3(2.05,0.52,0.38),2.0)
	_part("battery","source",Vector3(0,0.49,0.27),Vector3(0.85,0.62,0.41),3.4)
	parts.battery.volts = 6.0
	_part("switch","contact",Vector3(0,1.96,0.25),Vector3(0.31,0.42,0.20),0.12)
	_edge("switch","in","out",0.035)
	_wire("lower","plus","in",-0.095,0.80,1.75,rho,area_m2)
	_wire("upper","out","bus",-0.095,2.17,3.43,rho,area_m2)
	_wire("return","common","minus",0.15,0.80,3.43,rho,area_m2)
	for i in LEDS.size():
		_part(LEDS[i],"led",Vector3((i-1.5)*0.47,3.69,0.27),Vector3(0.37,0.37,0.17),0.08)
		_edge(LEDS[i],"bus","common",12.0)
	_compile()


func _compile() -> void:
	var start := Time.get_ticks_usec()
	builds += 1
	kg = 0.0
	error = ""
	compiled = OFF
	var edges := []
	var links := {}
	for p in parts.values():
		if not p.intact:
			continue
		kg += p.kg
		if p.has("edge"):
			edges.append(p.edge)
			for id in [p.edge.node_a,p.edge.node_b]:
				if not links.has(id):
					links[id] = []
				links[id].append(p.edge)
	# Only a connected component spanning both source terminals can draw
	# power. Ignore isolated fragments instead of grounding floating nodes.
	if parts.battery.intact:
		var nodes := {}
		var stack := ["plus"]
		while stack:
			var node: String = stack.pop_back()
			if nodes.has(node):
				continue
			nodes[node] = {"node_id":node}
			for edge in links.get(node,[]):
				stack.append(edge.node_b if node==edge.node_a else edge.node_a)
		if nodes.has("minus"):
			var live := edges.filter(func(edge): return nodes.has(edge.node_a))
			_solve(nodes.values(),live)
	last_us = Time.get_ticks_usec()-start


func _solve(nodes: Array,edges: Array) -> void:
	# The same forward drop occurs once on every parallel path. Shift the
	# negative boundary by that drop and use R3 for the resistive remainder.
	var volts: float = parts.battery.volts
	if volts<=LED_DROP:
		return
	solves += 1
	var result := Graph.solve_resistive({"nodes":nodes,"elements":edges},{"plus":volts,"minus":LED_DROP})
	if not result.success:
		error = str(result)
		push_error(error)
		return
	var current: float = result.details.port_currents_a.plus
	var branches := {}
	for id in LEDS:
		if parts[id].intact:
			branches[id] = result.details.edge_currents_a[id]
	compiled = {"watts":volts*current,"amps":current,"heat":result.details.joule_power_w,"branches":branches}


func output() -> Dictionary:
	return compiled if closed and energy>0.0 else OFF


func toggle() -> bool:
	if not parts.switch.intact:
		return false
	closed = not closed
	return true


func set_intact(id: String,value: bool) -> bool:
	if not parts.has(id) or parts[id].kind=="frame" or parts[id].intact==value:
		return false
	parts[id].intact = value
	_compile()
	return true


func advance(seconds: float) -> bool:
	if not is_finite(seconds) or seconds<=0 or output().watts<=0:
		return false
	energy = maxf(0.0,energy-compiled.watts*seconds)
	return energy==0.0
