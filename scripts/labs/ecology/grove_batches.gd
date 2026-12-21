extends RefCounted
const Geo = preload("patch_mesh.gd")
const Wood = preload("woody_mesh.gd")
const M = preload("res://scripts/research/ecology/v2/living_patch/meristem.gd")
var templates := {}

# Unit meshes are shared. Each individual supplies its own transforms.
func template(kind: int) -> Mesh:
	if templates.has(kind):
		return templates[kind]
	var g := Geo.new()
	g.tag=Vector2(0,0.95)
	if kind<0:
		g.tube(Vector3.ZERO,Vector3.UP,1.0,0.75,Color("765439"),5)
	else:
		var tone := Color(Wood.GREENS[kind])
		for j in 8:
			var phi := j*2.39996
			var v := Vector3(cos(phi),-0.97 if kind==3 else 0.28+sin(j*4.1)*0.6,sin(phi))
			var a := Vector3.UP*(0.14*j-0.65)
			g.blade(a,a+v*(1.18+0.32*cos(j*7.4)),0.52 if kind in [0,3] else 0.85,tone.lightened(j*0.024),phi,2)
	templates[kind]=g.mesh.commit()
	return templates[kind]

func batch(node: MeshInstance3D,index: int,kind: int,count: int) -> MultiMesh:
	if node.get_child_count()<=index:
		var child := MultiMeshInstance3D.new()
		child.multimesh=MultiMesh.new()
		child.multimesh.transform_format=MultiMesh.TRANSFORM_3D
		child.multimesh.use_colors=true
		child.material_override=node.material_override
		child.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
		node.add_child(child)
	var mm: MultiMesh = node.get_child(index).multimesh
	mm.mesh=template(kind)
	if mm.instance_count<count:
		mm.instance_count=ceili(count/32.0)*32
	mm.visible_instance_count=0
	return mm

func crown(node: MeshInstance3D,c: Dictionary,bare: bool):
	var stems := batch(node,0,-1,c.wood.size())
	var leaves := batch(node,1,c.kind,c.shadows.size())
	var size: float = [0.31,0.38,0.42,0.36,0.15,0.13][c.kind]
	var i := 0
	var j := 0
	for w in c.wood:
		if w.state=="gone":
			continue
		var axis: Vector3 = w.end-w.start
		var frame := Basis(Quaternion(Vector3.UP,axis.normalized()))
		var r := M.radius(w)*(1.05 if c.kind<4 else 0.45)
		stems.set_instance_transform(i,Transform3D(frame*Basis.from_scale(Vector3(r,axis.length(),r)),w.start))
		stems.set_instance_color(i,Color.WHITE if w.state=="live" else Color("b1a194"))
		i+=1
		if not bare and w.leaf:
			var rot := Basis(Vector3.UP,w.bud*2.39996)
			var scale := size*(0.9+0.18*cos(w.bud))
			leaves.set_instance_transform(j,Transform3D((rot if c.kind==3 else frame*rot).scaled(Vector3.ONE*scale),w.end))
			leaves.set_instance_color(j,Color.WHITE.darkened(0.42*(1.0-w.light/1000.0)))
			j+=1
	stems.visible_instance_count=i
	leaves.visible_instance_count=j

# A grass individual represents a tussock with vegetative tillers.
# Satellite blades are visual subdivisions, not additional organisms.
func grass(habit: int,stage: int) -> Mesh:
	var key := Vector2i(habit,stage)
	if templates.has(key):
		return templates[key]
	var g := Geo.new()
	g.tag=Vector2(0,0.95)
	var h := habit-4
	var tone := Color(["94ae49","58843b","619643","c2ae58"][h])
	var radius := 0.28+0.22*stage
	for j in range(1+stage*9):
		var a := j*2.39996
		var origin := Vector3(cos(a),0,sin(a))*sqrt(float(j)/(1+stage*9))*radius*(0.90+0.19*sin(5*a))
		for k in 8:
			var phi := a+2.4*k
			var length := (0.14+0.07*stage)*(0.82+0.3*sin(47*j+k))
			var shoot := Vector3(cos(phi),0,sin(phi))*(0.4+0.32*cos(phi*3.6))
			shoot.y=[1.25,0.72,0.38,0.99][h]
			var tip := origin+shoot*length
			var width := 0.13 if h==2 else 0.052
			var wing := Vector3(sin(phi),0,-cos(phi))*width
			var mid := origin.lerp(tip,0.5)+Vector3.UP*length*0.17
			var tint := tone.lightened(0.09+0.09*sin(a+k))
			g.tri(origin,mid-wing,mid+wing,tone.darkened(0.25))
			g.tri(mid-wing,tip,mid+wing,tint)
	templates[key]=g.mesh.commit()
	return templates[key]
