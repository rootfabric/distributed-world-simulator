extends RefCounted
const Grid = preload("res://scripts/research/surface_cave/stream_grid.gd")
const Region = preload("res://scripts/research/surface_cave/regional_field.gd")
const Failure = preload("res://scripts/research/surface_cave/regional_failure.gd")
const V = Region.Volume
const CELLS := Grid.PREVIEW*2
const COLLAR := 2
const N := CELLS+2
const HALF := CELLS/2
var frame := Basis.IDENTITY
var origin := Vector3.ZERO
var datum := 0.0
var plane := PackedVector3Array()
var ground := PackedVector3Array()
var coarse := PackedVector3Array()
var key: Vector4i
var bins := PackedByteArray()
var perimeter := PackedInt32Array()
const BLOCKS := 8


func build(grid: Grid, id: Vector4i, parent: Dictionary) -> Dictionary:
	key = id
	origin = parent.origin
	frame = Grid.basis(origin.normalized())
	datum = parent.raw[Grid.PREVIEW/2*(Grid.PREVIEW+1)+Grid.PREVIEW/2]
	coarse = parent.points
	for i in coarse.size():
		var d := coarse[i].normalized()
		ground.append(d*(Grid.R+parent.raw[i]))
		plane.append(d*Grid.R)
	var region := Region.new()
	region.local_seed = hash([grid.noise.seed,key])
	region.settings = Region.DEFAULTS.duplicate()
	region.gravity = 9.80665
	var forms := PackedVector4Array()
	for a in [region.heights,region.detail,region.crack,region.channel,region.drainage,region.strength]:
		a.resize(N*N)
	for j in N:
		for i in N:
			var p := j*N+i
			var u := clampf((i-.5)/CELLS,0,1)
			var v := clampf((j-.5)/CELLS,0,1)
			var pt := Grid.parent_point(ground,u,v,Grid.PREVIEW)
			var h := pt.length()-Grid.R
			region.heights[p] = h-datum
			# The grade comes from a centred stencil in the shared
			# substrate, independent of distance to the tile boundary.
			var field := Grid.parent_point(parent.potential,u,v,Grid.PREVIEW)
			var geo := grid.geology(pt.normalized(),h,field.y,field.x)
			var color := Grid.parent_tint(parent.mesh[Mesh.ARRAY_COLOR],u,v,Grid.PREVIEW)
			if color.a==0:
				geo = Vector4.ZERO
			forms.append(geo)
			region.detail[p] = geo.x
			region.crack[p] = geo.w
			region.strength[p] = clampf(.54+geo.x*.26-.28*geo.z,.08,1)
	region._runoff(N)
	var volume := V.new(N)
	for j in N:
		for i in N:
			var p := j*N+i
			var margin := mini(mini(i,j),mini(N-1-i,N-1-j))
			_column(volume,p,forms[p],region,margin,grid)
	var fall := Failure.new()
	var roots := Failure.anchor(volume)
	fall.release(region,volume,roots,2,9)
	_settle_ledges(volume,roots)
	var data := volume.extract(COLLAR)
	_weather(data)
	var mesh := _project(data,parent)
	for piece in fall.pieces:
		var pt: Vector3 = piece.pose.origin
		var u := (pt.x+.5+HALF)/CELLS
		var v := (pt.z+.5+HALF)/CELLS
		var foot := Grid.parent_point(plane,u,v,Grid.PREVIEW)
		var raw := Grid.parent_point(ground,u,v,Grid.PREVIEW).length()-Grid.R-datum
		piece.pose.origin = foot.normalized()*(Grid.R+datum+pt.y+raw-clampf(raw,-73,39))-origin
		_orient_fragment(piece,u,v,foot)
	var gravel := _scree(mesh,region.local_seed)
	var faces := []
	for i in BLOCKS*BLOCKS:
		faces.append(PackedVector3Array())
	var verts: PackedVector3Array = mesh[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = mesh[Mesh.ARRAY_INDEX]
	# A single concave shape cooks synchronously when it enters the
	# physics space. Partition triangles once, then commit on a frame budget.
	for i in range(0,indices.size(),3):
		var slot := bins[indices[i]]
		faces[slot].append(verts[indices[i]])
		faces[slot].append(verts[indices[i+1]])
		faces[slot].append(verts[indices[i+2]])
	var shapes := []
	for batch in faces:
		if not batch.is_empty():
			shapes.append(batch)
	_skirt(mesh)
	return {"key":key,"origin":origin,"mesh":mesh,"shapes":shapes,"pieces":fall.pieces,"gravel":gravel,
		"tested":fall.tested,"mass":fall.mass,"frame":frame}


# Release vectors use column and row coordinates, not the geographic frame.
# Keep projection shear for velocity, but give the rigid body a pure rotation.
func _orient_fragment(piece: Dictionary, u: float, v: float, foot: Vector3) -> void:
	var up := foot.normalized()
	var dx := (Grid.parent_point(plane,u+1.0/CELLS,v,Grid.PREVIEW)-foot).slide(up)
	var dz := (Grid.parent_point(plane,u,v+1.0/CELLS,Grid.PREVIEW)-foot).slide(up)
	var outward: Vector3 = piece.v
	piece.pose.basis = Basis(dx.normalized(),up,dx.normalized().cross(up))
	piece.v = (dx*outward.x+dz*outward.z).normalized()*outward.length()


# A path through other hanging cells is not a buttress. Once the
# fracture solver has released loose pieces, keep only compact lips
# directly backed by a rooted column with an open downhill side.
# Read the original roots/heights throughout so scan order cannot
# turn a one-cell overhang into a chain or close an adjacent outlet.
func _settle_ledges(volume: V, roots: PackedInt32Array) -> void:
	var high := volume.high.duplicate()
	for p in roots.size():
		var rock := roots[p]
		var top := high[p]
		if top<=rock: continue
		var start := p*V.H
		var bottom := top
		while volume.solid(start+bottom-1): bottom -= 1
		var gap := bottom-rock-1
		var thickness := top-bottom+1
		var exposed_lip := false
		# The regular collar has no cavities, including at the four corners.
		for step in [-1,1,-N,N]:
			if roots[p+step]>=top and high[p-step]<bottom-1:
				exposed_lip = true
				break
		if exposed_lip and gap>=2 and gap<=3 and thickness>=2 and thickness<=4:
			for k in range(rock+1,bottom):
				volume.density[start+k] = 0
			continue
		if gap<=2 and thickness>=2:
			# A shallow recess beneath a heavy block weathers into a solid toe.
			for k in range(rock+1,bottom):
				volume.density[start+k] = 255
		else:
			for k in range(rock+1,top+1):
				volume.density[start+k] = 0
			volume.high[p] = rock
			volume.paint[p].r = clampf((rock-volume.low[p])*.025,0,.78)


func _column(volume: V, p: int, geo: Vector4, region: Region, margin: int, grid: Grid) -> void:
	# On exceptional steep slopes use a per-column vertical datum. Warp it
	# back in _project, so arbitrary mountain elevations cannot exhaust the slab.
	var base := clampf(region.heights[p],-73,39)
	var edge := smoothstep(1,5,margin)
	var cut := region.channel[p]*(1.34-region.strength[p])*edge if geo.y>0 else 0.0
	var floor_y := base-cut
	var cap := floor_y+maxf(0,geo.y-2.1*cut-geo.w*(2.45 if grid.natural else 1.7))
	# Let notches return gradually with the local fracture field. A hard
	# switch here would move the straight wall two cells into the tile.
	var profile := floor_y+grid.profile(geo,cut)
	var relief := smoothstep(COLLAR,3.75+.55*geo.x,margin)
	var first := floori(floor_y)-V.BOTTOM
	# A narrow joint cuts the interior more deeply than the filtered
	# rim. Sample through both profiles and one level of air above.
	var last := floori(maxf(cap,profile) if relief<1 else cap)-V.BOTTOM
	var start := p*V.H
	volume.low[p] = first
	volume.high[p] = first
	for k in first:
		volume.density[start+k] = 255
	for k in range(first,last+2):
		var y := k+V.BOTTOM
		var h := y-floor_y
		var face: float
		if grid.natural:
			var level := datum+y+geo.x*2.3-geo.z*.6
			var lens := grid.noise.get_noise_2d(level*.19,geo.x*.52+17.0)
			var slab := grid.noise.get_noise_2d(level*.053,geo.x+.35)
			# Blend toward the geographic profile on the way up. Wider
			# bases carry the rock and only weak strata form recesses.
			var weak := smoothstep(.02,.48,slab+.38*geo.z)
			var notch := smoothstep(2.3,0,absf(h-3.5-1.8*slab))
			var ledge := .52*lens+.46*slab
			face = 1.95*geo.x+ledge+.40*(profile-y)+.42
			face -= (.48+2.72*weak)*notch+geo.w*(1.05+.32*lens)+geo.z*.77
		else:
			var bed := floorf((y+datum)*.39)
			var notch := smoothstep(2,0,absf(h-2.7-geo.x))
			face = 9.0*geo.x+.78*sin(bed*2.73)+.11*h-2.9*notch
			face -= geo.w*(2.8+1.4*sin(y*.7))+geo.z*2.1
		var d := maxf(floor_y-y,minf(cap-y,face))
		if relief<1.0:
			d = lerpf(profile-y,d,relief)
		volume.density[start+k] = clampi(floori(128+d*127),0,255)
		if d>=0:
			volume.high[p] = k
	volume.paint[p] = Color(clampf((volume.high[p]-first)*.025+cut*.24,0,.78),1,1-region.strength[p])


# Round single-cell teeth on the extracted rock before projection and
# collider construction. Leave the shared rim and its first row fixed.
func _weather(data: Array) -> void:
	var pts: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var sums := PackedVector3Array()
	var counts := PackedInt32Array()
	sums.resize(pts.size())
	counts.resize(pts.size())
	for i in range(0,idx.size(),3):
		var a := idx[i]
		var b := idx[i+1]
		var c := idx[i+2]
		sums[a] += pts[b]+pts[c]
		sums[b] += pts[c]+pts[a]
		sums[c] += pts[a]+pts[b]
		counts[a] += 2
		counts[b] += 2
		counts[c] += 2
	for i in pts.size():
		var pt := pts[i]
		var margin := HALF-maxf(absf(pt.x+.5),absf(pt.z+.5))
		if margin<=1 or counts[i]==0: continue
		var change := sums[i]/counts[i]-pt
		pts[i] += change.limit_length(.58)*(.68*smoothstep(1,3,margin))


func _project(data: Array, parent: Dictionary) -> Array:
	var pts: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var paint: PackedColorArray = data[Mesh.ARRAY_COLOR]
	var normals := PackedVector3Array()
	var weights := PackedFloat32Array()
	var start_bare := PackedFloat32Array()
	var initial := PackedVector3Array()
	var delta := PackedFloat32Array()
	normals.resize(pts.size())
	perimeter.resize(CELLS*4)
	perimeter.fill(-1)
	for i in pts.size():
		var pt := pts[i]+Vector3(.5,0,.5)
		var u := clampf((pt.x+HALF)/CELLS,0,1)
		var v := clampf((pt.z+HALF)/CELLS,0,1)
		if absf(pt.x)>HALF-.5: u = roundf(u)
		if absf(pt.z)>HALF-.5: v = roundf(v)
		if u==0 or u==1 or v==0 or v==1:
			var x := roundi(u*CELLS)
			var z := roundi(v*CELLS)
			var slot := x if z==0 else (CELLS+z if x==CELLS else (3*CELLS-x if z==CELLS else 4*CELLS-z))
			perimeter[slot] = i
		bins.append(mini(BLOCKS-1,int(u*BLOCKS))+BLOCKS*mini(BLOCKS-1,int(v*BLOCKS)))
		var prev := Grid.parent_point(coarse,u,v,Grid.PREVIEW)
		var raw := Grid.parent_point(ground,u,v,Grid.PREVIEW)
		var dh := raw.length()-Grid.R-datum
		var lift := pt.y+dh-clampf(dh,-73,39)
		var margin := HALF-maxf(absf(pt.x),absf(pt.z))
		var edge := smoothstep(0,2.0,margin)
		var old_bare := clampf((prev.length()-raw.length())*.025,0,.78)
		start_bare.append(old_bare)
		weights.append(edge)
		var dest := prev.lerp(raw.normalized()*(Grid.R+datum+lift),edge)
		var offset := prev-dest
		pts[i] = dest-origin
		delta.append_array(PackedFloat32Array([offset.x,offset.y,offset.z,lerpf(old_bare,paint[i].r,edge)]))
		paint[i] = Grid.parent_tint(parent.mesh[Mesh.ARRAY_COLOR],u,v,Grid.PREVIEW)
		initial.append(Grid.parent_point(parent.mesh[Mesh.ARRAY_NORMAL],u,v,Grid.PREVIEW))
	for t in range(0,idx.size(),3):
		var a := idx[t]
		var b := idx[t+1]
		var c := idx[t+2]
		var normal := (pts[c]-pts[a]).cross(pts[b]-pts[a])
		normals[a] += normal
		normals[b] += normal
		normals[c] += normal
	for i in normals.size():
		normals[i] = initial[i].lerp(normals[i].normalized(),weights[i]).normalized()
	return Grid.arrays(pts,normals,paint,idx,delta,initial,paint,start_bare)


# Visual-only seal against a still morphing, coarser neighbour. Never
# submit these vertical faces to the collision system.
func _skirt(mesh: Array) -> void:
	var pts: PackedVector3Array = mesh[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = mesh[Mesh.ARRAY_NORMAL]
	var colors: PackedColorArray = mesh[Mesh.ARRAY_COLOR]
	var idx: PackedInt32Array = mesh[Mesh.ARRAY_INDEX]
	var offsets: PackedFloat32Array = mesh[Mesh.ARRAY_CUSTOM0]
	var start_normals: PackedFloat32Array = mesh[Mesh.ARRAY_CUSTOM1]
	var first := pts.size()
	for i in perimeter.size():
		var a := perimeter[i]
		var b := perimeter[(i+1)%perimeter.size()]
		assert(a>=0 and b>=0)
		var c := first+i
		var d := first+(i+1)%perimeter.size()
		pts.append(pts[a]-frame.y*30)
		normals.append(normals[a])
		colors.append(colors[a])
		offsets.append_array(offsets.slice(a*4,a*4+4))
		start_normals.append_array(start_normals.slice(a*4,a*4+4))
		idx.append_array(PackedInt32Array([a,b,d,d,c,a]))
	mesh[Mesh.ARRAY_VERTEX] = pts
	mesh[Mesh.ARRAY_NORMAL] = normals
	mesh[Mesh.ARRAY_COLOR] = colors
	mesh[Mesh.ARRAY_CUSTOM0] = offsets
	mesh[Mesh.ARRAY_CUSTOM1] = start_normals
	mesh[Mesh.ARRAY_CUSTOM2] = colors.to_byte_array().to_float32_array()
	mesh[Mesh.ARRAY_INDEX] = idx


func _scree(mesh: Array, number: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = number
	var out := []
	var pts: PackedVector3Array = mesh[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = mesh[Mesh.ARRAY_NORMAL]
	for k in pts.size():
		if normals[k].dot(frame.y)<.75 or rng.randf()>.12:
			continue
		if mesh[Mesh.ARRAY_COLOR][k].a==0:
			continue
		var d := (pts[k]+origin).normalized()
		var cliff := false
		for t in [-4,4,-N*3,N*3]:
			var q: int = k+t
			if q>=0 and q<pts.size() and pts[q].distance_squared_to(pts[k])<45 and (pts[q]-pts[k]).dot(d)>3.4:
				cliff = true
				break
		if not cliff:
			continue
		var r := .1+.65*pow(rng.randf(),3)
		out.append(Transform3D(frame*Basis(Vector3.UP,rng.randf()*TAU).scaled(Vector3(r,.83*r,1.16*r)),pts[k]+normals[k]*.31*r))
	return out
