extends SceneTree
const Lab = preload("res://scripts/research/surface_cave/stream_lab.gd")
const Grid = Lab.Grid
const Detail = Lab.TreeScript.Detail
var failed := false
var checks := 0
var grid := Grid.new()
var max_edge := 0.0
var max_start := 0.0


func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		failed = true
		printerr("FAIL ",reason)


func _initialize() -> void:
	_run.call_deferred()


func _release_axes(face: int) -> void:
	var tile := Detail.new()
	var k := Vector4i(face,Grid.LAST,124890,118000)
	for j in Grid.PREVIEW+1:
		for i in Grid.PREVIEW+1:
			tile.plane.append(Grid.direction(k,float(i)/Grid.PREVIEW,float(j)/Grid.PREVIEW)*Grid.R)
	var foot := Grid.parent_point(tile.plane,.5,.5,Grid.PREVIEW)
	for d in [Vector3.RIGHT,Vector3.LEFT,Vector3.FORWARD,Vector3.BACK,Vector3(1,0,-1)]:
		var piece := {"pose":Transform3D.IDENTITY,"v":d.normalized()*1.35}
		tile._orient_fragment(piece,.5,.5,foot)
		var exit_point := Grid.direction(k,.5+d.x/Detail.CELLS,.5+d.z/Detail.CELLS)*Grid.R
		check(piece.v.normalized().dot((exit_point-foot).normalized())>.99999,"projected exit direction")
		check(is_equal_approx(piece.v.length(),1.35) and absf(piece.v.dot(foot.normalized()))<1e-6,"tangent speed")
		check(piece.pose.basis.is_conformal() and piece.pose.basis.determinant()>.999,"fragment rotation")


func _geometry() -> void:
	var edges := {}
	for face in 6:
		_release_axes(face)
		var root_key := Vector4i(face,0,0,0)
		var root_data := grid.build(root_key,{})
		for i in Grid.W:
			for j in Grid.W:
				if i==0 or i==Grid.S or j==0 or j==Grid.S:
					var pt: Vector3 = root_data.points[i*Grid.W+j]
					var tag := Vector3i((pt.normalized()*1e7).round())
					if not edges.has(tag): edges[tag] = []
					edges[tag].append(pt)
		for k in Grid.children(root_key):
			var tile := grid.build(k,root_data)
			var delta: PackedFloat32Array = tile.mesh[Mesh.ARRAY_CUSTOM0]
			for j in Grid.W:
				for i in Grid.W:
					var p := j*Grid.W+i
					var from: Vector3 = tile.points[p]+Vector3(delta[4*p],delta[4*p+1],delta[4*p+2])
					var expected := Grid.parent_point(root_data.points,(float(i)/Grid.S+k.z)*.5,(float(j)/Grid.S+k.w)*.5)
					max_start = maxf(max_start,expected.distance_to(from))
	for group in edges.values():
		check(group.size()>=2,"cube edge shared")
		for pt in group:
			max_edge = maxf(max_edge,pt.distance_to(group[0]))
	check(max_start<1.0,"orbital morph residual below 1 m")
	check(max_edge<.002,"cube seam")
	for site in [Vector2(90,0),Vector2(-90,20),Vector2(0,180),Vector2(0,-180),Vector2(45,45)]:
		var d := Grid.location(site)
		check(Grid.basis(d).is_conformal() and Grid.basis(d).determinant()>.999,"polar frame")
		check(Grid.location(Grid.coordinates(d)).distance_to(d)<1e-7,"angular round trip")
	check(Grid.height(grid.rules.sample(Grid.location(Lab.SITES[3])))==0,"ocean on date line")
	# Two neighbouring final tiles near the original landing site.
	var a := Vector4i(1,17,92537,19786)
	var b := a+Vector4i(0,0,1,0)
	var dummy := {"points":PackedVector3Array(),"mesh":grid.build(Vector4i.ZERO,{}).mesh}
	dummy.points.resize(Grid.W*Grid.W)
	var left := grid.build(a,dummy)
	var right := grid.build(b,dummy)
	var l := Detail.new()
	var r := Detail.new()
	var ld := l.build(grid,Grid.children(a)[0],left)
	var rd := r.build(grid,Grid.children(b)[0],right)
	var same := Detail.new().build(grid,Grid.children(a)[0],left)
	check(ld.mesh[0]==same.mesh[0] and ld.pieces==same.pieces,"rebuild determinism")
	var n := Detail.CELLS
	for i in n+1:
		var p: Vector3 = ld.mesh[0][l.perimeter[n+i]]+ld.origin
		var q: Vector3 = rd.mesh[0][r.perimeter[(4*n-i)%(4*n)]]+rd.origin
		max_edge = maxf(max_edge,p.distance_to(q))
	check(max_edge<.002,"voxel seam")
	var count := 0
	for block in ld.shapes:
		count += block.size()
	check(count+6*4*n==ld.mesh[Mesh.ARRAY_INDEX].size(),"collision covers mesh except skirt")
	print("edge_m=",max_edge," parent_m=",max_start)


func _run() -> void:
	check(grid.setup(),"Earth pipeline")
	_geometry()
	var lab := Lab.new()
	root.add_child(lab)
	var t := lab.terrain
	var deadline := Time.get_ticks_msec()+36000
	var phase := 0
	var timer := 0
	var uncovered := 0
	var was_active := false
	while Time.get_ticks_msec()<deadline and not t.failed:
		await process_frame
		if not t.ready_world: continue
		if t.coverage!=6.0: uncovered += 1
		match phase:
			0:
				if lab.orbit_ready:
					lab.altitude = 112
					phase = 1
			1:
				if t.active>0 and t.contacts>0:
					was_active = true
					print("touch ",t.contacts," active ",t.active)
					phase = 2
					lab.orbit()
					timer = Time.get_ticks_msec()
			2:
				if Time.get_ticks_msec()-timer>1600:
					check(t.active==0 and not t.states.is_empty(),"suspend physics")
					lab.altitude = 112
					phase = 3
			3:
				if t.active>0:
					lab.orbit()
					lab._set_target(Grid.location(Lab.SITES[3]))
					lab.altitude = 110
					timer = Time.get_ticks_msec()
					phase = 4
			4:
				if t.depth==17 and t.evicted>0 and Time.get_ticks_msec()-timer>7000:
					check(lab.water and t.active==0 and t.detailed==0,"ocean and stale jobs")
					phase = 5
					break
	check(not t.failed and phase==5 and was_active,"stream lifecycle")
	check(uncovered==0,"full quadtree coverage")
	check(t.max_blend_step<=.1,"bounded per-frame morph")
	check(t.evicted>0 and t.tiles.size()<1400,"eviction")
	print("STREAM checks=",checks," failed=",failed," phase=",phase," gaps=",uncovered,
		" max_mix=",t.max_blend_step," evicted=",t.evicted," tiles=",t.tiles.size())
	lab.queue_free()
	await process_frame
	quit(1 if failed else 0)
