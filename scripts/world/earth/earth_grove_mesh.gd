extends RefCounted
## ECO M17 (c0872d3c1), patch_mesh / strata_mesh / watershed_mesh.
## Fixed summer crowns. Build each template once, without the lab simulation.
var mesh := SurfaceTool.new()


func _init() -> void:
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)


func tri(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	# Godot flips the normal of a back face on the double-sided material.
	mesh.set_normal((c - a).cross(b - a).normalized())
	mesh.set_color(color)
	mesh.add_vertex(a)
	mesh.add_vertex(b)
	mesh.add_vertex(c)


func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	tri(a,b,c,color)
	tri(a,c,d,color)


func tube(a: Vector3, b: Vector3, r: float, tip: float, color: Color, sides := 5) -> void:
	var d := (b-a).normalized()
	var side := d.cross(Vector3.RIGHT if absf(d.x) < 0.9 else Vector3.UP).normalized()
	for i in sides:
		var l := side.rotated(d,TAU*i/sides)
		var h := side.rotated(d,TAU*(i+1)/sides)
		quad(a+l*r, a+h*r, b+h*tip, b+l*tip, color.lightened(0.025 * (i % 2)))

func herb(kind: int) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed=9882+kind
	var tone := Color(["d3ac56","94ac4c","779841","428151"][kind])
	for j in 28:
		var root := Vector3(rng.randf_range(-2,2),-0.18,rng.randf_range(-2,2))
		var col := tone.lightened(rng.randf_range(0,0.19))
		for k in 4:
			var phi := j*2.41+k*1.57
			var ray := Vector3(sin(phi),0,cos(phi))
			var side := Vector3(ray.z,0,-ray.x)
			var h := rng.randf_range(0.67,1.1)
			if kind==3:
				var mid := root+ray*0.27+Vector3.UP*0.68
				var end := root+ray*0.62+Vector3.UP*0.51
				tri(root,mid+side*0.16,mid-side*0.16,col)
				tri(mid+side*0.16,end,mid-side*0.16,col.lightened(0.13))
			else:
				var tip := root+ray*(0.14 if kind==2 else 0.37)+Vector3.UP*h
				tri(root-side*0.19,tip,root+side*0.19,col.darkened(0.055*k))
				if k==0 and kind==2:
					tri(tip-side*0.04,tip+Vector3.UP*0.19,tip+side*0.04,Color("dfc986"))
	return mesh.commit()

# Several basal stems per shrub, broad sprawling and upright forms.
func shrub(kind: int,variant: int) -> Mesh:
	var tone := Color(["a49b49","758944","b4b441","5f893a","779a56","408363"][kind])
	for j in 7+variant:
		var phase := j*2.399+variant
		var dir := Vector3(sin(phase),0,cos(phase))
		var b := dir*(0.18+0.07*j)+Vector3.UP*(0.66+0.14*sin(phase*4))
		tube(Vector3.DOWN*0.05,b,0.042,0.013,Color("614b33"),3)
		var col := tone.lightened(0.08+0.07*cos(phase))
		var radius := 0.31+0.08*cos(phase)
		tube(b-Vector3.UP*0.23,b,0.05,radius,col.darkened(0.17),4)
		tube(b,b+Vector3.UP*0.22+dir*0.15,radius,0.04,col,4)
	return mesh.commit()


# The M17 individual uses a bent trunk and eight radial growth sectors.
# Use mature branches and keep one lateral fork per branch for the range.
func tree(kind: int, key: int, gene: int, simplified := false) -> Mesh:
	var rng := RandomNumberGenerator.new()
	var wood := Color("645340").lerp(Color("948166"),(gene+60)/180.0)
	var leaf := Color(["48735d","8ba94c","a9b648","36654a","719945","518871"][kind])
	var sweep := sin(key*0.031)*0.11
	var habit := clampf(1.0+gene*0.003+sin(key*0.17)*0.13,0.7,1.3)
	var apex := Vector3(gene*0.001,1.0,sweep)
	var elbow := apex*0.46+Vector3(gene*0.0012,0,sin(key)*0.05)
	tube(Vector3.DOWN*0.025,elbow,0.046,0.028,wood,6)
	tube(elbow,apex,0.028,0.006,wood,6)
	for j in 33:
		rng.seed=key+4*j
		var lane := j%8
		var phase := lane*PI/4+sweep*j*0.12+0.26*sin(key%100+j)
		var y := 0.25+j*0.019+0.052*sin(j*2.11+gene)
		var reach := (1.0-y) if kind in [0,3] else (0.53+0.22*sin(4*y))
		if j==32:
			y=0.91
			reach=0.07
		var ray := Vector3(cos(phase),0,sin(phase))
		var side := Vector3(ray.z,0,-ray.x)
		if j!=32:
			reach*=habit*(0.18+0.0082*rng.randi_range(62, 100))
		var a := elbow*y/0.46 if y<0.46 else elbow.lerp(apex,(y-0.46)/0.54)
		var b := a+ray*reach*rng.randf_range(0.67,1.06)+Vector3.UP*0.07
		var fork := a.lerp(b,0.44+0.14*sin(key+j))+Vector3.UP*(0.014+gene*0.0005)
		if simplified:
			# One faceted tuft spans each original pair of sprays. Preserve
			# branch endpoints, species, bends and gaps between branches.
			var c := fork.lerp(b, 0.88) + Vector3.UP * 0.03
			var tint := leaf.lightened(0.13 * y + rng.randf_range(0.0, 0.09))
			var r := rng.randf_range(0.21, 0.32)
			var top := c + Vector3.UP * 0.115
			var bottom := c - Vector3.UP * 0.105
			for i in 3:
				var left := c + ray.rotated(Vector3.UP, i * TAU / 3) * r
				var right := c + ray.rotated(Vector3.UP, (i + 1) * TAU / 3) * r
				tri(left, top, right, tint)
				tri(left, right, bottom, tint.darkened(0.12))
			continue
		tube(a,fork,0.019,0.01,wood,4)
		tube(fork,b,0.01,0.005,wood,3)

		for k in 2:
			var c := b
			if k == 0:
				c = fork.lerp(b, 0.68) + side * (0.16 if j % 2 else -0.16) + Vector3.UP * 0.06
				tube(fork, c, 0.007, 0.002, wood, 3)
			var tint := leaf.lightened(0.13 * y + rng.randf_range(-0.08, 0.08))
			var r := rng.randf_range(0.11,0.26)
			tube(c-Vector3.UP*0.07,c,r*0.38,r,tint.darkened(0.1),5)
			tube(c,c+Vector3.UP*0.07,r,0.025,tint,5)
			for spray in 3:
				var phi := spray*2.4+phase
				var outward := Vector3(sin(phi),0,cos(phi))
				var across := Vector3(outward.z,0,-outward.x)*0.081
				var tip := c+outward*r*1.23+Vector3.UP*rng.randf_range(-0.04,0.09)
				var mid := c.lerp(tip,0.65)+Vector3.UP*0.055
				quad(c,mid+across,tip,mid-across,tint.lightened(0.11))
	return mesh.commit()

# Distant crowns use the same footprint and height as the detailed templates.
func canopy(spire: bool, distant: bool) -> Mesh:
	var tone := Color("25402e") if spire else Color("425521")
	if distant:
		tone = Color("34472b")
	var sides := 4 if distant else 6
	tube(Vector3.DOWN * 0.06, Vector3.UP * 0.55, 0.055, 0.025, Color("614b33"), 3)
	var lower := Vector3.UP * (0.32 if spire else 0.48)
	tube(Vector3.UP * 0.19, lower, 0.08, 0.83, tone.darkened(0.23), sides)
	if distant:
		tube(lower, Vector3.UP, 0.83, 0.05, tone, sides)
	else:
		var upper := Vector3.UP * 0.77
		var radius := 0.44 if spire else 0.72
		tube(lower, upper, 0.83, radius, tone, sides)
		tube(upper, Vector3.UP, radius, 0.04, tone.lightened(0.07), sides)
	return mesh.commit()
