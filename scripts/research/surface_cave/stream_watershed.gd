extends RefCounted
## A finite upstream catchment on Earth, independent of tile address, LOD
## and camera. Each stream worker owns its own bounded, disposable caches.
const SIDE := 45056
const STEP := PI*.5/SIDE
const R := 6371000.0
const REACH := 12
const OFFSETS := [Vector3i(0,-1,0),Vector3i(0,1,0),Vector3i(0,0,-1),Vector3i(0,0,1),
	Vector3i(0,-1,-1),Vector3i(0,-1,1),Vector3i(0,1,-1),Vector3i(0,1,1)]
var rules
var noise := FastNoiseLite.new()
var nodes := {}
var outlets := {}
var runoff := {}
var streams := {}


func _init(source, number: int) -> void:
	rules = source
	noise.seed = number
	noise.frequency = 1.0
	noise.fractal_octaves = 2


static func terrain(sample: Dictionary) -> Vector2:
	# A continuum of lowland, dissected upland and steep mountain terrain.
	var relief := clampf(sample.mountain_mask+.09*(1.0-sample.plains_mask)+.08*sample.rockiness,0,1)
	return Vector2(smoothstep(.035,.185,relief),smoothstep(.22,.53,relief))


static func name_of(sample: Dictionary) -> String:
	if sample.water_kind!=0: return "Вода"
	var t := terrain(sample)
	if t.y>.55: return "Горы"
	if t.x>.55: return "Сопки"
	return "Равнина"


func _hills(d: Vector3, site: Dictionary, t: Vector2) -> float:
	var p := d*R
	var rolling := noise.get_noise_3dv(p/2950.0)
	var spur := noise.get_noise_3dv(p/970.0+Vector3(16,-34,8))
	var field := noise.get_noise_3dv(p/335.0)
	var h := lerpf(site.base_elevation_m,site.elevation_m,.14+.53*t.x+.33*t.y)
	return h+(6.0+225*t.x-142*t.y)*rolling+(2+79*t.x-46*t.y)*spur+(1+13*t.x)*field


# Cube charts overlap near their edges. Addressing uses the dominant
# component and the two cyclic successors, with the sign in the face id.
func _node(k: Vector3i) -> Vector2:
	if nodes.has(k): return nodes[k]
	var i := k.x%3
	var d := Vector3.ZERO
	d[i] = 1 if k.x<3 else -1
	d[(i+1)%3] = tan(k.y*STEP)
	d[(i+2)%3] = tan(k.z*STEP)
	d = d.normalized()
	var s: Dictionary = rules.sample(d)
	var v := Vector2(-10000,0)
	if s.water_kind==0:
		v = Vector2(_hills(d,s,terrain(s)),.22+s.moisture)
	nodes[k] = v
	return v


func _outlet(k: Vector3i) -> Vector3i:
	if outlets.has(k): return outlets[k]
	var here := _node(k).x
	var result := k
	var best := 0.0
	for i in OFFSETS.size():
		var q: Vector3i = k+OFFSETS[i]
		var grade := (here-_node(q).x)*(.70710678 if i>=4 else 1.0)
		if grade>best:
			best = grade
			result = q
	outlets[k] = result
	return result


func _flow(k: Vector3i, steps: int) -> float:
	var id := Vector4i(k.x,k.y,k.z,steps)
	if runoff.has(id): return runoff[id]
	var total := _node(k).y
	if steps>0:
		for offset in OFFSETS:
			var q: Vector3i = k+offset
			if _outlet(q)==k:
				total += _flow(q,steps-1)*.92
	runoff[id] = total
	return total


func _segments(cell: Vector3i) -> PackedVector4Array:
	if streams.has(cell): return streams[cell]
	# Radius < one cell. Include every possible source and destination
	# around the queried square, even on the far side of a tile boundary.
	var result := PackedVector4Array()
	for x in range(-1,3):
		for y in range(-1,3):
			var k := cell+Vector3i(0,x,y)
			var q := _outlet(k)
			if k==q: continue
			var f := _flow(k,REACH)
			if f<1.55: continue
			var width := smoothstep(1.34,8.0,f)
			var depth := smoothstep(1.18,3.45,f)*clampf(log(1+f)*.32,0,1)
			result.append(Vector4(x,y,q.y-k.y,q.z-k.z))
			result.append(Vector4(.29+.70*width,depth,0,0))
	streams[cell] = result
	return result


func _valley(q: Vector2, face: int) -> float:
	var base := q.floor()
	var edges := _segments(Vector3i(face,int(base.x),int(base.y)))
	var point := q-base
	var cut := 0.0
	for j in range(0,edges.size(),2):
		var line := edges[j]
		var shape := edges[j+1]
		var u := point-Vector2(line.x,line.y)
		var v := Vector2(line.z,line.w)
		var t := clampf(u.dot(v)/v.length_squared(),0,1)
		var distance := (u-v*t).length()/shape.x
		if distance<1.0:
			var bank := pow(1.0-distance,1.65)
			cut = maxf(cut,bank*shape.y*(.78+.22*t))
	return cut


func _network(d: Vector3) -> float:
	if nodes.size()>32768 or runoff.size()>65536 or streams.size()>8192:
		nodes.clear()
		outlets.clear()
		runoff.clear()
		streams.clear()
	var p := d*R
	# Bend the straight D8 segments at two scales in a continuous domain.
	var warp := Vector2(noise.get_noise_3dv(p/720.0),noise.get_noise_3dv(p/680.0+Vector3.ONE*22))*.41
	warp += Vector2(noise.get_noise_3dv(p/175.0),noise.get_noise_3dv(p/190.0+Vector3.ONE*11))*.075
	var m := d.abs()[d.abs().max_axis_index()]
	var total := 0.0
	var weight := 0.0
	for i in 3:
		var w := smoothstep(.997,1,absf(d[i])/m)
		if w==0: continue
		var q := Vector2(atan2(d[(i+1)%3],absf(d[i])),atan2(d[(i+2)%3],absf(d[i])))/STEP
		total += _valley(q+warp,i if d[i]>0 else i+3)*w
		weight += w
	return total/weight


# x is the surface elevation, y the local water incision, z the potential
# for isolated rock failures. Do not change existing sea, river or lake cells.
func sample(d: Vector3, site: Dictionary, level: int) -> Vector3:
	var h: float = 0.0 if site.water_kind==1 else site.elevation_m
	if site.water_kind!=0 or level<10: return Vector3(h,0,0)
	var t := terrain(site)
	var coast := smoothstep(12,210,h)*(1.0-smoothstep(.18,.34,site.river_mask))*(1.0-smoothstep(.24,.42,site.lake_mask))
	var rainfall := smoothstep(.13,.75,site.moisture)
	var erosion := 0.0
	var weight := smoothstep(9,12,level)*coast
	if level>=12 and rainfall>0 and coast>0:
		erosion = _network(d)*rainfall*smoothstep(11,13,level)
		if t.x<1:
			erosion *= lerpf(smoothstep(.29,.72,erosion),1,t.x)
	var uplift := _hills(d,site,t)
	var depth := 9.0+106.0*t.x-62.0*t.y
	var source := noise.get_noise_3dv(d*R/450.0)
	var slips := (.035+.19*t.x+.76*t.y)*smoothstep(-.32,.40,source+.48*t.y)
	return Vector3(lerpf(h,uplift-depth*erosion,weight),erosion*weight,slips*coast)
