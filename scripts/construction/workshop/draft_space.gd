extends RefCounted

# A private centimetre-scale viewport. Its camera and meshes never enter Earth.
const Renderer = preload("projection.gd")
const Plan = preload("blueprint.gd")
const Geo = Plan.Geo
const AXIS_COLOR := [Color("ff726a"),Color("8de078"),Color("6baaff")]
const SIZE := Vector2(740,526)
const AREA := Rect2(315,138,740,526)
var viewport: SubViewport
var camera: Camera3D
var model: Node3D
var factory: Node3D
var grid: MeshInstance3D
var yaw := .55
var pitch := -.33
var focus := Vector3(50,50,25)
var span := 240.0
var ortho := false
var orbit := false
var right_orbit := false
var right_turn := false
var previous := []
var previous_step := 0
var grid_extent := 1200
var pointer := Vector2.ZERO
var mode := "move"
var axis := 0
var sticking := true
var original := []
var initial := Vector2.ZERO
var numeric := ""
var amount := 0
var direct := false
var mating := false
var hovered := {}


func setup(board: Control) -> void:
	viewport = SubViewport.new()
	viewport.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	viewport.own_world_3d = true
	viewport.size = Vector2i(SIZE*1.5)
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.gui_disable_input = true
	board.add_child(viewport)
	camera = Camera3D.new()
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color("10202c")
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color("e2efff")
	camera.environment.ambient_light_energy = .58
	viewport.add_child(camera)
	camera.make_current()
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-48,-34,0)
	light.light_energy = 1.05
	viewport.add_child(light)
	factory = Renderer.new()
	viewport.add_child(factory)
	grid = MeshInstance3D.new()
	viewport.add_child(grid)
	model = Node3D.new()
	viewport.add_child(model)
	update_camera()


func update_camera() -> void:
	var axes := Basis(Vector3.UP,yaw)*Basis(Vector3.RIGHT,pitch)
	var distance := span/(2*tan(deg_to_rad(21.0)))
	camera.transform = Transform3D(axes,focus+axes.z*(maxf(1600.,2.*span) if ortho else distance))
	if ortho:
		camera.set_orthogonal(span,maxf(.1,span*.0001),maxf(6000.,5.*span))
	else:
		camera.set_perspective(42,maxf(.1,span*.0001),maxf(6000.,5.*span))
	camera.force_update_transform()
	camera.reset_physics_interpolation()
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func frame(pieces: Array) -> void:
	if pieces.is_empty():
		focus = Vector3(50,50,25)
		span = 240
	else:
		var box := Geo.bounds(pieces[0])
		for p in pieces.slice(1):
			box = box.merge(Geo.bounds(p))
		focus = box.get_center()
		span = clampf(box.size.length()*1.28,10,Geo.MAX_COORD)
	update_camera()


func _grid(step: int) -> void:
	var lines := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	lines.surface_begin(Mesh.PRIMITIVE_LINES,mat)
	for n in range(-grid_extent/2,grid_extent+1,maxi(maxi(5,grid_extent/240),step)):
		for axis_id in [0,2]:
			var a := Vector3(0,-.14,0)
			a[2-axis_id] = n
			var color := Color("2f4857") if n%100==0 else Color("1c3444")
			lines.surface_set_color(AXIS_COLOR[axis_id].darkened(.38) if n==0 else color)
			lines.surface_add_vertex(a-Geo.UNITS[axis_id]*(grid_extent/2))
			lines.surface_add_vertex(a+Geo.UNITS[axis_id]*grid_extent)
	lines.surface_end()
	grid.mesh = lines


func sync(pieces: Array,step: int) -> void:
	var extent := Plan.size_cm(pieces)
	var required := maxi(1200,ceili(maxi(extent.x,extent.z)/100.)*100+100)
	if previous_step!=step or required!=grid_extent:
		grid_extent = required
		_grid(step)
		previous_step = step
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if previous==pieces:
		return
	previous = pieces.duplicate(true)
	for child in model.get_children():
		child.free()
	for p in pieces:
		var box := Geo.bounds(p)
		var axes := Geo.orientation(p)
		var dim := (axes.transposed()*box.size).abs()
		if p[0] in Geo.PITCHED:
			var angle := Geo.pitch(p[0],dim)
			dim = Geo.panel_size(dim,angle)
			axes = axes*Basis(Vector3.RIGHT,angle)
		factory.mesh(model,AABB(box.get_center()-dim*.5,dim),p[7],p[0],axes,Plan.Stock.of(p))
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func project(point: Vector3) -> Vector2:
	return AREA.position+camera.unproject_position(point)/1.5


func pick(pieces: Array,at: Vector2,exclude := -1) -> Dictionary:
	var screen := (at-AREA.position)*1.5
	var eye := camera.project_ray_origin(screen)
	var ray := camera.project_ray_normal(screen)
	var result := {}
	var distance := INF
	for i in pieces.size():
		if i==exclude:
			continue
		var box := Geo.bounds(pieces[i])
		var hit = box.intersects_ray(eye,ray)
		if hit!=null and pieces[i][0] in Geo.PITCHED:
			hit = Geo.panel_hit(pieces[i][0],box,Geo.orientation(pieces[i]),eye,ray)
		if hit!=null and pieces[i][0] in Plan.Catalog.NAMES:
			hit = Plan.Catalog.hit(pieces[i][0],box,Geo.orientation(pieces[i]),eye,ray)
		if hit==null or eye.distance_squared_to(hit)>=distance:
			continue
		var offset: Vector3 = (hit-box.get_center())/box.size
		# Clip the box hit to the actual curved or inclined surface. The face
		# handle still refers to the nearest of the six mounting planes.
		var inverse := Geo.orientation(pieces[i]).transposed()
		var o := inverse*offset
		var d := inverse*(ray/box.size)
		var t := 0.0
		if pieces[i][0]=="wedge" and o.y+o.z>.000001:
			if d.y+d.z>=0:
				continue
			t = -(o.y+o.z)/(d.y+d.z)
		elif pieces[i][0]=="cylinder" and o.x*o.x+o.z*o.z>.250001:
			var a := d.x*d.x+d.z*d.z
			var b := d.x*o.x+d.z*o.z
			var disc := b*b-a*(o.x*o.x+o.z*o.z-.25)
			if a<1e-14 or disc<0 or b>=0:
				continue
			t = (-b-sqrt(disc))/a
		if t>0:
			hit += ray*t
			offset = (hit-box.get_center())/box.size
			if offset.abs()[offset.abs().max_axis_index()]>.500001 or eye.distance_squared_to(hit)>=distance:
				continue
		var k := offset.abs().max_axis_index()
		distance = eye.distance_squared_to(hit)
		result = {"index":i,"normal":Geo.UNITS[k]*signf(offset[k])}
	return result


func _handle(center: Vector3,k: int) -> Vector2:
	var length := span
	if not ortho:
		length = (camera.position-center).dot(camera.basis.z)*2*tan(deg_to_rad(21.0))
	return project(center+Geo.UNITS[k]*length*.19)


func _outline(board,box: AABB,color: Color) -> void:
	for corner in 8:
		var a := box.get_endpoint(corner)
		if camera.is_position_behind(a):
			continue
		for bit in [1,2,4]:
			if corner & bit:
				continue
			var b := box.get_endpoint(corner+bit)
			if camera.is_position_behind(b):
				continue
			if a==b:
				continue
			var line := Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([project(a),project(b)]),
				PackedVector2Array([AREA.position,Vector2(AREA.end.x,AREA.position.y),AREA.end,Vector2(AREA.position.x,AREA.end.y)]))
			for segment in line:
				board.draw_polyline(segment,color,2,true)


func draw(board) -> void:
	sync(board.pieces,board.step)
	board.draw_texture_rect(viewport.get_texture(),AREA,false)
	for i in board.marked:
		_outline(board,Geo.bounds(board.pieces[i]),board.GOLD)
	if mating and not hovered.is_empty() and hovered.index<board.pieces.size():
		var face := Geo.bounds(board.pieces[hovered.index])
		var side: Vector3 = hovered.normal
		var depth := face.size*side.abs()
		_outline(board,AABB(face.position+depth*side.max(Vector3.ZERO),face.size-depth),board.GOLD)
	if board.chosen>=0:
		var box := Geo.bounds(board.pieces[board.chosen])
		_outline(board,box,board.MINT)
		var mid := box.get_center()
		var origin := project(mid)
		if not mating and AREA.has_point(origin) and not camera.is_position_behind(mid):
			for k in 3:
				var tip := _handle(mid,k)
				if not AREA.grow(-16).has_point(tip) or tip.distance_to(origin)<18:
					continue
				board.draw_line(origin,tip,AXIS_COLOR[k],5 if k==axis else 3,true)
				board.draw_circle(tip,14,AXIS_COLOR[k])
				board._label(tip+Vector2(-7,7),"XYZ"[k],20,board.INK)
			board.draw_circle(origin,5,Color.WHITE)
	var state := "Орто" if ortho else "Перспектива"
	if not original.is_empty():
		state = {"move":"Сдвиг","scale":"Размер","rotate":"Поворот"}[mode]+" · "+"XYZ"[axis]+"  "+(numeric if numeric!="" else str(amount))+("°" if mode=="rotate" else " см")
	elif mating:
		state = "Укажите грань другой детали"
	board.draw_rect(Rect2(322,145,364 if mating else 232,35),board.INK)
	board._label(Vector2(332,170),state,19,board.GOLD if mating else board.SUB)
	if board.pieces.is_empty():
		board._label(Vector2(458,395),"Выберите деталь слева или «Окно по шагам»",22,board.TEXT)
	for i in 3:
		board._button(Rect2(315+i*147,95,142,36),["G  Сдвиг","R  Поворот","S  Размер"][i],"tool:"+str(i),mode==["move","rotate","scale"][i] and not mating)
	board._button(Rect2(756,95,155,36),"J  К грани","mate",mating)
	board._button(Rect2(916,95,139,36),"F  Фокус","focus")
	board._label(Vector2(315,755),"ПКМ  Обзор    Shift + ПКМ  Поворот детали    Колесо  Зум    Shift + СКМ  Сдвиг",18,board.SUB)
	board._label(Vector2(315,787),"G / R / S → X / Y / Z     1 / 3 / 7  Виды     5  Проекция     Enter  Принять     Esc  Отмена",17,board.SUB)


func begin(board,tool: String,k: int,drag: bool) -> void:
	if board.chosen<0:
		board.message = "Сначала выберите деталь"
		return
	board.message = ""
	board.editing = -1
	mating = false
	mode = tool
	axis = k
	direct = drag
	initial = pointer
	numeric = ""
	original = board.pieces.duplicate(true)
	if tool=="rotate" and not drag:
		preview(board,90)


func preview(board,value: int) -> void:
	amount = value
	board.pieces = original.duplicate(true)
	var p: Array = board.pieces[board.chosen]
	match mode:
		"rotate":
			Geo.rotate(p,axis,roundi(value/90.0))
		"move":
			p[1+axis] = clampi(p[1+axis]+value,-Geo.MAX_COORD,Geo.MAX_COORD)
			if sticking and numeric=="":
				Geo.snap_axis(p,board.pieces,board.chosen,axis,board.step*.5+.01)
			amount = p[1+axis]-original[board.chosen][1+axis]
		"scale":
			Geo.resize(p,axis,value)
			amount = p[4+axis]


func finish(board,accept: bool) -> void:
	orbit = false
	right_orbit = false
	right_turn = false
	mating = false
	hovered = {}
	if not original.is_empty():
		var result: Array = board.pieces
		board.pieces = original
		if accept and original!=result:
			board.remember()
			board.pieces = result
			_positive(board)
	original = []
	direct = false
	numeric = ""
	amount = 0
	board.queue_redraw()


# Keep the design's coordinate domain non-negative without clipping parts.
func _positive(board) -> void:
	var low := Vector3.ZERO
	for p in board.pieces:
		low = low.min(Geo.bounds(p).position)
	if low!=Vector3.ZERO:
		for p in board.pieces:
			for k in 3:
				p[k+1] -= int(low[k])
		focus -= low
		update_camera()


func attach(board,index: int,normal: Vector3,center: bool) -> void:
	if board.chosen<0 or index==board.chosen or index<0 or index>=board.pieces.size():
		return
	board.remember()
	Geo.mate(board.pieces[board.chosen],board.pieces[index],normal,center)
	_positive(board)
	mating = false
	hovered = {}
	board.message = Plan.validate(board.pieces)


func add_part(board,kind: int) -> void:
	var dims: Array = [[50,50,50],[25,125,25],[200,75,20],[50,75,50],[50,50,50]][kind]
	var p := [Plan.SHAPES[kind],0,0,0,dims[0],dims[1],dims[2],Plan.COLORS[maxi(board.finish,0)],""]
	if board.chosen>=0:
		Geo.mate(p,board.pieces[board.chosen],Vector3.UP,true)
	else:
		p[1] = Plan.size_cm(board.pieces).x
	board.guide = false
	board.add_piece(p)
	_positive(board)
	frame(board.pieces)


func key(board,event: InputEventKey) -> bool:
	var k := event.physical_keycode if event.physical_keycode else event.keycode
	if k==KEY_ESCAPE and (mating or not original.is_empty()):
		finish(board,false)
		board.message = ""
		return true
	if not original.is_empty():
		if k in [KEY_ENTER,KEY_KP_ENTER]:
			if mode=="rotate" and numeric!="" and int(numeric)%90!=0:
				board.message = "Поворот кратен 90°. Backspace — исправить"
				return true
			finish(board,true)
			board.message = ""
		elif k in [KEY_X,KEY_Y,KEY_Z]:
			axis = [KEY_X,KEY_Y,KEY_Z].find(k)
			numeric = ""
			initial = pointer
			board.pieces = original.duplicate(true)
			if mode=="rotate":
				preview(board,90)
		elif k==KEY_BACKSPACE or k==KEY_MINUS or k==KEY_KP_SUBTRACT or event.unicode in range(48,58) or k in range(KEY_0,KEY_9+1):
			if k==KEY_BACKSPACE:
				numeric = numeric.left(-1)
			elif k in [KEY_MINUS,KEY_KP_SUBTRACT]:
				numeric = numeric.trim_prefix("-") if numeric.begins_with("-") else "-"+numeric
			elif numeric.length()<5:
				numeric += str(k-KEY_0) if k in range(KEY_0,KEY_9+1) else String.chr(event.unicode)
			preview(board,int(numeric))
		return true
	match k:
		KEY_F,KEY_KP_PERIOD:
			frame([board.pieces[board.chosen]] if board.chosen>=0 else board.pieces)
		KEY_HOME: frame(board.pieces)
		KEY_1,KEY_KP_1,KEY_3,KEY_KP_3,KEY_7,KEY_KP_7:
			yaw = PI*.5 if k in [KEY_3,KEY_KP_3] else 0.0
			pitch = -PI*.5 if k in [KEY_7,KEY_KP_7] else 0.0
			if event.ctrl_pressed:
				yaw += PI if pitch==0 else 0.0
				pitch = -pitch
			ortho = true
			update_camera()
		KEY_5,KEY_KP_5:
			ortho = not ortho
			update_camera()
		KEY_G,KEY_R,KEY_S:
			begin(board,{KEY_G:"move",KEY_R:"rotate",KEY_S:"scale"}[k],axis,false)
		KEY_X,KEY_DELETE: board.click("remove")
		KEY_Z:
			if event.ctrl_pressed:
				board.click("undo")
		KEY_D:
			if event.shift_pressed:
				board.duplicate_part()
		KEY_J: board.click("mate")
		KEY_TAB: board.click("draft")
		_: return false
	return true


func handle(board,event: InputEventMouse,at: Vector2) -> bool:
	pointer = at
	if event is InputEventMouseMotion:
		if right_turn:
			var drag := at-initial
			var horizontal := absf(drag.x)>=absf(drag.y)
			axis = 1 if horizontal else 0
			preview(board,90*roundi((drag.x if horizontal else drag.y)/60.0))
			return true
		if orbit or right_orbit:
			if not right_orbit and event.shift_pressed:
				focus += (camera.basis.y*event.relative.y-camera.basis.x*event.relative.x)*span/(SIZE.y*board._scale())
			else:
				yaw -= event.relative.x*.009
				pitch = clampf(pitch-event.relative.y*.009,-PI*.5,PI*.5)
			update_camera()
			return true
		if not original.is_empty():
			if numeric=="":
				var p: Array = original[board.chosen]
				var center := Geo.bounds(p).get_center()
				var unit := project(center+Geo.UNITS[axis])-project(center)
				var delta := at-initial
				var value := delta.dot(unit)/unit.length_squared() if unit.length()>.03 else -delta.y*span/SIZE.y
				if mode=="rotate":
					preview(board,90*roundi((delta.x-delta.y)/52.0) if direct or delta.length()>10 else 90)
				else:
					var change := snappedi(roundi(value),1 if event.shift_pressed else board.step)
					preview(board,change+(int(p[4+axis]) if mode=="scale" else 0))
			return true
		if mating:
			hovered = pick(board.pieces,at,board.chosen) if AREA.has_point(at) else {}
		return false
	if not event is InputEventMouseButton:
		return false
	var button: int = event.button_index
	if button==MOUSE_BUTTON_RIGHT and not event.pressed:
		if right_turn:
			finish(board,true)
		right_orbit = false
		return true
	if right_turn or right_orbit:
		return true
	if button==MOUSE_BUTTON_MIDDLE:
		orbit = event.pressed and AREA.has_point(at)
		return true
	if not original.is_empty():
		if button==MOUSE_BUTTON_RIGHT and event.pressed:
			finish(board,false)
		elif button==MOUSE_BUTTON_LEFT and direct!=event.pressed:
			if mode=="rotate" and numeric!="" and int(numeric)%90!=0:
				board.message = "Поворот кратен 90°. Backspace — исправить"
			else:
				board.message = ""
				finish(board,true)
		return true
	if not event.pressed or not AREA.has_point(at):
		return false
	board.editing = -1
	if button in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		span = clampf(span*pow(1.14,-1 if button==MOUSE_BUTTON_WHEEL_UP else 1),4,Geo.MAX_COORD)
		update_camera()
		return true
	if button==MOUSE_BUTTON_RIGHT:
		if mating:
			finish(board,false)
			board.message = ""
			return true
		finish(board,false)
		board.message = ""
		if event.shift_pressed and board.chosen>=0:
			begin(board,"rotate",1,true)
			right_turn = true
		else:
			# Re-centre without changing the current zoom. Right-drag on the
			# background inspects the entire model, on a part it orbits that part.
			var span_before := span
			var hit_part := pick(board.pieces,at)
			if not hit_part.is_empty():
				focus = Geo.bounds(board.pieces[hit_part.index]).get_center()
			elif not board.pieces.is_empty():
				frame(board.pieces)
				span = span_before
			right_orbit = true
			update_camera()
		return true
	if button!=MOUSE_BUTTON_LEFT:
		return true
	board.message = ""
	if mating:
		var target := pick(board.pieces,at,board.chosen)
		if not target.is_empty():
			attach(board,target.index,target.normal,not event.shift_pressed)
		return true
	if board.chosen>=0 and not event.shift_pressed:
		var mid := Geo.bounds(board.pieces[board.chosen]).get_center()
		for i in 3:
			var end := _handle(mid,i)
			if end.distance_to(project(mid))>=18 and at.distance_to(end)<18:
				begin(board,mode,i,true)
				return true
	var hit := pick(board.pieces,at)
	board.chosen = hit.get("index",-1)
	if board.chosen>=0:
		board.finish = Plan.COLORS.find(board.pieces[board.chosen][7])
		if event.shift_pressed:
			if board.chosen in board.marked:
				board.marked.erase(board.chosen)
			else:
				board.marked.append(board.chosen)
		else:
			board.marked.clear()
	return true
