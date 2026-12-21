extends "rock_volume.gd"
## Adapter from clipped solid cells to interface areas and material properties.
const Graph = preload("fracture_graph.gd")


var shapes := {}


# Cook convex resources once for a reusable template. Bodies still only
# instantiate colliders when an entire connected component starts moving.
func prepare_shapes() -> void:
	for id in cells.size():
		convex(id)


func convex(id: int) -> ConvexPolygonShape3D:
	if not shapes.has(id):
		var cell: Dictionary = cells[id]
		var points := PackedVector3Array()
		for face in cell.faces:
			for p in face.poly:
				var v: Vector3 = (p-cell.center)*0.975
				if not points.has(v):
					points.append(v)
		var shape := ConvexPolygonShape3D.new()
		shape.points = points
		shape.margin = 0.001
		shapes[id] = shape
	return shapes[id]


func beam() -> void:
	var hull := []
	var sites := []
	# A 2.4 x 0.8 x 0.6 metre block. Stagger the interior of the grid.
	var half := Vector3(1.2,0.4,0.3)
	for n in [Vector3.LEFT,Vector3.RIGHT,Vector3.UP,Vector3.DOWN,Vector3.FORWARD,Vector3.BACK]:
		var u := Vector3.RIGHT if n.y!=0 else Vector3.UP
		var v: Vector3 = n.cross(u)
		var c: Vector3 = n*half+Vector3.UP*half.y
		u *= half
		v *= half
		hull.append({"poly":_ring([c+u+v,c-u+v,c-u-v,c+u-v],n),"normal":n,"other":-1})
	var rng := RandomNumberGenerator.new()
	rng.seed = 21
	for y in 4:
		for z in 3:
			for x in 12:
				var delta := Vector3(rng.randf(),rng.randf(),rng.randf())-Vector3.ONE*0.5
				sites.append((Vector3(x-5.5,y+0.5,z-1.0)+delta*0.56)*0.2)
	_partition(hull,sites)


func compile_graph(material: Dictionary) -> Graph:
	var graph := Graph.new()
	for cell in cells:
		graph.add_part(cell.center,cell.volume*material.rho)
	for id in cells.size():
		for face in cells[id].faces:
			if face.other<=id:
				continue
			var ring: PackedVector3Array = face.poly
			var area := 0.0
			var center := Vector3.ZERO
			for i in range(2,ring.size()):
				var a := ring[0]
				var b := ring[i-1]
				var c := ring[i]
				var weight := (b-a).cross(c-a).length()*0.5
				area += weight
				center += (a+b+c)*(weight/3.0)
			if area>0:
				var index := graph.connect_parts(id,face.other,center/area,face.normal,area,material)
				graph.bonds[index].ring = ring
	return graph
