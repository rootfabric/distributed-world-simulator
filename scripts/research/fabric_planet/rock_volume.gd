extends RefCounted
## Convex fracture cells in stone coordinates. Faces point outwards.
## A cell is a material record, never an individual physics node.
const Slab = preload("mono_slab.gd")
const RHO: float = Slab.RHO[1]
const EPS := 0.000001
const SCALE := 0.52
const CENTER := Vector3(0,1.10,0)
var cells := []
var original := 0.0
var volume := 0.0
var controls := []
var broken := {}
var scars := {}
var hits := 0


func _ring(points: Array, normal: Vector3) -> PackedVector3Array:
	var center := Vector3.ZERO
	for v in points:
		center += v
	center /= points.size()
	var u := Vector3(points[0]-center).normalized()
	var v := normal.cross(u)
	var ordered := []
	for point in points:
		var delta: Vector3 = point-center
		ordered.append([atan2(delta.dot(v),delta.dot(u)),point])
	ordered.sort_custom(func(a,b): return a[0]<b[0])
	var ring := PackedVector3Array()
	for pair in ordered:
		ring.append(pair[1])
	return ring


func _cut(faces: Array, plane: Plane, other: int) -> void:
	# Retain the negative half space. A new cap is the common fracture face.
	var rim := []
	for i in range(faces.size()-1,-1,-1):
		var face: Dictionary = faces[i]
		var poly: PackedVector3Array = face.poly
		var negative := false
		var positive := false
		for p in poly:
			if plane.distance_to(p)>EPS:
				positive = true
			else:
				negative = true
		if not positive:
			continue
		if not negative:
			faces.remove_at(i)
			continue
		var result := PackedVector3Array()
		var prev := poly[-1]
		var da := plane.distance_to(prev)
		for p in poly:
			var db := plane.distance_to(p)
			if (da>EPS)!=(db>EPS):
				var cross := prev.lerp(p,clampf(da/(da-db),0.0,1.0))
				var seen := false
				for q in rim:
					if cross.distance_squared_to(q)<EPS*EPS:
						seen = true
						break
				if not seen:
					rim.append(cross)
				result.append(cross)
			if db<=EPS:
				result.append(p)
			prev = p
			da = db
		face.poly = result
	if rim.size()>=3:
		faces.append({"poly":_ring(rim,plane.normal),"other":other,"normal":plane.normal})


func _hull() -> Array:
	var faces := []
	for n in [Vector3.LEFT,Vector3.RIGHT,Vector3.UP,Vector3.DOWN,Vector3.FORWARD,Vector3.BACK]:
		var u := Vector3.RIGHT if n.y!=0 else Vector3.UP
		var v: Vector3 = n.cross(u)
		var c: Vector3 = n*4.0
		faces.append({"poly":_ring([c+u*4+v*4,c-u*4+v*4,c-u*4-v*4,c+u*4-v*4],n),
			"normal":n,"other":-1})
	_cut(faces,Plane(Vector3.DOWN,0.0),-1)
	# Irregular prism with a weathered shoulder and an oblique crest.
	for tier in [[9,0.06,0.0],[8,0.92,0.28],[6,-0.86,0.1],[4,3.4,0.4]]:
		for j in tier[0]:
			var angle: float = TAU*j/tier[0]+tier[2]
			var n := Vector3(cos(angle),tier[1]+sin(j*17.1)*0.14,sin(angle)).normalized()
			var d := (n*Vector3(1.97,1.39,1.55)).length()*(0.97+0.056*sin(11.7*angle))
			var plane := Plane(n,d+n.dot(CENTER))
			controls.append(Plane(n,plane.d*SCALE))
			_cut(faces,plane,-1)
	for face in faces:
		var vertices: PackedVector3Array = face.poly
		for i in vertices.size():
			vertices[i] *= SCALE
		face.poly = vertices
	return faces


static func measure(faces: Array, origin: Vector3) -> Dictionary:
	var total := 0.0
	var moment := Vector3.ZERO
	for f in faces:
		var poly: PackedVector3Array = f.poly
		var a := poly[0]-origin
		for i in range(1,poly.size()-1):
			var b := poly[i]-origin
			var c := poly[i+1]-origin
			var part := a.dot(b.cross(c))/6.0
			total += part
			moment += (a+b+c)*(part*0.25)
	return {"volume":total,"center":origin+moment/total}


func bake() -> void:
	var hull := _hull()
	var rng := RandomNumberGenerator.new()
	rng.seed = 38177
	var sites := []
	for y in 7:
		for z in range(-4,5):
			for x in range(-5,6):
				var jitter := Vector3(rng.randf(),rng.randf(),rng.randf())-Vector3.ONE*0.5
				var site := (Vector3(x,y+0.5,z)+jitter*0.78)*0.38*SCALE
				var inside := true
				for plane in controls:
					if plane.distance_to(site)>-0.02*SCALE:
						inside = false
						break
				if inside:
					sites.append(site)
	_partition(hull,sites)


func _partition(hull: Array,sites: Array) -> void:
	for id in sites.size():
		var site: Vector3 = sites[id]
		var distances := []
		for j in sites.size():
			if j!=id:
				distances.append([site.distance_squared_to(sites[j]),j])
		distances.sort_custom(func(a,b):return a[0]<b[0])
		var faces := hull.duplicate(true)
		var reach := INF
		for k in distances.size():
			if k==14 or k==32 or k==64:
				reach = 0.0
				for f in faces:
					for p in f.poly:
						reach = maxf(reach,site.distance_squared_to(p)*4.0)
			if distances[k][0]>reach+EPS:
				break
			var j: int = distances[k][1]
			var n: Vector3 = site.direction_to(sites[j])
			_cut(faces,Plane(n,n.dot((site+sites[j])*0.5)),j)
		var rec := measure(faces,site)
		rec.faces = faces
		rec.anchor = false
		rec.links = []
		rec.limit = 0.0
		for f in faces:
			if f.other>=0:
				rec.links.append(f.other)
			elif f.normal==Vector3.DOWN:
				rec.anchor = true
		# Smaller inclusions and natural bedding planes yield more easily.
		rec.limit = 530.0*pow(rec.volume/(0.055*pow(SCALE,3)),0.66)*(1+0.19*sin(rec.center.dot(Vector3(3,8,-1))/SCALE))
		cells.append(rec)
		original += rec.volume
	volume = original


func reset() -> void:
	scars.clear()
	broken.clear()
	volume = original
	hits = 0


func _floating() -> Array:
	var todo := {}
	var queue := []
	for i in cells.size():
		if broken.has(i):
			continue
		if cells[i].anchor:
			queue.append(i)
		else:
			todo[i] = true
	while queue:
		for other in cells[queue.pop_back()].links:
			if todo.erase(other):
				queue.append(other)
	var groups := []
	while todo:
		var first: int = todo.keys()[0]
		todo.erase(first)
		queue.append(first)
		var group := []
		while queue:
			var id: int = queue.pop_back()
			group.append(id)
			for other in cells[id].links:
				if todo.erase(other):
					queue.append(other)
		groups.append(group)
	return groups


func expose(id: int) -> bool:
	for face in cells[id].faces:
		if face.other<0 or broken.has(face.other):
			return true
	return false


func strike(id: int, point: Vector3, normal: Vector3, joules: float) -> Array:
	if joules<=0 or id<0 or id>=cells.size() or broken.has(id) or not expose(id):
		return []
	hits += 1
	var groups := []
	var visited := {}
	var queue := [id]
	var remaining := joules
	while queue and remaining>0:
		var j: int = queue.pop_front()
		if visited.has(j) or broken.has(j):
			continue
		visited[j] = true
		var cell: Dictionary = cells[j]
		var need: float = cell.limit-scars.get(j,0.0)
		if remaining<need:
			scars[j] = cell.limit-need+remaining
			break
		remaining -= need
		scars.erase(j)
		broken[j] = true
		groups.append([j])
		var candidates := []
		for k in cell.links:
			if not broken.has(k) and not visited.has(k):
				var offset: Vector3 = cells[k].center-point
				candidates.append([offset.length()+0.8*absf(normal.dot(offset)),k])
		candidates.sort_custom(func(a,b):return a[0]<b[0])
		for pair in candidates:
			queue.append(pair[1])
	if groups:
		groups.append_array(_floating())
		for group in groups:
			for j in group:
				scars.erase(j)
				broken[j] = true
				volume -= cells[j].volume
		volume = maxf(0.0,volume)
	return groups
