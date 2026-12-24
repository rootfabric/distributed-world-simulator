extends RefCounted
const Earth = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
const Volume = preload("res://scripts/research/surface_cave/regional_volume.gd")
const N := Volume.N
const R := Volume.HALF
const H := Volume.H
const SITE := Vector2(-55.133,61.225)
const DEFAULT_SEED := 20260726
enum { SPACING, SCALE, STRENGTH, FAULTS, RAIN, RISE, EROSION, DAMAGE, SCREE, DIP }
const DEFAULTS := [10,108,68,75,98,18,82,80,85,9]
const RANGES := [[2,25],[45,220],[0,100],[0,150],[0,180],[2,24],[0,120],[0,100],[0,175],[-32,32]]
const NEIGHBORS := [-N,N,-1,1,-N-1,-N+1,N-1,N+1]
var heights := PackedFloat32Array()
var gravity := 0.0
var backdrop := []
var rock := PackedFloat32Array()
var strength := PackedFloat32Array()
var fault := PackedFloat32Array()
var channel := PackedFloat32Array()
var drainage := PackedFloat32Array()
var outlet_area := 0.0
var grade := PackedFloat32Array()
var crack := PackedFloat32Array()
var detail := PackedFloat32Array()
var settings: Array
var local_seed: int
var noise := FastNoiseLite.new()


func _height(f: Earth, x: int, z: int) -> float:
	var v := (f.origin_world+f.east*x-f.north*z).normalized()
	var h := float(f.rules.sample(v,0).elevation_m)
	return (v*(f.radius+h)-f.origin_world).dot(f.up)


func survey() -> bool:
	var f := Earth.new()
	f.location = SITE
	if not f._setup(0):
		return false
	gravity = f.gravity
	# Match the original two-metre survey, including its tangent projection.
	var grid := PackedFloat32Array()
	for z in range(-194,195,2):
		for x in range(-194,195,2):
			grid.append(_height(f,x,z))
	for j in N:
		for i in N:
			var p := ((i+1)>>1)+((j+1)>>1)*195
			var dx := 0.5 if i%2==0 else 0.0
			var dz := 0.5 if j%2==0 else 0.0
			heights.append(lerpf(lerpf(grid[p],grid[p+1],dx),lerpf(grid[p+195],grid[p+196],dx),dz))
	# Concentric, progressively coarser rings beyond the simulated square.
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	var count := 96
	for r in [176,191,192,196,204,216,232,256,288,336,400,480,576,688,816,960,1120,1300]:
		var prev := v.size()
		for side in 4:
			for i in range(-count,count):
				var t := roundi(float(i*r)/count)
				var x: int = [t,r,-t,-r][side]
				var z: int = [-r,t,r,-t][side]
				var y := _height(f,x,z)-maxf(0,.36+(192-r)*.60)
				var k := v.size()
				v.append(Vector3(x,y,z))
				if prev:
					var next := prev+(k+1-prev)%(8*count)
					idx.append_array(PackedInt32Array([k-8*count,k,next,next,next-8*count,k-8*count]))
	# The planet samples every second point of the outer ring.
	for k in range(v.size()-8*count+1,v.size(),2):
		v[k] = (v[k-1]+v[k+1 if k+1<v.size() else v.size()-8*count])*.5
	backdrop = _mesh(v,idx,PackedColorArray())
	return true


func prepare(number: int, params: Array) -> void:
	local_seed = number
	settings = params.duplicate()
	noise.seed = number
	noise.frequency = 1.0
	noise.fractal_octaves = 3
	for a in [rock,strength,fault,grade,crack,detail,channel,drainage]:
		a.resize(N*N)
	var dip := tan(deg_to_rad(settings[DIP]))
	var scale: float = settings[SCALE]
	var planes := FastNoiseLite.new()
	planes.noise_type = FastNoiseLite.TYPE_CELLULAR
	planes.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	planes.fractal_type = FastNoiseLite.FRACTAL_NONE
	planes.frequency = 1.0
	planes.seed = number
	for j in N:
		for i in N:
			var p := i+j*N
			var x := float(i-R)
			var z := float(j-R)
			var y := heights[p]
			var dx := heights[p+mini(16,N-1-i)]-heights[p-mini(i,16)]
			var dz := heights[p+N*mini(16,N-1-j)]-heights[p-N*mini(j,16)]
			grade[p] = Vector2(dx,dz).length()/32
			# A dipping resistant bed intersects the surveyed surface. Strike and
			# joints continue through the entire frame, independent of mesh size.
			var fold := noise.get_noise_2d(x/scale,z/scale)
			var bed := y-dip*z-0.08*x+fold*13
			var regional := noise.get_noise_2d(3+x/(scale*1.7),z/(scale*1.7))
			var grain := noise.get_noise_2d(x*.037,z*.037)
			var warp := noise.get_noise_2d(x*.019+12,z*.019)*5
			var seam := (1+planes.get_noise_2d((x+z*.43+warp)/64,z/93))*48
			var joint := (1+planes.get_noise_2d((x-z*.29+warp)/16,(z+x*.24)/9))*5
			fault[p] = smoothstep(5.0,0.0,seam)*settings[FAULTS]*.01
			crack[p] = smoothstep(.82,0.0,joint)*settings[FAULTS]*.01
			rock[p] = clampf(.5+regional*.49+fold*.43+.27*sin(bed*.205),0,1)
			strength[p] = clampf(.29+.58*rock[p]+.15*grain+.006*(settings[STRENGTH]-65),.06,1)
			detail[p] = grain
	_runoff()


# D8 routing on the unmodified Earth surface. Process each upstream cell
# before its receiver. Closed depressions retain their catchments.
func _runoff(width := N) -> void:
	var neighbors := [-width,width,-1,1,-width-1,-width+1,width-1,width+1]
	var dest := PackedInt32Array()
	var incoming := PackedByteArray()
	var queue := PackedInt32Array()
	dest.resize(width*width)
	dest.fill(-1)
	incoming.resize(width*width)
	drainage.fill(1)
	for j in range(1,width-1):
		for i in range(1,width-1):
			var p := i+j*width
			var best := 0.0
			for n in 8:
				var q: int = p+neighbors[n]
				var slope := (heights[p]-heights[q])*(1.0 if n<4 else .70710678)
				# Micro-relief steers ties away from long grid diagonals.
				# Only strictly downhill receivers are eligible.
				if slope<=0:
					continue
				slope += .56*(detail[p]-detail[q])+.055*(crack[q]-crack[p])
				if slope>best or dest[p]<0:
					best = slope
					dest[p] = q
			if dest[p]>=0:
				incoming[dest[p]] += 1
	for p in width*width:
		if incoming[p]==0:
			queue.append(p)
	outlet_area = 0
	var head := 0
	while head<queue.size():
		var p := queue[head]
		head += 1
		var q := dest[p]
		if q<0:
			outlet_area += drainage[p]
		else:
			drainage[q] += drainage[p]
			incoming[q] -= 1
			if not incoming[q]:
				queue.append(q)
	channel.fill(0)
	for p in width*width:
		if drainage[p]<180:
			continue
		var depth: float = log(drainage[p]/180)*settings[RAIN]*.009
		var radius := 1.4+depth*.86
		@warning_ignore("integer_division")
		var z := p/width
		var x := p%width
		var w := ceili(radius)
		for j in range(maxi(0,z-w),mini(width,z+w+1)):
			for i in range(maxi(0,x-w),mini(width,x+w+1)):
				var cut := depth*smoothstep(radius,0.0,Vector2(i-x,j-z).length())
				channel[j*width+i] = maxf(channel[j*width+i],cut)


func volume(eroded: bool) -> Volume:
	var field := Volume.new()
	var wear: float = settings[EROSION]*.01 if eroded else 0.0
	var dip := tan(deg_to_rad(settings[DIP]))
	for p in N*N:
		var x := p%N-R
		@warning_ignore("integer_division")
		var z := p/N-R
		var edge := smoothstep(0,19,192-maxi(absi(x),absi(z)))
		var exposure := smoothstep(.122,.306,grade[p])*edge
		var erosion := wear*edge*(1.35-strength[p])
		var scour := erosion*channel[p]
		var ground := heights[p]-scour
		var rise: float = settings[RISE]*exposure*(.49+.59*strength[p])
		var cut := erosion*(fault[p]*11.0+crack[p]*.98+.84*detail[p])+scour*1.6
		var cap := ground+maxf(0,rise-cut)
		var face := (rock[p]-.562)*32.0+(strength[p]-.57)*4.0-scour
		var lo := floori(ground)-Volume.BOTTOM
		var hi := floori(cap)-Volume.BOTTOM
		assert(lo>1 and hi<H-2)
		var base := p*H
		field.low[p] = lo
		field.high[p] = lo
		var top := lo
		for k in lo:
			field.density[base+k] = 255
		for k in range(lo,hi+2):
			var y := k+Volume.BOTTOM
			var bed := y-dip*z-.08*x
			var tier := floorf(bed*.41)
			var h := y-ground
			var notch := erosion*smoothstep(1.6,0.0,absf(h-2.8-detail[p]))*3.4
			var side := face+.74*sin(tier*2.77)+.09*h-notch
			side -= wear*crack[p]*(3.1+1.3*sin(bed*.82))
			var d := maxf(ground-y,minf(cap-y,side))
			field.density[base+k] = clampi(floori(128+d*127),0,255)
			if d>=0:
				top = k
		field.high[p] = top
		field.paint[p] = Color(clampf((top-lo)*.016+scour*.25,0,.88),
			clampf(1.0-.16*scour-.19*fault[p]*exposure,.48,1),1-strength[p])
	return field


func maps() -> Array:
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	var data := PackedColorArray()
	for j in range(1,N-1):
		for i in range(1,N-1):
			var p := i+j*N
			var k := v.size()
			v.append(Vector3(i-R,heights[p],j-R))
			data.append(Color(rock[p],strength[p],minf(1,fault[p]+crack[p]*.34),minf(1,channel[p]*.24)))
			if i>1 and j>1:
				idx.append_array(PackedInt32Array([k-N+1,k-N+2,k,k,k-1,k-N+1]))
	return _mesh(v,idx,data)


func _mesh(v: PackedVector3Array, idx: PackedInt32Array, data: PackedColorArray) -> Array:
	var mesh := []
	mesh.resize(Mesh.ARRAY_MAX)
	var norm := PackedVector3Array()
	norm.resize(v.size())
	for t in range(0,idx.size(),3):
		var a := idx[t]
		var b := idx[t+1]
		var c := idx[t+2]
		var n := (v[c]-v[a]).cross(v[b]-v[a])
		norm[a] += n
		norm[b] += n
		norm[c] += n
	for t in norm.size():
		norm[t] = norm[t].normalized()
	mesh[Mesh.ARRAY_VERTEX] = v
	mesh[Mesh.ARRAY_INDEX] = idx
	mesh[Mesh.ARRAY_NORMAL] = norm
	if not data.is_empty():
		mesh[Mesh.ARRAY_COLOR] = data
	return mesh
