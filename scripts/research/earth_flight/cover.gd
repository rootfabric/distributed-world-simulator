extends Node3D

const SHADER := preload("res://scripts/research/earth_flight/cover.gdshader")
var layers: Array[MultiMeshInstance3D] = []
var rng := RandomNumberGenerator.new()
var projections: Array[Transform2D] = [Transform2D.IDENTITY, Transform2D.IDENTITY, Transform2D.IDENTITY]
var centers := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
var weights := Vector3.UP
const TREE_SPAN := 465.
const FAR_SPAN := 5200.
var planet_active := false
var trees := PackedVector4Array()
var tree_factor := 0.
var points := PackedVector3Array()
var texcoords := PackedVector2Array()

func _tri(a: Vector3, b: Vector3, c: Vector3, code: float) -> void:
	points.append_array(PackedVector3Array([a,b,c]))
	texcoords.append_array(PackedVector2Array([Vector2(code,.5), Vector2(code+1.,0.),Vector2(code+1.,1.)]))

func _mesh(kind: int) -> Mesh:
	if kind == 2:
		var stone := SphereMesh.new()
		stone.radial_segments = 7
		stone.rings = 3
		return stone
	points.clear()
	texcoords.clear()
	if kind == 3:
		# Crossed silhouettes only, no near-field physics or timber identity.
		for side in [Vector3.RIGHT, Vector3.BACK]:
			_tri(Vector3.UP*13., -side*3.4-Vector3.UP*2., side*3.4-Vector3.UP*2., 0.)
	elif kind == 0:
		for j in range(7):
			var ang := rng.randf()*TAU
			var root := Vector3(rng.randf_range(-.18,.18),-.04,rng.randf_range(-.18,.18))
			var blade := Vector3(sin(ang),0.,cos(ang))*.017
			var tip := root+Vector3(blade.z*5.,rng.randf_range(.11,.34),-blade.x*5.)
			_tri(root-blade,root+blade,tip,0.)
			if j == 0:
				_tri(tip-blade*1.5,tip+blade*1.5,tip+Vector3.UP*.04,2.)
	else:
		for j in range(6):
			var a := Vector3(sin(j*TAU/6),0.,cos(j*TAU/6))*.16
			var b := a.rotated(Vector3.UP,TAU/6)
			_tri(a-Vector3.UP,b-Vector3.UP,Vector3.UP*9.,2.)
		for tier in range(12):
			var y := 1.1 + tier*.71
			var reach := (10.2-y)*.22+.17
			for j in range(10):
				var ang := (j+rng.randf()*.56)*TAU/10.
				var branch := Vector3(sin(ang),0.,cos(ang))*reach
				var edge := Vector3(-branch.z,0.,branch.x)*.45
				var mid := Vector3.UP*y
				var end := mid+branch*rng.randf_range(.75,1.27)
				var stem := mid+Vector3.UP*1.05
				var elbow := end+Vector3.UP*.31
				_tri(stem,elbow-edge,elbow+edge,0.)
				_tri(end+branch*.38-Vector3.UP*.25,elbow+edge,elbow-edge,0.)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_TEX_UV] = texcoords
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	return mesh

func _layer(materials: Array[ShaderMaterial], kind: int, count: int, span: float) -> void:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = _mesh(kind)
	batch.instance_count = count*count
	for i in range(batch.instance_count):
		var turn := Basis(Vector3.UP,rng.randf()*TAU)
		var size := rng.randf_range(.49,1.34)
		if kind == 2:
			size = .065+.72*pow(rng.randf(),4.)
			turn = turn.scaled(Vector3(1.37,.64,.86))
		batch.set_instance_transform(i,Transform3D(turn.scaled(Vector3.ONE*size),Vector3.ZERO))
		var cell := Vector2(i%count+rng.randf(),floorf(float(i)/count)+rng.randf())/count
		var from_spawn := (cell+Vector2.ONE*.5).posmod(1.)-Vector2.ONE*.5
		if kind==1 and from_spawn.length()*span<14.:
			cell = (from_spawn.normalized()*18./span).posmod(1.)
		var random := Color(cell.x,cell.y,rng.randf(),rng.randf())
		if kind==1:
			# Fixed tree positions repeat with the GPU scatter grid.
			random.a = smoothstep(.1,.62,random.a)
			trees.append(Vector4(cell.x*span,cell.y*span,size*random.a,random.b))
		batch.set_instance_custom_data(i,random)
	var layer := MultiMeshInstance3D.new()
	layer.multimesh = batch
	layer.custom_aabb = AABB(Vector3.ONE*-950.,Vector3.ONE*1900.)
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("kind",kind)
	mat.set_shader_parameter("span",span)
	layer.material_override = mat
	materials.append(mat)
	layers.append(layer)
	add_child(layer)

func setup(materials: Array[ShaderMaterial], distant := false) -> void:
	rng.seed = 64872
	_layer(materials,0,108,32.)
	_layer(materials,1,34,TREE_SPAN)
	_layer(materials,2,24,76.)
	# Share geometry across the three body-fixed projections. Only draw
	# additional layers near a change of dominant axis.
	for i in 6:
		var source := layers[i % 3]
		var layer := MultiMeshInstance3D.new()
		layer.multimesh = source.multimesh
		layer.custom_aabb = source.custom_aabb
		var mat := source.material_override.duplicate() as ShaderMaterial
		layer.material_override = mat
		materials.append(mat)
		layers.append(layer)
		add_child(layer)

	if distant:
		_layer(materials,3,172,FAR_SPAN)
		var source := layers.back() as MultiMeshInstance3D
		source.custom_aabb = AABB(Vector3.ONE*-6000.,Vector3.ONE*12000.)
		source.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for i in 2:
			var copy := source.duplicate() as MultiMeshInstance3D
			copy.material_override = source.material_override.duplicate()
			layers.append(copy)
			materials.append(copy.material_override as ShaderMaterial)
			add_child(copy)


func project(frame: Basis, root: Basis, radius: float) -> int:
	var q := root.transposed() * frame.y
	for axis in 3:
		weights[axis] = smoothstep(.45,.57,absf(q[axis]))
		if weights[axis] == 0.:
			continue
		var e := root[2 if axis == 0 else 0]
		var z := e.cross(root[axis])
		centers[axis] = Vector2(frame.y.dot(e),frame.y.dot(z))*radius
		var m := Transform2D(Vector2(frame.x.dot(e),frame.x.dot(z)),
			Vector2(frame.z.dot(e),frame.z.dot(z)),Vector2.ZERO)
		projections[axis] = m.affine_inverse()
	weights /= weights.x + weights.y + weights.z
	return q.abs().max_axis_index()


# Foot capsule sliding along the trunks in the local tangent plane.
func slide(movement: Vector2, height: float) -> Vector2:
	if tree_factor<.03 or height<3. or height>2180. or movement.is_zero_approx():
		return movement
	for axis in 3:
		if weights[axis] > 0.:
			movement = _slide_plane(axis, movement, height)
	return movement


func _slide_plane(axis: int, movement: Vector2, height: float) -> Vector2:
	var center: Vector2 = centers[axis].posmod(TREE_SPAN)
	var half := Vector2.ONE*TREE_SPAN*.5
	for tree in trees:
		var delta := (center-Vector2(tree.x,tree.y)+half).posmod(TREE_SPAN)-half
		delta = projections[axis] * delta
		if delta.length_squared()>1.:
			continue
		var size := sqrt(weights[axis])*tree.z*tree_factor*(1.-smoothstep(1730.,2180.,height+tree.w*195.))
		var radius := .26+.16*size
		var end := delta+movement
		if size>.22 and end.length_squared()<radius*radius and delta.dot(movement)<0.:
			return end.normalized()*minf(radius,delta.length())-delta
	return movement

func update_ranges(eye: float, plants: float, latitude: float, tree_density := -1.0) -> void:
	tree_factor = tree_density if tree_density >= 0.0 else plants*smoothstep(.23,.46,latitude)
	for i in layers.size():
		var layer := layers[i]
		var axis := (i / 3 + 1) % 3 if i < 9 else (i - 8) % 3
		var to_local_plane := projections[axis]
		var travel: Vector2 = centers[axis]
		var mat: ShaderMaterial = layer.material_override
		var span: float = mat.get_shader_parameter("span")
		layer.visible = eye < span*.5 and weights[axis] > 0. and (planet_active == (i >= 9))
		mat.set_shader_parameter("plane_scale",sqrt(weights[axis]))
		mat.set_shader_parameter("travel",travel.posmod(span))
		mat.set_shader_parameter("chart_to_local", Vector4(to_local_plane.x.x, to_local_plane.x.y, to_local_plane.y.x, to_local_plane.y.y))
		mat.set_shader_parameter("growth",tree_factor if span >= TREE_SPAN else plants)
