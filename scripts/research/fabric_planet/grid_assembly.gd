extends RefCounted
## Mechanical connectivity is the power bus. A lamp has one energy store.
const Graph = preload("fracture_graph.gd")
const StockLaw = preload("crash_material.gd")
const CAPACITY := 1800.0
const LED_W := 1.375
const NAMES := ["Сталь","Дерево","Стекло","Сплав","Бетон"]
enum Stock { STEEL, WOOD, GLASS, ALLOY, CONCRETE }
var graph := Graph.new()
var ids := {}
var groups := {}
var owner := {}
var source := -1
var contact := -1
var closed := true
var energy := CAPACITY
var watts := 0.0
var lit := []
var builds := 0
var last_us := 0


func part(key: String,at: Vector3,size: Vector3,kg: float,stock: Stock,load_w := 0.0,switched := false) -> int:
	var id := graph.add_part(at,kg)
	ids[key] = id
	graph.parts[id].merge({"key":key,"size":size,"stock":stock,"load":load_w,"switched":switched})
	return id


func join_parts(a: int,b: int,stock: Stock,section: float) -> void:
	var pa: Vector3 = graph.parts[a].center
	var pb: Vector3 = graph.parts[b].center
	# Interface work is calibrated for gameplay. Preserve the relative tear
	# strength of FABRIC materials, scaled by effective load-bearing section.
	var law: Dictionary = Graph.MATERIALS[3]
	if stock!=Stock.CONCRETE:
		var kind: int = [StockLaw.Kind.FRAME,StockLaw.Kind.TIMBER,StockLaw.Kind.GLAZING,StockLaw.Kind.ALLOY][stock]
		var strength: float = StockLaw.profile(kind).tear*10.0
		law = {"opening":strength,"shear":strength*1.25,"grain":0.0}
	graph.connect_parts(a,b,(pa+pb)*0.5,pb-pa,section,law)


func lamp(wood := false) -> void:
	var base := part("foot",Vector3(0,0.10,0),Vector3(1.28,0.20,0.86),14,Stock.CONCRETE)
	var rail := part("rail",Vector3(0,0.28,0),Vector3(0.94,0.16,0.42),1.8,Stock.STEEL)
	join_parts(base,rail,Stock.CONCRETE,0.09)
	source = part("battery",Vector3(0,0.595,0.335),Vector3(0.84,0.61,0.32),3.4,Stock.ALLOY)
	join_parts(rail,source,Stock.ALLOY,0.03)
	var stock := Stock.WOOD if wood else Stock.STEEL
	var roots := []
	for prefix in ["left","right"]:
		var prev := rail
		for i in 8:
			var x := -0.235 if prefix=="left" else 0.235
			var id := part(prefix+str(i),Vector3(x,0.55+0.38*i,0),Vector3(0.23,0.38,0.29),0.32 if wood else 0.56,stock)
			join_parts(prev,id,stock,0.026)
			prev = id
		roots.append(prev)
	contact = part("switch",Vector3(-0.235,2.07,0.25),Vector3(0.31,0.37,0.21),0.12,Stock.ALLOY)
	join_parts(ids.left4,contact,Stock.ALLOY,0.012)
	for i in 4:
		var x := (i-1.5)*0.47
		var head := part("head"+str(i),Vector3(x,3.66,0),Vector3(0.47,0.52,0.38),0.5,Stock.ALLOY)
		if i>0:
			join_parts(ids["head"+str(i-1)],head,Stock.ALLOY,0.038)
		if i==1 or i==2:
			join_parts(roots[i-1],head,stock,0.026)
		var led := part("led"+str(i+1),Vector3(x,3.66,0.28),Vector3(0.37,0.37,0.18),0.08,Stock.GLASS,LED_W,true)
		join_parts(head,led,Stock.GLASS,0.008)
	compile()


func compile() -> void:
	groups.clear()
	owner.clear()
	_install(graph.components(ids.values()))
	_power()


func _install(components: Array) -> void:
	for component in components:
		var uid: int = component.min()
		var kg := 0.0
		var moment := Vector3.ZERO
		var loads := []
		for id in component:
			var p: Dictionary = graph.parts[id]
			owner[id] = uid
			kg += p.kg
			moment += p.center*p.kg
			if p.load>0:
				loads.append(id)
		groups[uid] = {"ids":component,"kg":kg,"center":moment/kg,"loads":loads,"anchored":component.has(ids.get("foot",-1))}
	builds += 1


func supplied(id: int) -> bool:
	return energy>0 and owner.has(source) and owner.get(id,-1)==owner[source]


func _power() -> void:
	watts = 0.0
	lit.clear()
	if not supplied(source):
		return
	for id in groups[owner[source]].loads:
		var p: Dictionary = graph.parts[id]
		if not p.switched or (closed and supplied(contact)):
			lit.append(id)
			watts += p.load


func toggle() -> bool:
	if not supplied(contact):
		return false
	closed = not closed
	_power()
	return true


func consume(seconds: float) -> void:
	if seconds>0 and is_finite(seconds) and watts>0:
		energy = maxf(0,energy-seconds*watts)
		if energy==0:
			_power()


func strike(id: int,work: float) -> Dictionary:
	if not owner.has(id) or not is_finite(work) or work<=0:
		return {}
	var uid: int = owner[id]
	var p: Dictionary = graph.parts[id]
	var start := Time.get_ticks_usec()
	var hit := graph.load_front(groups[uid].ids,p.center,Vector3.FORWARD,work,id)
	return _partition(uid,hit,start)


func cut(id: int,point: Vector3,normal: Vector3,work: float) -> Dictionary:
	if not owner.has(id) or not point.is_finite() or not normal.is_finite() or not is_finite(work):
		return {}
	var start := Time.get_ticks_usec()
	var uid: int = owner[id]
	var hit := graph.load_front(groups[uid].ids,point,normal,work)
	return _partition(uid,hit,start)


func _partition(uid: int,hit: Dictionary,start: int) -> Dictionary:
	if not hit:
		return {}
	if hit.groups.size()>1:
		groups.erase(uid)
		_install(hit.groups)
		_power()
	last_us = Time.get_ticks_usec()-start
	return hit


func restore() -> void:
	for e in graph.bonds:
		e.damage = 0.0
	graph.broken = 0
	compile()
