extends "strata_mesh.gd"


static func surface(x: float,z: float) -> Vector3:
	var u := x+1000.0
	var v := z+1000.0
	var y := 10.5*sin(.0067*u+.0035*v)+7.5*cos(.0092*v-.0028*u)+3.7*sin(.018*u-.013*v)+.94*cos(.051*u+.027*v)
	return Vector3(x,y,z)

func relief() -> Mesh:
	for j in 250:
		for i in 250:
			var x := i*8-1000
			var z := j*8-1000
			var a := surface(x,z)
			var b := surface(x+8,z)
			var c := surface(x+8,z+8)
			var d := surface(x,z+8)
			var tone := Color("504937").lerp(Color("9e794c"),clampf(0.45+a.y/5.0,0,1))
			quad(a,b,c,d,tone)
			if i==0:
				bank_side(a,d)
			if i==249:
				bank_side(b,c)
			if j==0:
				bank_side(a,b)
			if j==249:
				bank_side(d,c)
	return mesh.commit()


# Sectors lost through stress no longer support lateral clusters.
func individual(kind: int, gene: int, limbs: PackedInt32Array, key: int, lean: Vector3, phase_tick: int, ripe: bool) -> Mesh:
	var rng := RandomNumberGenerator.new()
	var wood := Color("645340")
	var leaf := Color(["48735d","8ba94c","a9b648","36654a","719945","518871"][kind])
	var apex := Vector3(gene*0.001,1.0,0)+lean
	var elbow := apex*0.46+Vector3(gene*0.0012,0,sin(key)*0.05)
	tube(Vector3.ZERO,elbow,0.066,0.039,wood,6)
	tube(elbow,apex,0.039,0.006,wood,6)
	for j in 33:
		rng.seed=key+4*j
		var lane := j%8
		var phase := lane*PI/4+0.26*sin(key%100+j)
		var y := 0.25+j*0.019+0.052*sin(j*2.11+gene)
		var reach := (1.0-y) if kind in [0,3] else (0.53+0.22*sin(4*y))
		if j==32:
			y=0.91
			reach=0.07
		elif limbs[lane]==0:
			continue
		var ray := Vector3(cos(phase),0,sin(phase))
		var side := Vector3(ray.z,0,-ray.x)
		if j!=32:
			reach*=0.18+0.0082*limbs[lane]
		var a := elbow*y/0.46 if y<0.46 else elbow.lerp(apex,(y-0.46)/0.54)
		var b := a+ray*reach*rng.randf_range(0.67,1.06)+Vector3.UP*0.07
		var fork := a.lerp(b,0.52)+Vector3.UP*(0.014+gene*0.0005)
		tube(a,fork,0.019,0.01,wood,4)
		tube(fork,b,0.01,0.005,wood,3)
		for k in 3:
			rng.seed=key+4*j+k+1
			var length := 1.0 if k==1 or j==32 else ((limbs[8+lane]>>(8 if k==2 else 0))&255)*0.01
			if length<=0:
				continue
			var c := fork.lerp(b,length)+side*(k-1)*0.18*length+Vector3.UP*rng.randf_range(0,0.07)
			tube(fork if k!=1 else b,c,0.007,0.002,wood,3)
			if k!=1 and j!=32:
				for twig in 2:
					var bits := limbs[17+lane]>>((8 if k==2 else 0)+4*twig)
					var length_tip := (bits&15)/15.0
					if length_tip>0:
						var tip := c+(ray*0.16+side*(0.15 if twig else -0.15)+Vector3.UP*0.065)*length_tip
						tube(c,tip,0.004,0.001,wood,3)
			if kind not in [0,3] and phase_tick>=288:
				continue
			var tint := leaf.lightened(0.13*y+rng.randf_range(-0.08,0.08))
			if ripe and phase_tick>=160 and phase_tick<288 and k==1:
				tube(c-Vector3.UP*0.09,c,0.045,0.012,Color("e77835"),4)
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

func bank_side(a: Vector3,b: Vector3):
	quad(a,b,Vector3(b.x,-26,b.z),Vector3(a.x,-26,a.z),Color("694835"))

func cluster(tone: Color,column: bool) -> Mesh:
	for j in 7:
		var a := j*TAU/7
		var b := (j+1)*TAU/7
		var u := Vector3(cos(a),0.51+0.14*sin(3*a),sin(a))
		var v := Vector3(cos(b),0.51+0.14*sin(3*b),sin(b))
		tri(Vector3.UP*0.09,u,v,tone.darkened(0.15))
		tri(u,Vector3(0.26,1,0.15),v,tone.lightened(0.09+0.07*cos(a)+(0.0 if column else 0.08)))
	return mesh.commit()

func distant(tone: Color, column: bool, shrub_form: bool) -> Mesh:
	var y := 0.42 if column else 0.61
	var n := 4 if shrub_form else 6
	for j in n:
		var a := TAU*j/n
		var b := TAU*(j+1)/n
		var u := Vector3(cos(a),y,sin(a))
		var v := Vector3(cos(b),y,sin(b))
		var c := tone.lightened(0.045*sin(a*4))
		if shrub_form:
			tri(Vector3.UP*0.05,u,v,c.darkened(0.16))
			tri(u,Vector3(0.08,1,0),v,c)
		else:
			var lower_u := Vector3(u.x*0.56,0.21,u.z*0.56)
			var lower_v := Vector3(v.x*0.56,0.21,v.z*0.56)
			u.y+=0.066*sin(2*a)
			v.y+=0.066*sin(2*b)
			quad(lower_u,u,v,lower_v,c.darkened(0.12))
			var tip := Vector3(0.13,1.0,0.04)
			if column:
				tri(u,tip,v,c)
			else:
				var up := u.lerp(tip,0.25)+Vector3.UP*0.14
				var vp := v.lerp(tip,0.25)+Vector3.UP*0.14
				quad(u,up,vp,v,c)
				tri(up,tip,vp,c.lightened(0.08))
	return mesh.commit()

func flowers(kind: int) -> Mesh:
	var col := Color(["f4d98a","f4f1cd","e1bde1","b3cf74"][kind])
	for j in 18:
		var phi := j*2.399
		var center := Vector3(cos(phi)*(0.2+j*0.09),0.8+sin(j)*0.2,sin(phi)*(0.2+j*0.09))
		for k in 4:
			var a := phi+k*PI/2
			var dir := Vector3(cos(a),0,sin(a))
			var side := Vector3(-dir.z,0,dir.x)
			tri(center,center+dir*0.09+side*0.044+Vector3.UP*0.03,center+dir*0.09-side*0.044+Vector3.UP*0.03,col)
	return mesh.commit()
