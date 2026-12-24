extends Node3D
## The fixed terrain and released assemblies own disjoint material.
const Rock = preload("res://scripts/research/surface_cave/rock_body.gd")
var bodies := {}
var save_timer := 0.0
var dirty_pose := false
const Gallery = preload("res://scripts/research/surface_cave/roof_gallery.gd")
const Field = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
const Adaptive = preload("res://scripts/research/surface_cave/lab_adaptive_mesh.gd")
const Stone = preload("res://scripts/research/surface_cave/stone.gdshader")
const Builder = preload("res://scripts/research/surface_cave/window_builder.gd")
const COLUMNS := Field.CELLS.x / Field.TILE
const ToolJob = preload("res://scripts/research/surface_cave/tool_job.gd")
# Upload a few pieces per frame. The old collision stays live until all
# replacement shapes are ready, even on the first edit of a height patch.
const UPLOAD_BUDGET_US := 3000
const WIDTH := Field.TILE * Field.STEP
var field := Field.new()
var landscape := false
var proxies := {}
var tiles := {}
var stone := ShaderMaterial.new()
var window := Vector2i.ZERO
var focus := Vector2i.ZERO
var resident := {}
var horizon: MeshInstance3D
var save_path := ""
var save_error := false
var worker := Thread.new()
var pending: Builder
var tool_worker := Thread.new()
var tool: ToolJob
var staged_surfaces := {}
var preview: Node3D
var hidden_surfaces := []
var elapsed_s := 0.0
var falling_s := 0.0
var grains: MultiMeshInstance3D
var activity := ""
var progress := 0.0


func build(seed_offset := 0, path := "", legacy := "", gallery := false) -> bool:
	var job := prepare_build(seed_offset, path, legacy, gallery)
	if not job:
		return false
	install_build(job)
	return true


func prepare_build(seed_offset: int, path: String, legacy := "", gallery := false) -> Builder:
	if not field.generate(seed_offset):
		return null
	if gallery:
		Gallery.seed_field(field)
	save_path = path
	var migrate := not path.is_empty() and not FileAccess.file_exists(path) \
		and not legacy.is_empty() and FileAccess.file_exists(legacy)
	var source := legacy if migrate else path
	if not source.is_empty() and FileAccess.file_exists(source) and not field.restore(source):
		# Do not overwrite an unreadable or incompatible world.
		save_error = true
		save_path = ""
	elif migrate:
		save_error = not field.save(path)
	var job := Builder.new(field, window, focus, resident)
	job.prepare(window, true)
	return job


func install_build(job: Builder) -> void:
	stone.shader = Stone
	stone.set_shader_parameter("landscape", landscape)
	if landscape:
		stone.set_shader_parameter("dip", field.get("dip"))
		if field.has_method("configure_stone"):
			field.configure_stone(stone)
	_publish(job)


func _exit_tree() -> void:
	cancel_tool()
	_cancel()
	if not field.blocks.is_empty():
		_save_motion()


func set_gravity(g: float, feet := Vector3.ZERO) -> void:
	if tool or field.gravity == g or not is_finite(g) or g < 0:
		return
	_cancel()
	field.gravity = g
	for body in bodies.values():
		body.set_gravity(g)
	_save_motion()
	if not field.flex.is_empty():
		tool = ToolJob.new(field, resident, save_path, feet, Vector3.UP, feet, false)
		tool.reload = true
		activity = "Пересчёт свода"
		elapsed_s = 0.0
		falling_s = 0.0
		if tool_worker.start(tool.prepare) != OK:
			tool.prepare()


func _capture(target: Field) -> void:
	for key in bodies:
		if target.blocks.has(key):
			bodies[key].record(target.blocks[key])


func _save_motion() -> void:
	_capture(field)
	if not save_path.is_empty():
		save_error = not field.save(save_path)
	dirty_pose = false


func _near(p: Vector3) -> bool:
	var d := p - field.center
	return maxf(absf(d.x), absf(d.z)) < Field.HALF_WIDTH - 2.0


func _sync_bodies() -> void:
	for key in bodies.keys():
		if not field.blocks.has(key) or not _near(bodies[key].position):
			_remove(bodies[key])
			bodies.erase(key)
	for key in field.blocks:
		if not bodies.has(key) and _near(field.blocks[key].pose.origin):
			var body := Rock.new()
			body.setup(key, field.blocks[key], field.gravity, stone)
			add_child(body)
			bodies[key] = body


func _physics_process(delta: float) -> void:
	if bodies.is_empty():
		return
	var parked := false
	for body in bodies.values():
		if not body.sleeping:
			dirty_pose = true
		if not _near(body.position):
			parked = true
	if parked and not tool:
		_capture(field)
		_sync_bodies()
	save_timer += delta
	if dirty_pose and not tool and (parked or save_timer > 2.0):
		save_timer = 0.0
		_save_motion()


func _clear_activity() -> void:
	activity = ""
	progress = 0.0
	if preview:
		_remove(preview)
		preview = null
	for part in hidden_surfaces:
		part.show()
	hidden_surfaces.clear()
	if grains:
		_remove(grains)
		grains = null


func cancel_tool() -> void:
	_clear_activity()
	if tool_worker.is_started():
		tool_worker.wait_to_finish()
	for surface in staged_surfaces.values():
		if surface:
			surface.free()
	staged_surfaces.clear()
	if tool:
		tool.discard()
		tool = null


func _cancel() -> void:
	if worker.is_started():
		worker.wait_to_finish()
	pending = null


func follow(position_m: Vector3, background := false) -> void:
	# Do not replace the edit's read-only source while the worker uses it.
	if tool:
		return
	var flat := Vector2(position_m.x, position_m.z)
	var delta := flat - Vector2(window) * WIDTH
	if pending:
		if not background or maxf(absf(delta.x), absf(delta.y)) > 22.0:
			_cancel()
			background = false
		elif worker.is_alive():
			return
		else:
			worker.wait_to_finish()
			# A brush can run while the next row is being prepared. Never
			# publish the old snapshot over a newer revision.
			if pending.field.revision == field.revision:
				_publish(pending)
			pending = null
			return
	var target := window
	var next := focus
	for axis in 2:
		if absf(delta[axis]) > 16.0:
			target[axis] = roundi(flat[axis] / WIDTH) - int(signf(delta[axis]))
		if absf(flat[axis] - focus[axis] * WIDTH) > 5.0:
			next[axis] = roundi(flat[axis] / WIDTH)
	if next == focus and target == window:
		return
	if background and maxf(absf(delta.x), absf(delta.y)) <= 22.0:
		var source: Field = field.snapshot()
		if source:
			pending = Builder.new(source, target, next, resident)
			if worker.start(pending.prepare.bind(window)) == OK:
				return
			pending = null
	var job := Builder.new(field, target, next, resident)
	job.prepare(window)
	_publish(job)


func _publish(job: Builder) -> void:
	window = job.window
	focus = job.focus
	# Window workers do not own the live rigid transforms.
	_capture(field)
	job.field.blocks = field.blocks
	field = job.field
	_sync_bodies()
	var extent := Rect2i(window, Vector2i.ONE * COLUMNS)
	for column in resident.keys():
		if not extent.has_point(column):
			_drop(column)
	for column in job.patches:
		_drop(column)
		resident[column] = false
		var patch = job.patches[column]
		var proxy := _surface(patch.points, patch.normals, patch.indices, patch.colors, true)
		proxies[column] = proxy
		_grass(proxy, patch.points, patch.normals, patch.indices, patch.colors, Vector3i(column.x, 0, column.y))
	for column in job.blocks:
		_install_column(column, job.blocks[column])
	if job.horizon:
		if horizon:
			_remove(horizon)
		var distant := job.horizon
		horizon = _surface(distant.points, distant.normals, distant.indices, distant.colors, false)
		horizon.name = "EarthHorizon"


func _remove(old: Node) -> void:
	remove_child(old)
	old.queue_free()


func _drop(column: Vector2i) -> void:
	resident.erase(column)
	if proxies.has(column):
		_remove(proxies[column])
		proxies.erase(column)
	var start := column * Field.PER_TILE
	for z in range(start.y, start.y + Field.PER_TILE):
		for x in range(start.x, start.x + Field.PER_TILE):
			for y in Builder.LAYERS:
				var key := Vector3i(x, y, z)
				if tiles.has(key):
					_remove(tiles[key])
					tiles.erase(key)


func _install_column(column: Vector2i, pieces: Dictionary) -> void:
	_drop(column)
	resident[column] = true
	for key in pieces:
		_replace_piece(key, _make_piece(key, pieces[key]))


func start_tool(target: Dictionary, feet: Vector3, fill: bool, background: bool, selected := "", compact := false, strike := false) -> Dictionary:
	if tool:
		return {"error": "Дождитесь завершения работы"}
	if target.is_empty():
		return {"error": "Подойдите ближе к поверхности"}
	if fill and field.stock == 0:
		return {"error": "Сначала добудьте грунт"}
	var rock = target.get("collider")
	if rock is Rock and bodies.get(rock.key) != rock:
		return {"error": "Глыба уже убрана"}
	if rock is Rock and (compact or fill or strike):
		return {"error": "ЛКМ разбирает отдельную глыбу"}
	tool = ToolJob.new(field, resident, save_path, target.position, target.normal, feet, fill, selected, compact)
	tool.strike = strike
	tool.rockfall = target.get("rockfall", false)
	if rock is Rock:
		tool.block_id = rock.key
	elapsed_s = 0.0
	falling_s = 0.0
	activity = "Трамбовка" if compact else ("Засыпка" if fill else "Добыча")
	if tool.rockfall:
		activity = "Расчёт опор уступа"
	if background and tool_worker.start(tool.prepare) == OK:
		return {}
	tool.prepare()
	if background:
		return {}
	return finish_tool(feet, false)


# Interactive callers supply physics time. Synchronous geometry queries
# can consume the completed operation and its work receipt in a single call.
func finish_tool(feet: Vector3, limit_upload := true, delta := -1.0) -> Dictionary:
	if not tool:
		return {}
	var step := delta if delta >= 0.0 else 1.0 / Engine.physics_ticks_per_second
	elapsed_s += step
	if tool_worker.is_alive():
		return {}
	if tool_worker.is_started():
		tool_worker.wait_to_finish()
	var job := tool
	if not job.result.has("changed"):
		_clear_activity()
		tool = null
		return job.result
	if limit_upload:
		var work: Dictionary = job.result.mining
		if elapsed_s < work.duration_s:
			progress = elapsed_s / work.duration_s
			activity = "Удар по своду" if job.strike else "Трамбовка" if job.compact else "Добыча   %.0f МПа" % (work.hardness_pa / 1e6)
		elif falling_s < job.result.motion.duration_s:
			activity = "Обрушение свода" if job.result.support.get("mass_kg", 0.0) > 0 else "Осыпание"
			falling_s += step
			progress = minf(1.0, falling_s / job.result.motion.duration_s)
			if not preview and not job.cavity.is_empty():
				_show_cavity(job)
			_show_grains(job.result.motion.paths)
	var deadline := Time.get_ticks_usec() + UPLOAD_BUDGET_US
	while not job.remaining.is_empty():
		var key: Vector3i = job.remaining.pop_back()
		staged_surfaces[key] = _make_piece(key, job.pieces[key])
		if limit_upload and Time.get_ticks_usec() >= deadline:
			return {}
	if limit_upload and (elapsed_s < job.result.mining.duration_s or falling_s < job.result.motion.duration_s):
		return {}
	if not job.block_id.is_empty():
		var body = bodies.get(job.block_id)
		if not body or body.position.distance_to(feet + Vector3.UP*1.55) > Field.REACH + 0.85:
			cancel_tool()
			return {"error": "Глыба вне досягаемости"}
	if job.fill and _intersects_rocks(job.added):
		cancel_tool()
		return {"error": "Сначала уберите глыбу"}
	if job.source != field or field.revision + 1 != job.field.revision or not job.safe_to_publish(feet):
		cancel_tool()
		return {"error": "Изменение отменено. Отойдите и повторите"}
	_clear_activity()
	tool = null
	# Keep the existing field handle for simulation clients. Transfer the
	# prepared arrays, shapes, stock and save in one physics tick.
	field.changes = job.field.changes
	field.cells = job.field.cells
	field.nodes = job.field.nodes
	field.detailed = job.field.detailed
	field.stock = job.field.stock
	field.inventory = job.field.inventory
	field.placed = job.field.placed
	field.packing = job.field.packing
	field.flex = job.field.flex
	field.cracks = job.field.cracks
	var live := not field.blocks.is_empty()
	_capture(job.field)
	field.blocks = job.field.blocks
	field.revision = job.field.revision
	for column in job.columns:
		_drop(column)
		resident[column] = true
	for key in staged_surfaces:
		_replace_piece(key, staged_surfaces[key])
	staged_surfaces.clear()
	_sync_bodies()
	if not job.path.is_empty():
		if live:
			# Existing fragments may have moved while the worker was running.
			job.discard()
			_save_motion()
		else:
			save_error = not job.staged or not Field.Store.publish(job.path)
	return job.result


func _intersects_rocks(points: PackedVector3Array) -> bool:
	for body in bodies.values():
		var b: Dictionary = field.blocks[body.key]
		var inv: Transform3D = body.transform.affine_inverse()
		for p in points:
			if body.position.distance_squared_to(p) > 4.0:
				continue
			var local: Vector3 = inv * p + b.center
			for cell in b.cells:
				var r := (local - Vector3(cell)*Field.FINE).abs()
				if maxf(r.x, maxf(r.y, r.z)) < Field.FINE:
					return true
	return false


func _show_cavity(job: ToolJob) -> void:
	preview = Node3D.new()
	add_child(preview)
	for column in job.columns:
		if proxies.has(column):
			hidden_surfaces.append(proxies[column])
	for key in job.cavity:
		if tiles.has(key):
			hidden_surfaces.append(tiles[key])
		var mesh: Adaptive = job.cavity[key]
		if not mesh.indices.is_empty():
			preview.add_child(_surface(mesh.vertices, mesh.normals, mesh.indices, mesh.colors, false, false, mesh.fracture))
	for part in hidden_surfaces:
		part.hide()


# A render-only preview follows the computed paths. The old collision and
# inventory stay authoritative until all the grains have landed.
func _show_grains(paths: Array) -> void:
	if not grains:
		var clump := SphereMesh.new()
		clump.radius = Field.FINE * 0.45
		clump.height = Field.FINE * 0.71
		clump.radial_segments = 6
		clump.rings = 3
		var material := StandardMaterial3D.new()
		material.vertex_color_use_as_albedo = true
		material.roughness = 1.0
		clump.material = material
		grains = MultiMeshInstance3D.new()
		var buffer := MultiMesh.new()
		buffer.transform_format = MultiMesh.TRANSFORM_3D
		buffer.use_colors = true
		buffer.mesh = clump
		buffer.instance_count = paths.size()
		for i in paths.size():
			var tint: Color = Field.Materials.TYPES[paths[i].id].tint
			var shade := (0.93 if paths[i].fracture else 0.38) + 0.14 * sin(i * 53.0)
			buffer.set_instance_color(i, Color(tint.r * shade, tint.g * shade, tint.b * shade))
		grains.multimesh = buffer
		add_child(grains)
	for i in paths.size():
		var points: PackedVector3Array = paths[i].points
		var t := maxf(0.0, falling_s - paths[i].release_s)
		var d := minf(points.size() - 1, 0.5 * field.gravity * t * t / Field.FINE)
		var j := mini(floori(d), points.size() - 2)
		var p := points[j].lerp(points[j + 1], d - j)
		var spin := Basis(Vector3.RIGHT, d + i) * Basis(Vector3.UP, i * 11.0)
		var scale_xyz := Vector3(1.24, 1.42, 1.1) if paths[i].fracture else Vector3(1, 1, 0.84)
		grains.multimesh.set_instance_transform(i, Transform3D(spin.scaled(scale_xyz), p))


func _make_piece(key: Vector3i, mesh: Adaptive) -> MeshInstance3D:
	if mesh.indices.is_empty():
		return null
	var surface := _surface(mesh.vertices, mesh.normals, mesh.indices, mesh.colors, true, false, mesh.fracture)
	var upper := Field.ORIGIN + Vector3(key + Vector3i.ONE) * Field.PIECE * Field.STEP
	if landscape or (upper.y >= -0.45 and (upper.z >= 5.3 or upper.y >= 5.2)):
		_grass(surface, mesh.vertices, mesh.normals, mesh.indices, mesh.colors, key)
	return surface


func _replace_piece(key: Vector3i, surface: MeshInstance3D) -> void:
	if tiles.has(key):
		_remove(tiles[key])
		tiles.erase(key)
	if surface:
		add_child(surface)
		tiles[key] = surface


# Tufts are children of the regenerated surface, so digging also clears the grass.
func _grass(surface: MeshInstance3D, vertices: PackedVector3Array,
		normals: PackedVector3Array, indices: PackedInt32Array, colors: PackedColorArray, key: Vector3i) -> void:
	var blades := SurfaceTool.new()
	blades.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 47 + Field.index(key)
	var any := false
	# Sample by projected area so a change in mesh density does not create a
	# visible rectangle of dense grass over the edited surface.
	for i in range(0, indices.size(), 3):
		if colors[indices[i]].a + colors[indices[i+1]].a + colors[indices[i+2]].a > 0:
			continue
		var a := vertices[indices[i]]
		var b := vertices[indices[i + 1]]
		var c := vertices[indices[i + 2]]
		var area := -(b - a).cross(c - a).y * 0.5
		if area <= 0.0 or (normals[indices[i]].y + normals[indices[i+1]].y + normals[indices[i+2]].y) < 2.52:
			continue
		for tuft_index in floori(area * 3.5 + rng.randf()):
			var u := sqrt(rng.randf())
			var p := a.lerp(b.lerp(c, rng.randf()), u)
			if not landscape and (p.y < -0.45 or (p.z < 5.3 and p.y < 5.2)):
				continue
			if not landscape and absf(p.x + sin(p.z) * 0.45) < 1.15 + rng.randf():
				continue
			any = true
			var green := Color("85953f").lerp(Color("d3b75c"), rng.randf())
			if landscape:
				green = green.srgb_to_linear() * 0.55
				green.a = 1.0
			for blade in 7:
				var axis := Vector3.RIGHT.rotated(Vector3.UP, rng.randf() * TAU)
				var root := p - Vector3.UP * 0.03
				blades.set_normal(Vector3.UP)
				blades.set_color(Color("48512a"))
				blades.add_vertex(root - axis * 0.022)
				blades.add_vertex(root + axis * 0.022)
				blades.set_color(green)
				blades.add_vertex(root + Vector3.UP * rng.randf_range(0.13, 0.36) + axis * 0.1)
	if any:
		var tuft := MeshInstance3D.new()
		tuft.mesh = blades.commit()
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		tuft.material_override = mat
		tuft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		surface.add_child(tuft)


func _surface(vertices: PackedVector3Array, normals: PackedVector3Array,
		indices: PackedInt32Array, colors: PackedColorArray, collide: bool, attach := true, fracture := PackedVector2Array()) -> MeshInstance3D:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	if not fracture.is_empty():
		arrays[Mesh.ARRAY_TEX_UV2] = fracture
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var surface := MeshInstance3D.new()
	surface.mesh = mesh
	surface.material_override = stone
	if collide:
		var body := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var concave := ConcavePolygonShape3D.new()
		concave.backface_collision = true
		concave.set_faces(mesh.get_faces())
		shape.shape = concave
		body.add_child(shape)
		surface.add_child(body)
	if attach:
		add_child(surface)
	return surface
