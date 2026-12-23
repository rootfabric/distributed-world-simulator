extends RefCounted
## A snapshot in the original facade coordinates. Preserve the same vertex
## displacements used by the wall renderer, including the rims of openings.
const Slab = preload("mono_slab.gd")
var vertices := {}
var strain: Dictionary
var region: Rect2


func _init(slab,parts: Array) -> void:
	strain = {}
	# Components detached by the last strike are no longer in slab.surface.
	# Reconstruct the solid neighbours of each corner from this piece only.
	var live := {}
	for part: AABB in parts:
		for y in range(roundi(part.position.y/Slab.P),roundi(part.end.y/Slab.P)):
			for x in range(roundi(part.position.x/Slab.P),roundi(part.end.x/Slab.P)):
				live[y*Slab.NX+x] = true
	for id in slab.offset:
		if not live.has(id):
			continue
		strain[id] = slab.strain.get(id,slab.released_work.get(id,0.0))
		var cell := Vector2i(id%Slab.NX,id/Slab.NX)
		for corner in [cell,cell+Vector2i.RIGHT,cell+Vector2i.DOWN,cell+Vector2i.ONE]:
			if vertices.has(corner):
				continue
			var p := Vector2(corner)*Slab.P
			region = Rect2(p,Vector2.ZERO) if vertices.is_empty() else region.expand(p)
			var count := 0
			var sum := 0.0
			for y in range(maxi(0,corner.y-1),mini(corner.y+1,Slab.NY)):
				for x in range(maxi(0,corner.x-1),mini(corner.x+1,Slab.NX)):
					var k: int = y*Slab.NX+x
					if live.has(k):
						sum += slab.offset.get(k,0.0)
						count += 1
			vertices[corner] = -sum/maxi(1,count)
	region = region.grow(Slab.P)


func shift(p: Vector3) -> float:
	var uv := Vector2(p.x,p.y)/Slab.P
	var cell := Vector2i(uv.floor())
	var f := uv-Vector2(cell)
	return lerpf(lerpf(vertices.get(cell,0.0),vertices.get(cell+Vector2i.RIGHT,0.0),f.x),
		lerpf(vertices.get(cell+Vector2i.DOWN,0.0),vertices.get(cell+Vector2i.ONE,0.0),f.x),f.y)


func prior(p: Vector3) -> float:
	return strain.get(Slab.cell(Vector2(p.x,p.y)),0.0)


# Subdivide only around the stamped area, on the same grid across boxes.
func cuts(box: AABB,origin: Vector3,axis: int) -> PackedFloat64Array:
	var values := PackedFloat64Array([box.position[axis]])
	var stride := Slab.P*2
	var low := maxf(region.position[axis]-stride,box.position[axis]+origin[axis])
	var high := minf(region.end[axis]+stride,box.end[axis]+origin[axis])
	for k in range(ceili(low/stride),floori(high/stride)+1):
		var at := k*stride-origin[axis]
		if at>box.position[axis]+0.00001 and at<box.end[axis]-0.00001:
			values.append(at)
	values.append(box.end[axis])
	return values
