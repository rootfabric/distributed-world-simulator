extends SceneTree
## Seam regression along the same highland corridor as seam_route.tscn.
const Lab = preload("res://scripts/research/surface_cave/stream_lab.gd")
const Grid = Lab.Grid
const Detail = Lab.TreeScript.Detail
const N := Detail.CELLS
var grid := Grid.new()
var dummy := {}
var edges := {}
var pairs := 0
var profiles := 0
var missing := 0
var collapsed := 0
var max_gap := 0.0
var max_normal := 0.0
var max_rock := 0.0
var max_morph := 0.0
var max_parent := 0.0
var bad_collision := 0
var bends := 0


func _tile(key: Vector4i) -> void:
	var parent := grid.build(key,dummy)
	var detail := Detail.new()
	var tile := detail.build(grid,Grid.children(key)[0],parent)
	var mesh: Array = tile.mesh
	var points: PackedVector3Array = mesh[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = mesh[Mesh.ARRAY_NORMAL]
	var delta: PackedFloat32Array = mesh[Mesh.ARRAY_CUSTOM0]
	var indices: PackedInt32Array = mesh[Mesh.ARRAY_INDEX]
	var real := indices.size()-6*4*N
	var hits := 0
	for batch in tile.shapes:
		hits += batch.size()
	if hits!=real: bad_collision += 1
	# The border must be one continuous ring, not a row of coincident
	# vertical walls. The first interior row must also be single-valued.
	var ring := {}
	for i in 4*N:
		var a := detail.perimeter[i]
		var b := detail.perimeter[(i+1)%(4*N)]
		ring[Vector2i(mini(a,b),maxi(a,b))] = 0
		var p: Vector3 = points[a]+tile.origin
		# Coincident seams can still draw smooth strips across every outcrop.
		# Count real bends between the former six-metre grid posts.
		if i%(N/Grid.S)!=0:
			var prev := detail.perimeter[(i+4*N-1)%(4*N)]
			var turn := (points[prev]+points[b]-2*points[a]).dot(p.normalized())
			if absf(turn)>.05: bends += 1
		var d := p.normalized()
		var tag := Vector3i((d*1e8).round())
		var start := p+Vector3(delta[a*4],delta[a*4+1],delta[a*4+2])
		max_morph = maxf(max_morph,start.distance_to(p))
		var x := clampi(mini(i,3*N-i),0,N)
		var y := clampi(mini(i-N,4*N-i),0,N)
		var expected := Grid.parent_point(parent.points,float(x)/N,float(y)/N,Grid.PREVIEW)
		max_parent = maxf(max_parent,p.distance_to(expected))
		if edges.has(tag):
			var other: Array = edges[tag]
			max_gap = maxf(max_gap,p.distance_to(other[0]))
			max_normal = maxf(max_normal,normals[a].distance_to(other[1]))
			max_rock = maxf(max_rock,absf(delta[a*4+3]-other[2]))
			pairs += 1
		else:
			edges[tag] = [p,normals[a],delta[a*4+3]]
	for i in range(0,real,3):
		for j in 3:
			var a := indices[i+j]
			var b := indices[i+(j+1)%3]
			var edge := Vector2i(mini(a,b),maxi(a,b))
			if ring.has(edge): ring[edge] += 1
	for count in ring.values():
		if count!=1: missing += 1
	# Recover the metric sample address from the +Z cube projection,
	# independently of how the extractor assigns vertex indices.
	if key.x!=4 or key.w<104927 or key.w>104928: return
	var scale := (1<<Grid.LAST)*2.0/PI
	var occupied := {}
	for i in points.size()-4*N:
		var p: Vector3 = points[i]+tile.origin
		var x := ((atan2(-p.x,p.z)+PI*.25)*scale-key.z)*N
		var y := ((atan2(p.y,p.z)+PI*.25)*scale-key.w)*N
		if minf(minf(x,y),minf(N-x,N-y))>1.45: continue
		var k := Vector2i(roundi(x),roundi(y))
		if occupied.has(k): collapsed += 1
		occupied[k] = true
	profiles += occupied.size()


# A smoothed preview can span a narrow crack. Its cap may be higher
# than that of the fractured interior. Keep the sample above it as well.
func _check_column(joint: Vector4, margin: int) -> bool:
	var region := Detail.Region.new()
	region.heights.append(0)
	region.channel.append(0)
	region.strength.append(.7)
	var volume := Detail.V.new(3)
	Detail.new()._column(volume,0,joint,region,margin,grid)
	var top := volume.high[0]
	var surface := grid.profile(joint)
	var height := top+Detail.V.BOTTOM+(volume.density[top]-127.5)/float(volume.density[top]-volume.density[top+1])
	return absf(height-surface)<.01 and top==floori(surface)-Detail.V.BOTTOM


func _initialize() -> void:
	if not grid.setup(true,"--erosion" in OS.get_cmdline_user_args()):
		quit(1)
		return
	dummy = {"points":PackedVector3Array(),"mesh":grid.build(Vector4i.ZERO,{}).mesh}
	dummy.points.resize(Grid.W*Grid.W)
	for i in range(58086,58093):
		for j in [104927,104928]:
			_tile(Vector4i(4,Grid.LAST,i,j))
	# Rotated +Z / +Y face adjacency.
	_tile(Vector4i(4,Grid.LAST,58091,(1<<Grid.LAST)-1))
	_tile(Vector4i(0,Grid.LAST,(1<<Grid.LAST)-1-58091,(1<<Grid.LAST)-1))
	var ok := pairs>=19*N+N and max_gap<.00001 and max_parent<.00001 and max_morph<.00001
	ok = ok and max_normal<.00001 and max_rock<.00001 and missing==0 and bad_collision==0
	ok = ok and profiles==14*(8*N-8) and collapsed==0
	var column := _check_column(Vector4(1,10.5,0,1),Detail.COLLAR) and _check_column(Vector4(.6,13,0,1),1)
	ok = ok and bends>pairs/4 and column
	print("SEAMS ok=",ok," column=",column," fine_bends=",bends," pairs=",pairs," max_gap_m=",max_gap," parent_m=",max_parent,
		" morph_m=",max_morph," normal_delta=",max_normal," rock_delta=",max_rock,
		" profiles=",profiles," stacked=",collapsed," open_edges=",missing," bad_collision=",bad_collision)
	quit(0 if ok else 1)
