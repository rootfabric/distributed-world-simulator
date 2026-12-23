extends RefCounted
## Stable cell id = slot in the packed recipe. Only failed slots are instance data.
const Payload = preload("crash_payload.gd")
const SIZE := Vector3(1.32,0.20,1.58)
const MASS := 145.0
const CAPACITY := 1440000.0
static var cache := {}
var recipe: Dictionary
var failed := {}
var isolated_j := 0.0


func _init(n: int) -> void:
	assert(n in [1000,10000,100000])
	if not cache.has(n):
		cache[n] = _compile(n)
	recipe = cache[n]


static func _compile(n: int) -> Dictionary:
	# Refine the three axes separately. The outside envelope doesn't change.
	var dims: Vector3i = {1000:Vector3i(10,10,10),10000:Vector3i(20,10,50),100000:Vector3i(100,10,100)}[n]
	var size := SIZE/Vector3(dims)
	var points := PackedVector3Array()
	var capacity := PackedFloat64Array()
	var kg := MASS/n
	var weight := 0.0
	var total := 0.0
	var inertia := Vector3.ZERO
	for z in dims.z:
		for y in dims.y:
			for x in dims.x:
				var at := (Vector3(x,y,z)+Vector3.ONE*0.5)*size-SIZE*0.5
				points.append(at)
				capacity.append(CAPACITY/n)
				inertia += Payload.box_inertia(kg,size,at)
				total += capacity[-1]
				weight += kg
	return {"n":n,"dims":dims,"size":size,"points":points,"capacity":capacity,
		"weight":weight,"joules":total,"inertia":inertia}


func puncture(local: Vector3,store: Dictionary) -> int:
	var d: Vector3i = recipe.dims
	var p := Vector3i((local+SIZE*0.5)/recipe.size).clamp(Vector3i.ZERO,d-Vector3i.ONE)
	var id := p.x+d.x*(p.y+d.y*p.z)
	if failed.has(id):
		return id
	var lost: float = recipe.capacity[id]
	var stranded: float = store.joules*lost/store.capacity
	failed[id] = stranded
	isolated_j += stranded
	store.joules = maxf(0,store.joules-stranded)
	store.capacity = maxf(0,store.capacity-lost)
	return id
