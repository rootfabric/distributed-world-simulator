extends "../fabric_planet/ev_skin.gd"


static func rod(parent: Node3D,a: Vector3,b: Vector3,r: float,ink: String) -> MeshInstance3D:
	var shape := CylinderMesh.new()
	shape.top_radius = r
	shape.bottom_radius = r
	shape.height = a.distance_to(b)
	shape.radial_segments = 12
	var m := mesh(parent,shape,a.lerp(b,.5),ink)
	m.quaternion = Quaternion(Vector3.UP,a.direction_to(b))
	return m


static func oval(parent: Node3D,center: Vector3,size: Vector3,ink: String) -> MeshInstance3D:
	var s := SphereMesh.new()
	s.radial_segments = 20
	s.rings = 10
	var m := mesh(parent,s,center,ink)
	m.scale = size
	return m
