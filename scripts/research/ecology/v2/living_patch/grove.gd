extends RefCounted
const Arch = preload("architecture.gd")
const NAMES := ["Высокое дерево","Раскидистое дерево","Куст","Стелющийся куст","Луговая трава","Дернина","Розетка","Сухолюбивая трава"]
# rise, fork, turn, buds, wake, blade, width, root, pitch, ripe, span, split
const TYPES := [
	[380,42,137,3,2,240,85,220,32,34,192,1],
	[305,74,123,3,2,280,95,210,48,30,168,1],
	[220,42,115,3,1,190,72,185,51,15,84,1],
	[90,79,147,4,1,216,65,155,66,12,72,0],
	[145,24,140,3,1,310,24,135,34,6,22,0],
	[80,49,117,4,1,250,33,150,60,8,44,0],
	[55,80,137,3,1,274,100,110,65,7,32,0],
	[110,30,100,2,1,330,16,205,23,6,28,0]
]

static func genes(h: int) -> Dictionary:
	var g := {"version":2,"habit":h}
	var i := 0
	for k in Arch.LIMITS:
		g[k] = TYPES[h][i]
		i += 1
	return g

static func layer(g: Dictionary) -> int:
	return maxi(0,2-g.habit/2)

static func mutate(g: Dictionary, draw: int, mode: String) -> Dictionary:
	if mode=="off" or draw%5:
		return g
	var child := g.duplicate()
	var loci := ["fork","turn","width","blade","rise","pitch","root"]
	if mode=="structural" and draw%3==0:
		loci = ["buds","wake","split"]
	var key: String = loci[(draw/11)%loci.size()]
	var bounds: Array = Arch.LIMITS[key]
	child[key] = clampi(g[key]+(1 if draw%2 else -1)*maxi(1,(bounds[1]-bounds[0])/10),bounds[0],bounds[1])
	if layer(child)>0 and child.buds==4 and child.split==1:
		return g
	return child

static func compile(g: Dictionary) -> Array:
	var body := [Arch.Body.root()]
	var stages := [Arch.measure(body,0)]
	var tier := layer(g)
	var stems := [0,0,0,0]
	var roots := [0,0,0,0]
	var trunk := 0
	for age in range(1,6):
		var phi := deg_to_rad(g.turn*age)
		for j in 4:
			var angle := j*PI/2 + 0.17*sin(age+j)
			var d := Arch.axis(Vector3.DOWN,angle,g.pitch)
			roots[j] = Arch.extend(body,roots[j],"absorber",d*g.root*[0.52,1.4,3.5][tier],3)
			Arch.extend(body,roots[j],"absorber",Arch.axis(d,phi,39)*g.root,1)
		if tier==2:
			trunk = Arch.extend(body,trunk,"support",Arch.axis(Vector3.UP,phi,7)*g.rise*5,32-age*4)
		for j in g.buds:
			var angle: float = phi + TAU*j/g.buds
			if tier==0:
				for k in 3:
					var shoot := Arch.axis(Vector3.UP,angle+0.34*k,g.fork*(0.6+0.08*age))
					var length: float = (g.blade+g.rise*2)*(0.55+0.09*age)
					Arch.extend(body,0,"collector",shoot*length,1,int(length*g.width*0.65))
				if age==5:
					Arch.extend(body,0,"reproductive",Arch.axis(Vector3.UP,angle,16)*g.rise*5,1)
				continue
			if tier==2 and age<g.wake:
				Arch.leaves(body,trunk,Vector3.UP,g,angle)
				continue
			if tier==1:
				angle = TAU*j/g.buds+0.19*sin(age+j)
			var d := Arch.axis(Vector3.UP,angle,g.fork)
			var parent: int = trunk if tier==2 else stems[j]
			var arm := Arch.extend(body,parent,"support",d*g.rise*(5.5 if tier==2 else 2.2),10 if tier==2 else 5)
			stems[j] = arm
			for k in 2+g.split:
				var twig := (Arch.axis(d,phi+k*2.1,55)+Vector3.UP*0.4).normalized()
				var tip := Arch.extend(body,arm,"support",twig*g.blade*(3.8 if tier==2 else 1.25),3)
				for n in 3:
					var leaf := Arch.axis(twig,angle+n*2.1,51)
					var scale := 3.4 if tier==2 else 1.4
					Arch.extend(body,tip,"collector",leaf*g.blade*scale,1,int(g.width*g.blade*scale*scale*0.66))
			if age==5:
				Arch.extend(body,arm,"reproductive",d*120,1)
		var m := Arch.measure(body,age)
		m.cost = age*[6,10,14][tier]+m.area/4000000
		stages.append(m)
	if Arch.Body.validate(body)!="":
		return []
	return stages

static func position(p: Dictionary) -> Vector3:
	if p.has("site"):
		return Vector3(p.site.x%4000-2000,0,p.site.y%4000-2000)/4000.0
	return [Vector3(0.21,0,0.23),Vector3(-0.23,0,0.1),Vector3(0,0,-0.18)][layer(p.g)]

static func infiltrate(c: Dictionary) -> void:
	var upper: Dictionary = c.stocks
	for lower in c.layers:
		var amount := mini(maxi(0,upper.water_mg-30)/2,128-lower.water_mg)
		upper.water_mg -= amount
		lower.water_mg += amount
		var food: int = (upper.nutrient_mg-lower.nutrient_mg)/4
		upper.nutrient_mg -= food
		lower.nutrient_mg += food
		upper = lower

# Exchange dissolved minerals between neighboring surface cells in disjoint pairs.
static func exchange(s: Dictionary) -> void:
	var side: int = s.opts.get("side",8)
	var stride := 1 if s.tick%2 else side
	for i in side*side:
		var axis := i%side if stride==1 else i/side
		if axis==side-1 or axis%2!=(s.tick/2)%2:
			continue
		var a: Dictionary = s.cells[i].stocks
		var b: Dictionary = s.cells[i+stride].stocks
		var transfer: int = (a.nutrient_mg-b.nutrient_mg)/8
		a.nutrient_mg -= transfer
		b.nutrient_mg += transfer

# Nearby established individuals with the same habit overlap in resource use.
static func pressure(plants: Array,side := 8) -> PackedInt32Array:
	var counts := PackedInt32Array()
	counts.resize(8*side*side)
	for p in plants:
		for z in range(maxi(0,p.cell/side-2),mini(side,p.cell/side+3)):
			for x in range(maxi(0,p.cell%side-2),mini(side,p.cell%side+3)):
				counts[p.g.habit*side*side+z*side+x]+=1
	return counts
