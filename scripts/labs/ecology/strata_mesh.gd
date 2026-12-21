extends "woodland_mesh.gd"
const W = preload("res://scripts/research/ecology/v2/living_patch/strata.gd")

static func surface(x: float,z: float) -> Vector3:
	return Vector3(x,W.elevation(x+128,z+128),z)

func relief() -> Mesh:
	for j in 128:
		for i in 128:
			var x := i*2-128
			var z := j*2-128
			var a := surface(x,z)
			var b := surface(x+2,z)
			var c := surface(x+2,z+2)
			var d := surface(x,z+2)
			var tone := Color("504937").lerp(Color("9e794c"),clampf(0.45+a.y/5.0,0,1))
			quad(a,b,c,d,tone)
			if i==0:
				skirt(a,d)
			if i==127:
				skirt(b,c)
			if j==0:
				skirt(a,b)
			if j==127:
				skirt(d,c)
	return mesh.commit()

func skirt(a: Vector3,b: Vector3):
	var bottom := Vector3(a.x,-6,a.z)
	var end := Vector3(b.x,-6,b.z)
	quad(a,b,b-Vector3.UP*0.7,a-Vector3.UP*0.7,Color("61452c"))
	quad(a-Vector3.UP*0.7,b-Vector3.UP*0.7,end,bottom,Color("392c23"))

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
		tube(Vector3.ZERO,b,0.042,0.013,Color("614b33"),3)
		var col := tone.lightened(0.08+0.07*cos(phase))
		var radius := 0.31+0.08*cos(phase)
		tube(b-Vector3.UP*0.23,b,0.05,radius,col.darkened(0.17),4)
		tube(b,b+Vector3.UP*0.22+dir*0.15,radius,0.04,col,4)
	return mesh.commit()

# Sectors lost through stress no longer support lateral clusters.
func crown(kind: int, gene: int, sectors: int, key: int) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed=key
	var wood := Color("645340")
	var leaf := Color(["48735d","8ba94c","a9b648","36654a","719945","518871"][kind])
	var apex := Vector3(gene*0.001,1.0,0)
	tube(Vector3.ZERO,apex,0.062,0.006,wood,6)
	for j in 33:
		var lane := j%8
		var phase := lane*PI/4+0.26*sin(key%100+j)
		var y := 0.25+j*0.019+0.052*sin(j*2.11+gene)
		var reach := (1.0-y) if kind in [0,3] else (0.53+0.22*sin(4*y))
		if j==32:
			y=0.91
			reach=0.07
		elif not (sectors & (1<<lane)):
			continue
		var ray := Vector3(cos(phase),0,sin(phase))
		var side := Vector3(ray.z,0,-ray.x)
		var a := apex*y
		var b := a+ray*reach*rng.randf_range(0.67,1.06)+Vector3.UP*0.07
		tube(a,b,0.018,0.004,wood,3)
		for k in 3:
			var c := b+side*(k-1)*0.18+Vector3.UP*rng.randf_range(0,0.07)
			tube(b,c,0.007,0.002,wood,3)
			var tint := leaf.lightened(0.13*y+rng.randf_range(-0.08,0.08))
			var r := rng.randf_range(0.11,0.26)
			tube(c-Vector3.UP*0.07,c,r*0.38,r,tint.darkened(0.1),5)
			tube(c,c+Vector3.UP*0.07,r,0.025,tint,5)
			for spray in 5:
				var phi := spray*2.4+phase
				var outward := Vector3(sin(phi),0,cos(phi))
				var across := Vector3(outward.z,0,-outward.x)*0.081
				var tip := c+outward*r*1.23+Vector3.UP*rng.randf_range(-0.04,0.09)
				var mid := c.lerp(tip,0.65)+Vector3.UP*0.055
				quad(c,mid+across,tip,mid-across,tint.lightened(0.11))
	return mesh.commit()
