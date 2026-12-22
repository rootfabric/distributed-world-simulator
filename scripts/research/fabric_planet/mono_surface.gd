extends RefCounted
## The same exposed surface goes to the renderer and to a single static
## concave collision shape. Shared rim vertices keep the bore watertight.
const Slab = preload("res://scripts/research/fabric_planet/mono_slab.gd")
var wall: Slab
var vertices := PackedVector3Array()
var corners := {}


func _corner(x: int,y: int) -> Vector3:
	var k := y*(Slab.NX+1)+x
	if corners.has(k):
		return corners[k]
	var h := 0.0
	var n := 0
	var rim := false
	for row in range(maxi(0,y-1),mini(y+1,Slab.NY)):
		for col in range(maxi(0,x-1),mini(x+1,Slab.NX)):
			var z := wall.surface(row*Slab.NX+col)
			if z>0:
				h += z
				n += 1
			elif not wall.voids.has(row*Slab.NX+col):
				rim = true
	var p := Vector3(x*Slab.P,y*Slab.P,h/maxi(1,n))
	if rim or p.z<Slab.D-0.0001:
		if x>0 and x<Slab.NX:
			p.x += 0.024*sin(k*561.17)
		if y>0 and y<Slab.NY:
			p.y += 0.024*cos(k*257.22)
	corners[k] = p
	return p


func _quad(a: Vector3,b: Vector3,c: Vector3,d: Vector3) -> void:
	vertices.append(a)
	vertices.append(c)
	vertices.append(b)
	vertices.append(a)
	vertices.append(d)
	vertices.append(c)


func detail_map(slab: Slab,region := Rect2i(0,0,Slab.NX,Slab.NY)) -> PackedByteArray:
	# Keep intact rectangles flat. Subdivide only the one-cell apron of
	# a cut and its interior. Every boundary with a void has a side face.
	var detailed := PackedByteArray()
	detailed.resize(Slab.N)
	var apron := region.grow(1)
	for id in slab.depth:
		var x: int = id%Slab.NX
		var y: int = id/Slab.NX
		if not apron.has_point(Vector2i(x,y)):
			continue
		var left := maxi(x-1,0)
		var right := mini(x+2,Slab.NX)
		for j in range(maxi(0,y-1),mini(y+2,Slab.NY)):
			var base := j*Slab.NX
			detailed[base+left] = 1
			detailed[base+left+1] = 1
			detailed[base+right-1] = 1
	return detailed


func build(slab: Slab,region := Rect2i(0,0,Slab.NX,Slab.NY),detailed := PackedByteArray()) -> PackedVector3Array:
	wall = slab
	vertices = PackedVector3Array()
	corners.clear()
	if detailed.is_empty():
		detailed = detail_map(slab,region)
	var flat := Vector3(1,1,0)
	for y in range(region.position.y,region.end.y):
		var x := region.position.x
		while x<region.end.x:
			var id := y*Slab.NX+x
			var left := x
			x += 1
			if wall.surface(id)<=0:
				continue
			if not detailed[id]:
				while x<region.end.x and not detailed[y*Slab.NX+x]:
					x += 1
			var a := _corner(left,y)
			var b := _corner(x,y)
			var c := _corner(x,y+1)
			var d := _corner(left,y+1)
			_quad(a,b,c,d)
			_quad(d*flat,c*flat,b*flat,a*flat)
			if left==0 or wall.surface(id-1)<=0:
				_quad(a,d,d*flat,a*flat)
			if x==Slab.NX or wall.surface(y*Slab.NX+x)<=0:
				_quad(c,b,b*flat,c*flat)
			if y==0 or wall.surface(id-Slab.NX)<=0:
				_quad(b,a,a*flat,b*flat)
			if y==Slab.NY-1 or wall.surface(id+Slab.NX)<=0:
				_quad(d,c,c*flat,d*flat)
	return vertices


func lines(debug: bool) -> PackedVector3Array:
	var pts := PackedVector3Array()
	for key in wall.bonds:
		var weak: float = wall.bonds[key]
		var p := Slab.origin(key)
		var x := roundi(p.x/Slab.P)
		var y := roundi(p.y/Slab.P)
		var end := Vector2i(x,y)+(Vector2i.DOWN if key%2 else Vector2i.RIGHT)
		var a := _corner(x,y)
		var b := _corner(end.x,end.y)
		if minf(a.z,b.z)<=0 or weak<0.025:
			continue
		if a.z>=Slab.D-0.00001 and b.z>=Slab.D-0.00001:
			a += Vector3(sin(x*41.1+y*15),cos(x*17+y*37.0),0)*0.035
			b += Vector3(sin(end.x*41.1+end.y*15),cos(end.x*17+end.y*37.0),0)*0.035
		var normal := (b-a).cross(Vector3.BACK).normalized()*(0.002+0.009*weak)
		a.z += 0.006
		b.z += 0.006
		pts.append_array(PackedVector3Array([a-normal,a+normal,b,b-normal,b+normal,a]))
	if debug:
		for id in wall.strain:
			var pos := Slab.point(id)
			var a := Vector3(pos.x,pos.y,Slab.D+0.015)
			var w: float = (0.009+0.024*wall.strain[id])
			pts.append_array(PackedVector3Array([a+Vector3.LEFT*w,a+Vector3.UP*w,a+Vector3.RIGHT*w]))
	return pts
