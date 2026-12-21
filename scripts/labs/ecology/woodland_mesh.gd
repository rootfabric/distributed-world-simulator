extends "patch_mesh.gd"
const M = preload("res://scripts/research/ecology/v2/living_patch/meristem.gd")

# Grow reference skeletons with the individual model once, then express
# branch coordinates in units of the stand model's height and radius.
func specimen(kind: int,variant: int) -> Mesh:
	var s := M.garden([kind],710+variant*23+kind)
	for t in (10 if kind>=4 else 12):
		M.step(s)
	var plant: Dictionary = s.plants[0]
	var radius := 0.0
	var height := 0.0
	for w in plant.wood:
		radius=maxf(radius,Vector2(w.end.x,w.end.z).length())
		height=maxf(height,w.end.y)
	var scale := Vector3(0.86/radius,0.92/height,0.86/radius)
	var tone := Color(["477253","8ca84b","73924d","7c9342","547741","8fa04a"][kind])
	var index := 0
	for w in plant.wood:
		if w.state=="gone":
			continue
		var a: Vector3 = w.start*scale
		var b: Vector3 = w.end*scale
		var r := 0.007*sqrt(float(w.load))
		tube(a,b,r,r*0.74,Color("725338"),4 if w.load>10 else 3)
		if not w.leaf:
			continue
		index+=1
		var phase := index*2.39996
		var color := tone.lightened(0.10*b.y+0.055*sin(phase))
		var size := 0.20+0.08*sin(phase*3)
		if kind>=4:
			size*=0.87
		for k in 5:
			var angle := k*2.4+phase
			var delta := Vector3(cos(angle),0.23+0.26*sin(phase+k),sin(angle))*size
			var side := Vector3(-delta.z,0,delta.x)*0.58
			var tip := b+delta
			var low := b.lerp(tip,0.48)-Vector3.UP*0.028
			var high := low+Vector3.UP*0.086
			var tint := color.lightened(0.025*k)
			tri(b,low+side,high,tint.darkened(0.13))
			tri(b,high,low-side,tint)
			tri(high,low+side,tip,tint)
			tri(high,tip,low-side,tint.lightened(0.06))
	return mesh.commit()

func meadow(tufts := 96, blade_width := 0.081) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed=1789
	for j in tufts:
		var pos := Vector3(rng.randf_range(-2,2),0,rng.randf_range(-2,2))
		var col := Color("8d9c47").lerp(Color("dbc36c"),rng.randf()*0.65)
		var h := rng.randf_range(0.28,0.66)
		for k in 5:
			var phi := k*2.4+j
			var side := Vector3(sin(phi),0,-cos(phi))*blade_width
			var tip := pos+Vector3(cos(phi)*0.37,h*(1.0-0.09*k),sin(phi)*0.37)
			tri(pos-side,tip,pos+side,col.darkened(0.07*k))
		if j%7==0:
			var bud := pos+Vector3.UP*h*1.16
			tri(pos, bud, pos+Vector3.RIGHT*0.04,Color("697a3e"))
			tri(bud-Vector3.RIGHT*0.065,bud+Vector3.UP*0.12,bud+Vector3.RIGHT*0.065,Color("ffe699"))
	return mesh.commit()

func fallen() -> Mesh:
	tube(Vector3.ZERO,Vector3(1,0.07,0.02),0.043,0.02,Color("806344"),6)
	tube(Vector3(0.53,0.036,0),Vector3(0.8,0.14,0.16),0.021,0.008,Color("67513e"),4)
	return mesh.commit()
