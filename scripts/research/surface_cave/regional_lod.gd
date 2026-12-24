extends RefCounted
## Levels use distance to the centre of this survey in its east/up/south frame.
## The distant surface is concentric around the landing site, not a second planet.
const Region = preload("res://scripts/research/surface_cave/regional_field.gd")
const ORBIT := 14500000.0
const LIMITS := [900.0,4500.0,48000.0]
const LABELS := ["1 м  ·  воксели","4 м  ·  уступы","16 м  ·  склон","сфера Earth"]
const STEPS := [1,4,16]


static func level(distance: float, previous: int) -> int:
	var lod := maxi(previous,0)
	while lod<3 and distance>LIMITS[lod]*1.07:
		lod += 1
	while lod>0 and distance<LIMITS[lod-1]*.93:
		lod -= 1
	return lod


# Sample the same top surface for the proxy meshes. Do not regenerate
# fractures or catchments at a coarser resolution.
static func proxy(f: Region, v: Region.Volume, step: int) -> Array:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var idx := PackedInt32Array()
	@warning_ignore("integer_division")
	var width := 384/step+1
	for z in range(-192,193,step):
		for x in range(-192,193,step):
			var p := (z+Region.R)*Region.N+x+Region.R
			var k := verts.size()
			var y := f.heights[p]
			if v:
				var top := v.high[p]
				var o := p*Region.H+top
				y = top+v.BOTTOM+(v.density[o]-127.5)/(v.density[o]-v.density[o+1])
				colors.append(v.paint[p])
			else:
				colors.append(Color(f.rock[p],f.strength[p],minf(1,f.fault[p]+f.crack[p]*.34),minf(1,f.channel[p]*.24)))
			verts.append(Vector3(x,y,z))
			if z>-192 and x>-192:
				idx.append_array(PackedInt32Array([k-width-1,k-width,k,k,k-1,k-width-1]))
	return f._mesh(verts,idx,colors)


# Stereographic rings have no latitude seam. The first row coincides with
# the outer 1300 m row of the survey. Close the last ring at the antipode.
static func globe(f: Region) -> Array:
	var frame := Region.Earth.new()
	frame.location = Region.SITE
	if not frame._setup(0):
		return []
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var idx := PackedInt32Array()
	var r := 1300.0
	var radius := frame.radius
	var center := frame.origin_world.length()
	const ROW := 384
	while r<radius*400:
		var prev := verts.size()
		for side in 4:
			for i in range(-48,48):
				var t := roundf(i*r/48)
				var x: float = [t,r,-t,-r][side]
				var z: float = [-r,t,r,-t][side]
				var s := (x*x+z*z)/(4*radius*radius)
				var local := Vector3(x/radius,1.0-s,z/radius)/(1.0+s)
				if not prev:
					local = Vector3(x,center,z).normalized()
				var direction := frame.east*local.x+frame.up*local.y-frame.north*local.z
				var sample: Dictionary = frame.rules.sample(direction,0)
				var point := local*(radius+float(sample.elevation_m))-Vector3.UP*center
				if not prev:
					point.x = x
					point.z = z
				var k := verts.size()
				verts.append(point)
				# Suppress sub-pixel biome noise across distant rings.
				var land := smoothstep(.22,.8,sample.land_mask)
				var dry := Color(.33,.35,.22).lerp(Color(.43,.42,.39),sample.mountain_mask)
				dry = dry.lerp(Color(.76,.81,.84),smoothstep(2800,5500,sample.elevation_m))
				var sea := Color(.05,.19,.34).lerp(Color(.02,.085,.19),smoothstep(0,5000,-sample.elevation_m))
				colors.append(sea.lerp(dry,land).lerp(sample.surface_color,.24))
				if prev:
					var next := prev+(k+1-prev)%ROW
					idx.append_array(PackedInt32Array([k-ROW,k,next,next,next-ROW,k-ROW]))
		r *= 1.026 if r<radius*3 else 1.09
	var pole := verts.size()
	verts.append(Vector3.DOWN*(radius+center))
	colors.append(frame.rules.sample(-frame.up,0).surface_color)
	for i in ROW:
		idx.append_array(PackedInt32Array([pole-ROW+i,pole,pole-ROW+(i+1)%ROW]))
	return f._mesh(verts,idx,colors)


static func cover(f: Region) -> Array:
	var ring: PackedVector3Array = f.backdrop[Mesh.ARRAY_VERTEX]
	var verts := PackedVector3Array()
	for i in range(ring.size()-768,ring.size(),2):
		verts.append(ring[i])
	var idx := PackedInt32Array()
	verts.append(Vector3.ZERO)
	for i in 384:
		idx.append_array(PackedInt32Array([384,i,(i+1)%384]))
	var colors := PackedColorArray()
	colors.resize(385)
	colors.fill(Color(.33,.34,.31))
	return f._mesh(verts,idx,colors)
