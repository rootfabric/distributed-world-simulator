extends RefCounted
## Only the main thread creates/updates Godot meshes. A job owns a frozen
## density neighbourhood, including the one-cell overlap on each side.
const Net = preload("res://scripts/research/surface_cave/adaptive_mesh.gd")
const Terrain = preload("terrain.gd")
var current := {}
var pending := {}
var desired := {}
var last_bucket := Vector3i(999999,999999,999999)
var last_revision := -1
var task := -1
var job: Batch


class Samples extends "res://scripts/research/surface_cave/earth_field.gd":
	var heights := {}
	var tangent: Basis
	var origin := Vector3.INF

	# Interpolate the whole shared face, including its high edge. Otherwise
	# a small fill could cross a fine edge when all coarse corners are air.
	func sample(q: Vector3i) -> float:
		if coarse_join.size.x == 0. or ((q.x|q.y|q.z)&1) == 0:
			return super.sample(q)
		if _samples.has(q):
			return _samples[q]
		var p := Vector3(q)*cell
		if p != p.clamp(coarse_join.position,coarse_join.end):
			return super.sample(q)
		var lower := Vector3i(q.x & ~1,q.y & ~1,q.z & ~1)
		var half := q-lower
		var sum := 0.
		var count := 0
		for offset in Net.CORNERS:
			if offset.x > half.x or offset.y > half.y or offset.z > half.z:
				continue
			sum += super.sample(lower+offset*2)
			count += 1
		_samples[q] = sum/count
		return _samples[q]

	func _level(x: int,z: int) -> float:
		var key := Vector2i(x,z)
		if not heights.has(key):
			var p := origin + tangent*Vector3(x*.125,0,z*.125)
			heights[key] = lunar_chart.distance(p)
		return heights[key]

	# Cache the triplanar height once per tangent column. The normal
	# coordinate stays continuous through undercuts and overhangs.
	func natural(p: Vector3) -> float:
		if p.length_squared() < 70.*70.:
			return p.y
		var sector := (p/32.).floor()*32.+Vector3.ONE*16.
		if sector != origin:
			origin = sector
			var up: Vector3 = (origin-lunar_chart.center).normalized()
			tangent = Basis(Quaternion(Vector3.UP,up))
			heights.clear()
		var local := tangent.transposed()*(p-origin)
		var u := local.x*8.
		var v := local.z*8.
		var x := floori(u)
		var z := floori(v)
		return local.y+lerpf(lerpf(_level(x,z),_level(x+1,z),u-x),
			lerpf(_level(x,z+1),_level(x+1,z+1),u-x),v-z)


class Batch:
	var field := Samples.new()
	var keys := {}
	var results := {}

	func build() -> void:
		# A net face belongs to its lower endpoint. On the low side the
		# shared dual cell therefore sits one coarse step outside the patch.
		var patch := Terrain.Hill.PATCH
		var inset := Vector3.ONE*Terrain.Field.FINE
		var shared := AABB(patch.position-inset,patch.size+inset)
		for key: Vector3i in keys:
			field.cell = .125
			field.coarse_join = shared if patch.grow(3.).has_point(Vector3(key)*2.) else AABB()
			field._samples.clear()
			field._natural.clear()
			results[key] = Net.new().build(field,key)


func _select(soil: Terrain, eye: Vector3) -> void:
	var b := Vector3i((eye/32.).floor())
	if b == last_bucket and last_revision == soil.revision:
		return
	last_bucket = b
	last_revision = soil.revision
	desired.clear()
	pending.clear()
	for x in range(b.x-3,b.x+4):
		for y in range(b.y-3,b.y+4):
			for z in range(b.z-3,b.z+4):
				var bucket := Vector3i(x,y,z)
				if not soil.buckets.has(bucket):
					continue
				var records: Dictionary = soil.buckets[bucket]
				for key in records:
					desired[key] = records[key]
					if current.get(key) != records[key]:
						pending[key] = records[key]


func update(soil: Terrain, mesh, eye: Vector3) -> void:
	if not soil.revision and current.is_empty():
		return
	_select(soil,eye)
	var changes := {}
	if task >= 0 and WorkerThreadPool.is_task_completed(task):
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
		for k in job.keys:
			if desired.get(k) == job.keys[k]:
				current[k] = job.keys[k]
				pending.erase(k)
				changes[k] = job.results[k]
		job = null
	# Retain one small completed neighbourhood during vertical flight.
	# Distant meshes are culled, and revisiting the landing site no longer
	# destroys and uploads identical geometry on the approach.
	if desired.is_empty() and current.size() <= 32 and changes.is_empty():
		return
	for k in current.keys():
		if not desired.has(k):
			current.erase(k)
			changes[k] = {}
	if not changes.is_empty():
		mesh.update_tiles(changes)
	if task >= 0 or pending.is_empty():
		return
	job = Batch.new()
	job.field.lunar_chart = soil.map
	var nearest := INF
	var first: Vector3i
	for key in pending:
		var d := eye.distance_squared_to(Vector3(key)*2.+Vector3.ONE)
		if d < nearest:
			nearest = d
			first = key
	for k: Vector3i in pending:
		var dist := (k-first).abs()
		if maxi(dist.x,maxi(dist.y,dist.z)) > 2:
			continue
		job.keys[k] = pending[k]
		for x in range(k.x-1,k.x+2):
			for y in range(k.y-1,k.y+2):
				for z in range(k.z-1,k.z+2):
					var n := Vector3i(x,y,z)
					if soil.field.cuts.has(n):
						job.field.cuts[n] = soil.field.cuts[n].duplicate()
		if job.keys.size() >= 27:
			break
	task = WorkerThreadPool.add_task(job.build,false,"Lunar surface nets")


func finish() -> void:
	if task >= 0:
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
		job = null
