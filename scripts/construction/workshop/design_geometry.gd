extends RefCounted

# The first two signed local axes determine the third by the right-hand rule.
# Small letters are positive. "xy" is the identity of every original R2 piece.
const AXES := "xyzXYZ"
const UNITS := [Vector3.RIGHT,Vector3.UP,Vector3.BACK,Vector3.LEFT,Vector3.DOWN,Vector3.FORWARD]


static func valid(code: String) -> bool:
	return code.length()==2 and code[0] in AXES and code[1] in AXES and code[0].to_lower()!=code[1].to_lower()


# The first four entries preserve v1 yaw. The remaining faces each have
# four possible rolls. The wire uses signed axes for those extra poses.
const POSES := ["xy","Zy","Xy","zy","xY","zY","XY","ZY",
	"yx","zx","Yx","Zx","yX","zX","YX","ZX",
	"xz","yz","Xz","Yz","xZ","yZ","XZ","YZ"]
const EXTENT := 1200


static func orientation(p: Array) -> Basis:
	return axes(p[9]) if p.size()>=10 else Basis.IDENTITY


static func axes(code: String) -> Basis:
	var x: Vector3 = UNITS[AXES.find(code[0])]
	var y: Vector3 = UNITS[AXES.find(code[1])]
	return Basis(x,y,x.cross(y))


static func encode(basis: Basis) -> String:
	return AXES[UNITS.find(basis.x.round())]+AXES[UNITS.find(basis.y.round())]


static func orient(p: Array,basis: Basis) -> void:
	var code := encode(basis)
	if p.size()>10:
		p[9] = code
		return
	p.resize(9)
	if code!="xy":
		p.append(code)


static func bounds(p: Array) -> AABB:
	return AABB(Vector3(p[1],p[2],p[3]),Vector3(p[4],p[5],p[6]))


static func radial_axis(p: Array) -> int:
	return orientation(p).y.abs().max_axis_index()


static func resize(p: Array,axis: int,value: int) -> void:
	p[4+axis] = clampi(value,1,EXTENT)
	if p[0]=="cylinder" and axis!=radial_axis(p):
		p[4+3-axis-radial_axis(p)] = p[4+axis]


static func rotate(p: Array,axis: int,steps: int) -> void:
	var turn := Basis(UNITS[axis],posmod(steps,4)*PI*.5)
	var box := bounds(p)
	var dim := (turn*box.size).abs().round()
	# Keep the integer pivot fixed, including after four odd/even swaps.
	var low := box.position+(box.size*.5).floor()-(dim*.5).floor()
	for i in 3:
		p[1+i] = int(low[i])
		p[4+i] = int(dim[i])
	orient(p,turn*orientation(p))


# Butt the opposite plane against the picked face. Centre in the other two
# axes by default. Keeping the offsets permits deliberately asymmetric joints.
static func mate(p: Array,target: Array,normal: Vector3,center: bool) -> void:
	var a := bounds(p)
	var b := bounds(target)
	for i in 3:
		if normal[i]>0:
			p[1+i] = int(b.end[i])
		elif normal[i]<0:
			p[1+i] = int(b.position[i]-a.size[i])
		elif center:
			p[1+i] = floori(b.get_center()[i]-a.size[i]*.5)


static func snap_axis(p: Array,others: Array,index: int,axis: int,radius: float) -> void:
	var a := bounds(p)
	var best := radius
	var offset := 0
	for i in others.size():
		if i==index:
			continue
		var b := bounds(others[i])
		var area := a.end.min(b.end)-a.position.max(b.position)
		if area[(axis+1)%3]<=0 or area[(axis+2)%3]<=0:
			continue
		for gap in [b.end[axis]-a.position[axis],b.position[axis]-a.end[axis]]:
			if absf(gap)<best:
				best = absf(gap)
				offset = roundi(gap)
	p[1+axis] += offset
