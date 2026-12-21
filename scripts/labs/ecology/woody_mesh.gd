extends "patch_mesh.gd"
const M = preload("res://scripts/research/ecology/v2/living_patch/meristem.gd")
const GREENS := ["175845","537c26","35692c","829b2e","276340","617729"]
var height := 0.0
var extent := 0.0
var visible_count := 0

func stem(a: Vector3,b: Vector3,incoming: Vector3,outgoing: Vector3,r: float,tip: float,bark: Color,detail: bool):
	var length := a.distance_to(b)
	var sides := 9 if detail else 5
	var rings := 5 if detail else 2
	var tangent := (b-a).normalized()
	var normal := tangent.cross(Vector3.RIGHT if absf(tangent.x)<0.9 else Vector3.UP).normalized()
	var last := []
	for i in rings+1:
		var t := float(i)/rings
		var center := a.bezier_interpolate(a+incoming*length*0.36,b-outgoing*length*0.36,b,t)
		center.y -= length*0.055*minf(1.0,r*24)*(1.0-absf(tangent.y))*4*t*(1-t)
		var axis := incoming.lerp(outgoing,t).normalized()
		normal = (normal-axis*normal.dot(axis)).normalized()
		var ring := []
		var width := lerpf(r,tip,t)*(1.0+0.09*pow(1.0-t,5))
		for j in sides:
			ring.append(center+normal.rotated(axis,j*TAU/sides)*width*(1.0+0.045*sin(13*j)))
		if i>0:
			for j in sides:
				quad(last[j-1],last[j],ring[j],ring[j-1],bark.lightened(0.035*(j%3)))
		last=ring
	for j in sides:
		tri(last[j],last[j-1],b,bark.lightened(0.18))

func spray(seg: Dictionary,kind: int,idx: int,detail: bool):
	var a: Vector3 = seg.start
	var b: Vector3 = seg.end
	var axis := (b-a).normalized()
	var base := [0.31,0.38,0.42,0.36,0.145,0.115][kind] as float
	var tone := Color(GREENS[kind]).darkened(0.45*(1.0-seg.light/1000.0))
	var phase := idx*2.39996
	var arms := 3 if detail else 2
	for j in arms:
		var phi := phase+TAU*j/arms
		var root := b.lerp(a,0.12+j*0.29)
		var d := Arch.axis(axis,phi,54)
		d.y += -1.3 if kind==3 else (0.38 if kind!=0 else -0.2)
		var end := root+d.normalized()*base*(0.88+0.36*sin(phase+j))
		tube(root,end,base*0.015,base*0.004,Color("64512a"),3)
		if not detail:
			blade(root,end+d.normalized()*base*1.16,base*1.18,tone,phi,2)
			continue
		var n := 10
		for k in n:
			var t := float(k+1)/n
			var pivot := root.lerp(end,t)
			var v := Arch.axis(d.normalized(),k*2.39996+phi,65-32*t)
			v.y += -0.78 if kind==3 else 0.25
			var l := base*(0.62+0.28*sin(phase+2*k))
			var color := tone.lightened(0.055*t+0.07*(sin(phi+k)+1.0))
			var width := l*([0.22,0.62,0.51,0.23,0.52,0.40][kind] as float)
			blade(pivot,pivot+v.normalized()*l,width,color,phi+k,4)

func build(p: Dictionary,bare: bool,detail: bool,mode: int,tick: int,model: MeshInstance3D,mat: Material,cache: Dictionary):
	var main := {}
	for i in p.wood.size():
		var s: Dictionary = p.wood[i]
		if s.state!="gone" and s.parent>=0 and (not main.has(s.parent) or s.load>main[s.parent].load):
			main[s.parent]=s
	var parts := ceili(p.wood.size()/32.0)
	for j in model.get_child_count():
		model.get_child(j).visible = j<parts
	for j in parts:
		if j>=model.get_child_count():
			var node := MeshInstance3D.new()
			node.material_override = mat
			model.add_child(node)
		var first := j*32
		var last := mini(first+32,p.wood.size())
		var key := [p.kind,bare,detail,mode,tick if mode==1 else 0]
		for i in range(first,last):
			var seg: Dictionary = p.wood[i]
			key.append([seg.start,seg.end,seg.load,seg.state,seg.leaf,seg.light if mode==2 or seg.leaf else 0,seg.born])
			if main.has(i):
				key.append([main[i].end,main[i].load])
		var slot := [model.get_instance_id(),j]
		if not cache.has(slot) or cache[slot][0]!=key:
			var chunk = get_script().new()
			var part = chunk.section(p,bare,detail,mode,tick,main,first,last)
			cache[slot]=[key,part,chunk.height,chunk.extent,chunk.visible_count]
			model.get_child(j).mesh=part
		height=maxf(height,cache[slot][2])
		extent=maxf(extent,cache[slot][3])
		visible_count+=cache[slot][4]

func section(p: Dictionary,bare: bool,detail: bool,mode: int,tick: int,main: Dictionary,first: int,last: int) -> ArrayMesh:
	for i in range(first,last):
		var s: Dictionary = p.wood[i]
		if s.state=="gone":
			continue
		visible_count+=1
		var a: Vector3 = s.start
		var b: Vector3 = s.end
		var d := (b-a).normalized()
		var into := d
		var out := d
		var r := M.radius(s)*(1.05 if p.kind<4 else 0.45)
		var top := r*0.45
		if s.parent>=0:
			var parent: Dictionary = p.wood[s.parent]
			into = (d+(a-parent.start).normalized()*0.51).normalized()
		if main.has(i):
			out = (d+(main[i].end-b).normalized()*0.57).normalized()
			top = r*clampf(sqrt(float(main[i].load)/s.load),0.68,1.0)
		var bark := Color("64503b") if s.state=="live" else Color("a38e6d")
		if mode==1:
			bark=Color("0d8b63").lerp(Color("683d26"),minf(1,(tick-s.born)/10.0))
		elif mode==2:
			bark=Color("47495a").lerp(Color("db802a"),s.light/1000.0)
		tag=Vector2(0,0.96)
		if not detail and s.load<9:
			tube(a,b,r,top,bark,3)
		else:
			stem(a,b,into,out,r*(1.45 if s.parent<0 else 1.0),top,bark,detail)
		height=maxf(height,b.y)
		extent=maxf(extent,Vector2(b.x,b.z).length())
		if s.leaf and not bare and mode==0:
			spray(s,p.kind,i,detail)
	return mesh.commit() if visible_count>0 else null
