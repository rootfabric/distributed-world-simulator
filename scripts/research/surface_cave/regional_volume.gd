extends RefCounted
## One metre sample lattice. X and Z include a one-sample halo outside the survey.
## Keep only the active vertical interval of each column during mesh extraction.
const N := 387
const HALF := 193
const BOTTOM := -88
const H := 160
const Z := N*H
const CORNERS := [Vector3.ZERO,Vector3.RIGHT,Vector3.UP,Vector3(1,1,0),
	Vector3.BACK,Vector3(1,0,1),Vector3(0,1,1),Vector3.ONE]
const EDGES := [[0,1],[2,3],[4,5],[6,7],[0,2],[1,3],[4,6],[5,7],[0,4],[1,5],[2,6],[3,7]]
var density := PackedByteArray()
var low := PackedInt32Array()
var high := PackedInt32Array()
var paint := PackedColorArray()
var verts := PackedVector3Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()
var ids := PackedInt32Array()


var width: int
var stride: int
var half: int
var offsets: Array


func _init(side := N):
	width = side
	stride = width*H
	half = width>>1
	offsets = [0,H,1,H+1,stride,stride+H,stride+1,stride+H+1]
	density.resize(width*width*H)
	low.resize(width*width)
	high.resize(width*width)
	paint.resize(width*width)


func solid(index: int) -> bool:
	return density[index] >= 128


func position(index: int) -> Vector3:
	@warning_ignore("integer_division")
	return Vector3(index/H%width-half, index%H+BOTTOM, index/stride-half)


# Dual grid. Each sign-changing edge contributes one quad, including soffits.
# In a single-valued collar, map all vertical crossings of the same
# horizontal dual cell to one vertex. A height change then tilts a quad
# instead of leaving a stack of vertical faces in the transition mesh.
func extract(collar := 0) -> Array:
	verts = PackedVector3Array()
	indices = PackedInt32Array()
	colors = PackedColorArray()
	ids.resize(width*width*H)
	ids.fill(-1)
	var lookup := []
	for mask in 256:
		var crossing := []
		for pair in EDGES:
			if ((mask >> pair[0]) ^ (mask >> pair[1])) & 1:
				crossing.append(pair)
		lookup.append(crossing)
	var cube := PackedInt32Array()
	cube.resize(8)
	for j in width-1:
		for i in width-1:
			var p := i+j*width
			var start := mini(mini(low[p],low[p+1]),mini(low[p+width],low[p+width+1]))
			var end := maxi(maxi(high[p],high[p+1]),maxi(high[p+width],high[p+width+1]))
			var regular := collar>0 and mini(mini(i,j),mini(width-2-i,width-2-j))<collar
			var vertex := -1
			for k in range(start,end+1):
				var o := p*H+k
				var mask := 0
				for c in 8:
					var d := density[o+offsets[c]]
					cube[c] = d
					mask |= (d >> 7) << c
				if mask == 0 or mask == 255:
					continue
				if regular:
					if vertex<0:
						vertex = verts.size()
						var y := 0.0
						for q in [p,p+1,p+width,p+width+1]:
							var t: int = q*H+high[q]
							y += high[q]+(density[t]-127.5)/float(density[t]-density[t+1])
						verts.append(Vector3(i+.5-half,y*.25+BOTTOM,j+.5-half))
						colors.append(paint[p])
					ids[o] = vertex
				else:
					var pt := Vector3.ZERO
					var edges: Array = lookup[mask]
					for edge in edges:
						var a: int = edge[0]
						var b: int = edge[1]
						pt += CORNERS[a].lerp(CORNERS[b],(127.5-cube[a])/(cube[b]-cube[a]))
					pt /= edges.size()
					ids[o] = verts.size()
					verts.append(pt+Vector3(i-half,k+BOTTOM,j-half))
					colors.append(paint[p])
				var inside := (mask & 1) != 0
				if inside != bool(mask & 2) and j>0:
					_quad(o,stride,1,inside)
				if inside != bool(mask & 4) and i>0 and j>0:
					_quad(o,H,stride,inside)
				if inside != bool(mask & 16) and i>0:
					_quad(o,1,H,inside)
	ids.clear()
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for t in range(0,indices.size(),3):
		var a := indices[t]
		var b := indices[t+1]
		var c := indices[t+2]
		var n := (verts[c]-verts[a]).cross(verts[b]-verts[a])
		normals[a] += n
		normals[b] += n
		normals[c] += n
	for t in normals.size():
		normals[t] = normals[t].normalized()
	var mesh := []
	mesh.resize(Mesh.ARRAY_MAX)
	mesh[Mesh.ARRAY_VERTEX] = verts
	mesh[Mesh.ARRAY_INDEX] = indices
	mesh[Mesh.ARRAY_NORMAL] = normals
	mesh[Mesh.ARRAY_COLOR] = colors
	return mesh


func _quad(o: int, u: int, v: int, inside: bool) -> void:
	var a := ids[o]
	var b := ids[o-(u if inside else v)]
	var c := ids[o-u-v]
	var d := ids[o-(v if inside else u)]
	assert(mini(mini(a,b),mini(c,d))>=0)
	if a!=b and b!=c and c!=a:
		indices.append(a)
		indices.append(b)
		indices.append(c)
	if a!=c and c!=d and d!=a:
		indices.append(a)
		indices.append(c)
		indices.append(d)
