extends RefCounted
## Render only. Each blade, axis, fruit and absorbing axis has one BodyGraph source.
const Arch = preload("res://scripts/research/ecology/v2/living_patch/architecture.gd")
var mesh := SurfaceTool.new()
var tag := Vector2.ZERO

func _init() -> void:
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)

func tri(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	var normal := (b-a).cross(c-a).normalized()
	if normal.y < 0:
		normal = -normal
	mesh.set_normal(normal)
	mesh.set_color(color)
	mesh.set_uv(tag)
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

func blade(a: Vector3, b: Vector3, width: float, color: Color, phase: float, steps: int) -> void:
	var d := b-a
	var l := d.length()
	var side := d.cross(Vector3.UP).normalized().rotated(d.normalized(),sin(phase)*0.52)
	var up := side.cross(d).normalized()
	var mid := a
	var left := a
	var right := a
	for j in range(1, steps+1):
		var t := float(j) / steps
		var arch := sin(PI*t)
		var next := a + d*t + up*arch*l*0.155 + side*arch*l*0.055*cos(phase)
		var span := width * 0.56 * pow(maxf(0,arch),0.8) * (1.18 - t*0.36)
		var wing := side.rotated(d.normalized(), 0.55*(t-0.5)) * span
		var low := next - up*span*0.29
		var tint := color.lightened(0.095*t)
		quad(mid,left,low-wing,next,tint)
		quad(mid,next,low+wing,right,tint.darkened(0.14))
		if steps > 3:
			var v := up * 0.0005
			quad(mid+v, mid+side*0.0015+v, next+side*0.001+v, next+v, tint.lightened(0.3))
		mid = next
		left = low-wing
		right = low+wing

func flower(center: Vector3, angle: float, color: Color) -> void:
	var axis := Vector3.UP.rotated(Vector3.RIGHT,0.45*sin(angle))
	for j in 6:
		var direction := Vector3.RIGHT.rotated(axis, angle + j*TAU/6)
		var side := direction.cross(axis)*0.013
		var end := center + direction*0.031 + axis*0.008
		quad(center, end*0.7+center*0.3+side, end+direction*0.012, end*0.7+center*0.3-side, color)
	tube(center, center+axis*0.014, 0.014,0.006,Color("ffb422"))

func plant(m: Dictionary, g: Dictionary, style: int, detail: bool) -> ArrayMesh:
	var green := Color("629635").lerp(Color("135644"),clampf((g.width-15)/98.0,0,1))
	var petals := Color("fff5c3").lerp(Color("fa9169"),clampf((g.rise-70)/285.0,0,1))
	var grove: bool = g.version==2
	var count := 0
	for part in m.body:
		count += 1
		if part.role == "attachment":
			continue
		var a := Arch.xyz(part.start_mm)*0.001
		var b := Arch.xyz(part.end_mm)*0.001
		var root: bool = part.role == "absorber"
		tag = Vector2(float(root),float(count)/m.body.size())
		var tone := Color("c9985a") if root else Color("70783b")
		var angle := count * 2.39996
		if style == 1:
			tube(a,b,0.007,0.005,Color("9fdc86") if part.role == "collector" else tone,3)
		elif part.role == "collector":
			var tint := green.lightened(0.07*(1+sin(angle)) + 0.055*b.y*(0.13 if grove else 1.0))
			if grove and g.habit<4:
				tint = Color("26552c").lerp(Color("829f37"),0.34+0.16*sin(angle)+0.2*(g.habit%2))
				var span := 0.52 if g.habit<2 else 0.17
				for j in 5:
					var offset := Vector3(cos(angle+j*1.26),sin(angle+j),sin(angle+j*1.26))*span
					blade(a,b+offset,span*0.85,tint,angle+j,5 if detail else 3)
			else:
				blade(a,b,g.width*0.001,tint,angle,9 if detail else 5)
		elif part.role == "reproductive":
			tube(a,b,0.004,0.002,green,4)
			flower(b,angle,petals)
		else:
			var radius: float = part.radius_mm * (0.0042 if root else 0.0028)
			if grove:
				radius *= 2.5 if g.habit<2 else 1.5
				tone = Color("805938")
			var mid := (a+b)*0.5 + Vector3(cos(angle),0,sin(angle))*a.distance_to(b)*0.056
			tube(a,mid,radius, radius*0.83,tone)
			tube(mid,b,radius*0.83,radius*0.58,tone)
	if m.stage == 0:
		tube(Vector3.ZERO,Vector3.UP*0.045,0.023,0.013,Color("d7ad6b"))
	return mesh.commit()

static func terrain_height(x: float,z: float) -> float:
	return -0.018 + 0.015*sin(x*11.0 + z*4.0)*cos(z*9.0) + 0.007*sin(x*40.0 + z*26.0)

func ground() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7021
	for i in 80:
		for j in 80:
			var x := -4.0 + i*0.1
			var z := -4.0 + j*0.1
			var a := Vector3(x,terrain_height(x,z),z)
			var b := Vector3(x+0.1,terrain_height(x+0.1,z),z)
			var c := Vector3(x+0.1,terrain_height(x+0.1,z+0.1),z+0.1)
			var d := Vector3(x,terrain_height(x,z+0.1),z+0.1)
			var blend := clampf((x+4)*0.13 + sin(z*2+x)*0.12,0,1)
			var soil := Color("946d4f").lerp(Color("454531"),blend).darkened(rng.randf()*0.042)
			quad(a,b,c,d,soil)
			if rng.randf() < 0.14:
				var r := rng.randf_range(0.009,0.047)
				tube(a-Vector3.UP*0.007,a+Vector3.UP*r*0.62,r,r*0.45,soil.lightened(0.16))
	for j in 4:
		var a := Vector3(-4,0,-4).rotated(Vector3.UP,j*PI/2)
		var b := a.rotated(Vector3.UP,PI/2)
		var levels := [0.0, -0.13,-0.39,-0.62]
		for k in 3:
			var upper: Vector3 = Vector3.UP*levels[k]
			var lower: Vector3 = Vector3.UP*levels[k+1]
			quad(a+upper,b+upper,b+lower,a+lower,[Color("58432c"),Color("775335"),Color("463628")][k])
	return mesh.commit()
