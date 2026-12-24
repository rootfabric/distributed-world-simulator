extends RefCounted
## Unit cube -> sphere. All addressing is Earth fixed, including the polar caps.
## A key is (face, depth, column, row). Depth DETAIL reuses its parent's footprint.
const Watershed = preload("res://scripts/research/surface_cave/stream_watershed.gd")
const Rules = preload("res://scripts/world/planetary/earth_rule_pipeline.gd")
const R := 6371000.0
const LAST := 17
const DETAIL := LAST+1
const S := 12
const W := S+1
# One preview vertex per two voxel cells at the final heightfield LOD.
const PREVIEW := 3*S
const AXES := [Vector3.UP,Vector3.DOWN,Vector3.RIGHT,Vector3.LEFT,Vector3.BACK,Vector3.FORWARD]
const TANGENTS := [Vector3.RIGHT,Vector3.RIGHT,Vector3.BACK,Vector3.FORWARD,Vector3.LEFT,Vector3.RIGHT]
var rules := Rules.new()
var noise := FastNoiseLite.new()
var natural := true
var watershed: Watershed


func setup(rocks := true, erosion := false, number := -1) -> bool:
	if not rules.setup():
		return false
	natural = rocks
	noise.seed = rules.seed if number<0 else number
	watershed = Watershed.new(rules,noise.seed) if erosion else null
	noise.frequency = 1.0
	noise.fractal_octaves = 3
	return true


static func direction(key: Vector4i, u: float, v: float) -> Vector3:
	var n: Vector3 = AXES[key.x]
	var x: Vector3 = TANGENTS[key.x]
	var step := (PI*.5)/(1<<mini(key.y,LAST))
	return (n+x*tan((key.z+u)*step-PI*.25)+x.cross(n)*tan((key.w+v)*step-PI*.25)).normalized()


static func location(coords: Vector2) -> Vector3:
	var lat := deg_to_rad(coords.x)
	var lon := deg_to_rad(coords.y)
	return Vector3(cos(lat)*cos(lon),sin(lat),cos(lat)*sin(lon))


static func coordinates(up: Vector3) -> Vector2:
	return Vector2(rad_to_deg(asin(clampf(up.y,-1,1))),rad_to_deg(atan2(up.z,up.x)))


static func basis(up: Vector3) -> Basis:
	var east := Vector3.UP.cross(up)
	if east.length_squared()<1e-14:
		east = Vector3.RIGHT
	east = east.normalized()
	return Basis(east,up,east.cross(up))


static func span(level: int) -> float:
	return R*PI*.5/(1<<mini(level,LAST))


static func children(key: Vector4i) -> Array:
	if key.y==LAST:
		return [Vector4i(key.x,DETAIL,key.z,key.w)]
	var first := Vector4i(key.x,key.y+1,key.z*2,key.w*2)
	return [first,first+Vector4i(0,0,1,0),first+Vector4i(0,0,0,1),first+Vector4i(0,0,1,1)]


static func height(sample: Dictionary) -> float:
	return 0.0 if sample.water_kind==1 else float(sample.elevation_m)


# Evaluate the actual triangle rendered by the coarser mesh, including the
# diagonal. All children therefore begin on their parent, even on the sphere.
static func parent_point(points: PackedVector3Array, u: float, v: float, cells := S) -> Vector3:
	var width := cells+1
	var x := clampf(u*cells,0,cells)
	var y := clampf(v*cells,0,cells)
	var i := mini(cells-1,floori(x))
	var j := mini(cells-1,floori(y))
	var k := j*width+i
	x -= i
	y -= j
	return points[k]*(1-maxf(x,y))+points[k+width+1]*minf(x,y)+points[k+(1 if x>y else width)]*absf(x-y)


# Geological potential is sampled in metres in the planet frame. Neither
# tile identity nor the current camera position enters these noise fields.
func surface(d: Vector3, level := LAST) -> float:
	d = d.normalized()
	var site := rules.sample(d)
	return watershed.sample(d,site,level).x if watershed else height(site)


func geology(d: Vector3, y: float, grade: float, potential := 1.0) -> Vector4:
	var p := d*R
	var fold := noise.get_noise_3dv(p*.008)
	var warp := noise.get_noise_3dv(p*.028)
	var bed := y*.165+fold*2.1+p.dot(Vector3(.021,-.012,.017))
	var rock := fold*1.45+.38*sin(bed)+warp*.31
	var fault := smoothstep(.067,0,absf(noise.get_noise_3dv(p*.013+Vector3.ONE*37)))
	var crack := smoothstep(.084,0,absf(noise.get_noise_3dv(p*.067)))
	var exposure := smoothstep(.09,.33,grade)
	var rise := exposure*(13.5+5.0*fold+2.5*warp-6.0*fault)
	if natural:
		# Intersect two unrelated joint families. Broken edges persist in
		# the height mesh and become real cuts in the voxel volume.
		var joint := noise.get_noise_3dv(p*.031+Vector3(-28,6,1))
		var split := smoothstep(.080,.008,absf(joint+.065*warp))
		rock = 1.47*fold+.33*warp+.15*joint
		crack = maxf(crack*.68,split)
		rise = maxf(0,rise-1.5*exposure*split)
	return Vector4(rock,rise*potential,fault,crack)


# Use the same barycentric weights for the lighting attributes. This
# avoids replacing an entire patch of biome colour at the split frame.
static func parent_tint(colors: PackedColorArray, u: float, v: float, cells := S) -> Color:
	var width := cells+1
	var x := clampf(u*cells,0,cells)
	var y := clampf(v*cells,0,cells)
	var i := mini(cells-1,floori(x))
	var j := mini(cells-1,floori(y))
	var k := j*width+i
	x -= i
	y -= j
	return colors[k]*(1-maxf(x,y))+colors[k+width+1]*minf(x,y)+colors[k+(1 if x>y else width)]*absf(x-y)


# A single-valued approximation of the fractured cap. The surface
# preview and the regular part of the dual grid use the same joint mask.
func profile(geo: Vector4, cut := 0.0) -> float:
	# Sub-metre partings cannot be resolved by the two-metre preview.
	# Reduce their amplitude and integrate the cliff threshold over a
	# wider interval so a single sample cannot turn into a tall spike.
	var cap := maxf(0,geo.y-2.1*cut-geo.w*1.65)
	var joint := geo.x-.1*geo.z
	if natural:
		joint += .008*cap-.12*geo.w-.10*geo.z
	return cap*smoothstep(-.30,.40,joint)


func _gradient(d: Vector3, spacing: float, level: int) -> Vector3:
	var frame := basis(d)
	var east := frame.x*spacing/R
	var south := frame.z*spacing/R
	var dx := surface(d+east,level)-surface(d-east,level)
	var dz := surface(d+south,level)-surface(d-south,level)
	return (frame.x*dx+frame.z*dz)/(2*spacing)


# Both sides of a rotated cube seam have the same geographic frame.
# Reuse the coarse gradient instead of calling the planet sampler for
# each extra vertex of the preview rim.
func _rim_normal(d: Vector3, h: float, field: Vector3, gradient: Vector3, spacing: float) -> Vector3:
	var n := d-gradient
	if field.y>.09 and field.x>0:
		var frame := basis(d)
		for axis: Vector3 in [frame.x,frame.z]:
			var step := axis*spacing/R
			var dh := gradient.dot(axis)*spacing
			var a := profile(geology((d-step).normalized(),h-dh,field.y,field.x))
			var b := profile(geology((d+step).normalized(),h+dh,field.y,field.x))
			n -= axis*((b-a)/(2*spacing))
	return n.normalized()


func build(key: Vector4i, parent: Dictionary) -> Dictionary:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var initial := PackedColorArray()
	var start_normals := PackedVector3Array()
	var raw := PackedFloat32Array()
	var potential := PackedVector3Array()
	var indices := PackedInt32Array()
	var offset := PackedFloat32Array()
	var uv := PackedVector2Array()
	var spacing := span(key.y)/S
	var origin := direction(key,.5,.5)*R
	var wet := 0
	var shared := {}
	for j in W:
		for i in W:
			var d := direction(key,float(i)/S,float(j)/S)
			var sample := rules.sample(d)
			var field := watershed.sample(d,sample,key.y) if watershed else Vector3(height(sample),0,1)
			var h := field.x
			potential.append(Vector3(field.z,0,0))
			raw.append(h)
			var color: Color = sample.surface_color
			var distant := Color(.16,.24,.09).lerp(Color(.26,.235,.194),sample.mountain_mask)
			distant = distant.lerp(Color(.64,.70,.76),smoothstep(2850,5370,h))
			color = color.lerp(distant,.80)
			if sample.water_kind!=0:
				wet += 1
				color = Color(.03,.16,.29,0)
			else:
				if watershed:
					var rain := smoothstep(.20,.78,sample.moisture)
					var broad := watershed.noise.get_noise_3dv(d*R/710.0)
					var lowland := smoothstep(.45,.95,sample.plains_mask)
					var field_color := Color(.43,.335,.16).lerp(Color(.102,.205,.084),rain)
					field_color = field_color.lerp(Color(.57,.465,.205),lowland*smoothstep(-.20,.26,broad))
					field_color = field_color.lerp(Color(.024,.078,.049),smoothstep(.01,.45,field.y))
					color = color.lerp(field_color,smoothstep(9,12,key.y)*(1.0-smoothstep(2200,4300,h)))
				color.a = 1.0
			colors.append(color)
			points.append(d*(R+h))
	# Preserve the geographic sample count for the base surface. The
	# denser rock preview only interpolates the substrate and its grade.
	var cells := PREVIEW if key.y==LAST else S
	var width := cells+1
	var gradients := PackedVector3Array()
	if key.y==LAST:
		gradients.resize(W*W)
		for j in W:
			for i in W:
				var k := j*W+i
				if colors[k].a==0: continue
				var d := points[k].normalized()
				var slope: float
				if i==0 or i==S or j==0 or j==S:
					gradients[k] = _gradient(d,spacing,key.y)
					slope = gradients[k].length()
				else:
					var right := points[k+1]-points[k-1]
					var back := points[k+W]-points[k-W]
					var normal := back.cross(right).normalized()
					slope = normal.slide(d).length()/maxf(.01,absf(normal.dot(d)))
				potential[k].y = slope
		var substrate := points
		var field := potential
		var base_colors := colors
		points = PackedVector3Array()
		potential = PackedVector3Array()
		colors = PackedColorArray()
		raw = PackedFloat32Array()
		for j in width:
			for i in width:
				var u := float(i)/cells
				var v := float(j)/cells
				var p := parent_point(substrate,u,v)
				points.append(p)
				raw.append(p.length()-R)
				potential.append(parent_point(field,u,v))
				colors.append(parent_tint(base_colors,u,v))
		spacing = span(key.y)/cells
	for j in width:
		for i in width:
			var k := i+j*width
			var u := float(i)/cells
			var v := float(j)/cells
			uv.append(Vector2(u,v))
			var d := points[k].normalized()
			var exposure := 0.0
			var border_point := i==0 or i==cells or j==0 or j==cells
			if colors[k].a==0 and border_point:
				shared[k] = d
			if (key.y>=14 or (watershed and key.y>=11)) and colors[k].a>0:
				var slope := potential[k].y
				if key.y==LAST:
					if border_point:
						var grad := parent_point(gradients,u,v)
						shared[k] = _rim_normal(d,raw[k],potential[k],grad,spacing)
				elif border_point:
					var grad := _gradient(d,spacing,key.y)
					slope = grad.length()
					shared[k] = (d-grad).normalized()
				else:
					var dx := raw[k+1]-raw[k-1]
					var dz := raw[k+width]-raw[k-width]
					slope = Vector2(dx,dz).length()/(2*spacing)
				var rock := geology(d,raw[k],slope,potential[k].x)
				var rise := profile(rock) if key.y==LAST else rock.y*smoothstep(-.08,.14,rock.x-.1*rock.z)*smoothstep(14,17,key.y)
				points[k] += d*rise
				if key.y==LAST: exposure = rise*.025
			var delta := Vector3.ZERO
			if key.y>0:
				var a := (u+(key.z&1))*.5
				var b := (v+(key.w&1))*.5
				delta = parent_point(parent.points,a,b)-points[k]
				start_normals.append(parent_point(parent.mesh[Mesh.ARRAY_NORMAL],a,b))
				initial.append(parent_tint(parent.mesh[Mesh.ARRAY_COLOR],a,b))
			else:
				start_normals.append(d)
				initial.append(colors[k])
			offset.append_array(PackedFloat32Array([delta.x,delta.y,delta.z,exposure]))
			if i>0 and j>0:
				indices.append_array(PackedInt32Array([k-width-1,k-width,k,k,k-1,k-width-1]))
	for j in width:
		for i in width:
			var k := i+j*width
			var right := points[k+mini(1,cells-i)]-points[k-mini(1,i)]
			var back := points[k+mini(1,cells-j)*width]-points[k-mini(1,j)*width]
			normals.append(shared.get(k,back.cross(right).normalized()))
	var verts := PackedVector3Array()
	for p in points:
		verts.append(p-origin)
	# A narrow skirt hides T junctions while adjacent levels morph independently.
	var border := []
	for i in cells: border.append(i)
	for i in cells: border.append(cells+i*width)
	for i in cells: border.append(width*width-1-i)
	for i in cells: border.append((cells-i)*width)
	var drop := minf(12000,spacing*1.25+18)
	for m in border.size():
		var a: int = border[m]
		var b: int = border[(m+1)%border.size()]
		var c := width*width+m
		var e := width*width+(m+1)%border.size()
		verts.append(verts[a]-points[a].normalized()*drop)
		uv.append(uv[a])
		normals.append(normals[a])
		colors.append(colors[a])
		initial.append(initial[a])
		start_normals.append(start_normals[a])
		offset.append_array(offset.slice(4*a,4*a+4))
		indices.append_array(PackedInt32Array([a,b,e,e,c,a]))
	var mesh := arrays(verts,normals,colors,indices,offset,start_normals,initial)
	mesh[Mesh.ARRAY_TEX_UV] = uv
	return {"key":key,"origin":origin,"points":points,"raw":raw,"potential":potential,"wet":wet,"mesh":mesh}


static func arrays(verts: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray,
		indices: PackedInt32Array, offset: PackedFloat32Array,
		from_normal: PackedVector3Array, from_tint: PackedColorArray,
		from_bare := PackedFloat32Array()) -> Array:
	var mesh := []
	mesh.resize(Mesh.ARRAY_MAX)
	mesh[Mesh.ARRAY_VERTEX] = verts
	mesh[Mesh.ARRAY_NORMAL] = normals
	mesh[Mesh.ARRAY_COLOR] = colors
	mesh[Mesh.ARRAY_INDEX] = indices
	mesh[Mesh.ARRAY_CUSTOM0] = offset
	var old := PackedFloat32Array()
	old.resize(4*from_normal.size())
	for i in from_normal.size():
		old[4*i] = from_normal[i].x
		old[4*i+1] = from_normal[i].y
		old[4*i+2] = from_normal[i].z
		if not from_bare.is_empty(): old[4*i+3] = from_bare[i]
	mesh[Mesh.ARRAY_CUSTOM1] = old
	mesh[Mesh.ARRAY_CUSTOM2] = from_tint.to_byte_array().to_float32_array()
	return mesh
