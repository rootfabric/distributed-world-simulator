extends Node3D
const W = preload("res://scripts/research/ecology/v2/living_patch/strata.gd")
const Geo = preload("strata_mesh.gd")
const SAVE := "user://eco-strata-m11.bin"
var model := W.new()
var camera := Camera3D.new()
var material := StandardMaterial3D.new()
var groups := {}
var nodes := {}
var counts := {}
var label := Label.new()
var heading := Label.new()
var status := Label.new()
var play: Button
var running := false
var rate := 1
var elapsed := 0.0
var top := false
var zoom := 1.0
var angle := 0.24
var canopy := true
var detail := false
var worker := Thread.new()
var near_mesh := {}
var focus := Vector3.ZERO
var pending := []
var ground_only := false
var section := false
var saved_zoom := 1.0
var grid := PackedVector3Array()
const BUSH_SCALE := [0.67,0.93,1.6,1.04,1.8,1.25]
const HERB_SCALE := [0.54,0.92,1.64,0.75]
const TONES := ["537e69","8caa54","aab653","396a52","639648","568d79","789640","9bb34d"]

# Distant crowns use overlapping lobes rather than individual leaves.
func proxy(kind: int,variant: int) -> Mesh:
	var g := Geo.new()
	var col := Color(TONES[kind])
	g.tube(Vector3.ZERO,Vector3.UP*0.82,0.075,0.025,Color("68503a"),5)
	var spire := kind==0 or kind==3
	for j in 9:
		var phase := j*2.4+variant
		var y := 0.34+0.06*j
		var spread := (1.0-y)*0.8 if spire else 0.52-0.05*variant
		var center := Vector3(cos(phase)*spread,y,sin(phase)*spread)
		if j==8:
			center=Vector3.UP*0.83
		var r := (0.99-y*0.83 if spire else 0.55)+0.055*sin(phase*3)
		var tone := col.lightened(0.11*y+0.045*cos(phase))
		g.tube(center-Vector3.UP*0.13,center,0.06,r,tone.darkened(0.13),5)
		g.tube(center,center+Vector3.UP*(0.19 if spire else 0.16),r,0.035,tone,5)
	return g.mesh.commit()


func _ready():
	get_viewport().msaa_3d=Viewport.MSAA_DISABLED
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color("152931")
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color("fff6e1")
	env.ambient_light_energy=0.70
	world.environment=env
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees=Vector3(-49,-42,0)
	sun.light_color=Color("fff2cf")
	sun.light_energy=0.93
	sun.shadow_enabled=true
	sun.shadow_bias=0.035
	sun.directional_shadow_max_distance=600
	add_child(sun)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.far=700
	add_child(camera)
	orient()
	material.vertex_color_use_as_albedo=true
	material.cull_mode=BaseMaterial3D.CULL_DISABLED
	var land := MeshInstance3D.new()
	land.mesh=Geo.new().relief()
	land.position.y=-0.045
	land.material_override=material
	add_child(land)
	for i in W.COUNT:
		grid.append(Geo.surface(i%64*4-126,i/64*4-126))
	for j in 4:
		group(-10-j,Geo.new().herb(j))
	group(-2,Geo.new().fallen())
	for i in 18:
		group(i,proxy(i/3,i%3))
		group(18+i,Geo.new().shrub(i/3,i%3))
	panel()
	redraw()

func orient():
	var pitch := 0.115 if section else (1.5706 if top else 0.76)
	var yaw := 0.0 if top or section else angle
	camera.near=354.0 if section else 0.05
	camera.far=380.0 if section else 700.0
	camera.size=27.0 if section else (281.0 if top else 269.0)*zoom
	var target := focus+Vector3(-cos(yaw),0,sin(yaw))*camera.size*0.166+Vector3.UP*(8.7 if section else 4.0)
	camera.position=target+Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*365
	camera.look_at(target)
	if detail!=(zoom<0.32) and not groups.is_empty():
		detail=zoom<0.32
		finish()
		redraw()

func group(id: int,mesh: Mesh):
	var node := MultiMeshInstance3D.new()
	# Instances are repacked each step, so indices do not track physical objects.
	node.physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
	var mm := MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.use_colors=true
	mm.mesh=mesh
	mm.instance_count=1 if id>=100 else (W.COUNT*2 if id>=0 and id<18 else W.COUNT)
	mm.visible_instance_count=0
	node.multimesh=mm
	node.material_override=material
	if id<=-10:
		node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	groups[id]=mm
	nodes[id]=node
	counts[id]=0

# Prepare transforms away from the render thread. Only publish() touches MultiMesh.
static func put(batch: Array,id: int,at: Vector3,yaw: float,size: Vector3,tint: Color):
	batch.append(id)
	batch.append(Transform3D(Basis(Vector3.UP,yaw)*Basis.from_scale(size),at))
	batch.append(tint)

func prepare(close_up: bool,show_trees: bool,center: Vector3,herbs_only: bool) -> Array:
	var batch := []
	var d := model.data
	for i in W.COUNT:
		var a := i*W.WIDTH
		var site := grid[i]
		# A section cuts the foreground away in the view only.
		var in_strip := not section or (site.z-center.z<=6 and site.z-center.z>=-9)
		var soil := model.landing[i]
		if in_strip and soil>=0 and d[soil+W.GRASS] and (not close_up or site.distance_squared_to(center)<115*115):
			# Draw a representative mixture without multiplying the grass triangle budget.
			var sample := (i*641+13)%d[soil+W.GRASS]
			var guild := 0
			while guild<3 and sample>=d[soil+W.DRY+guild]:
				sample-=d[soil+W.DRY+guild]
				guild+=1
			var scale_y := float(HERB_SCALE[guild])*clampf(d[soil+W.GRASS]/44.0,0.45,1.4)
			put(batch,-10-guild,site,(i%4)*PI/2,Vector3(1,scale_y,1),Color.WHITE.darkened(d[soil+W.SHADOW]/3600.0))
		if herbs_only:
			continue
		var pos := Geo.surface(d[a+W.X]*0.01-128,d[a+W.Z]*0.01-128)
		if section and (pos.z-center.z>6 or pos.z-center.z< -9):
			continue
		if close_up and pos.distance_squared_to(center)>120*120:
			continue
		var yaw := i*2.39996
		if d[a+W.LOG]>4:
			var length := minf(6.0,0.04*d[a+W.LOG])
			put(batch,-2,pos+Vector3.UP*0.11,yaw,Vector3(length,3,3),Color.WHITE.darkened(0.25))
		if d[a+W.BUSH]>0:
			var r := d[a+W.BUSH_MASS]*0.045
			var offset := Geo.surface(d[a+W.BASE_X]*0.01-128+sin(yaw),d[a+W.BASE_Z]*0.01-128+cos(yaw))
			put(batch,18+(d[a+W.BUSH]-1)*3+i%3,offset,-yaw,Vector3(r,r*float(BUSH_SCALE[d[a+W.BUSH]-1]),r),Color("d6ed9c"))
		if d[a+W.SAPLING]>0:
			var r := d[a+W.SAPLING]*0.043
			put(batch,(d[a+W.YOUNG]-1)*3+i%3,Geo.surface(d[a+W.SAP_X]*0.01-128,d[a+W.SAP_Z]*0.01-128),yaw,Vector3(r,2*r,r),Color("efffc2"))
		if show_trees and d[a+W.SPECIES]>0:
			var r := d[a+W.RADIUS]*0.01
			var height := d[a+W.HEIGHT]*0.01
			var tint := Color("bddeee").lerp(Color("ffdc8c"),0.5+0.46*sin(i*43.33))
			if d[a+W.STRESS]>4:
				tint=Color("ff903a")
			var kind := d[a+W.SPECIES]-1
			var id := kind*3+posmod(i+d[a+W.GENE]+d[a+W.BRANCHES],3)
			if close_up and pos.distance_squared_to(center)<24*24:
				id=100+i
			put(batch,id,pos,yaw,Vector3(r,height,r),tint)
	return [model.stats(),batch]

func redraw():
	publish(prepare(detail,canopy,focus,ground_only))

func publish(packet: Array):
	var n: Array = packet[0]
	var batch: Array = packet[1]
	var d := model.data
	pending.clear()
	var active := {}
	for id in groups:
		counts[id]=0
	for j in range(0,batch.size(),3):
		var id: int = batch[j]
		if id>=100:
			var i := id-100
			var a := i*W.WIDTH
			var kind := d[a+W.SPECIES]-1
			active[id]=true
			var key := hash([model.seed_value,i,d[a+W.BIRTHS],kind,d[a+W.GENE]])
			var revision := Vector2i(key%2147483647,d[a+W.BRANCHES])
			if not groups.has(id):
				group(id,groups[kind*3+i%3].mesh)
			if near_mesh.get(id)!=revision:
				pending.append([id,revision,kind,d[a+W.GENE]])
		var mm: MultiMesh = groups[id]
		var index: int = counts[id]
		mm.set_instance_transform(index,batch[j+1])
		mm.set_instance_color(index,batch[j+2])
		counts[id]=index+1
	for id in groups.keys():
		if id>=100 and not active.has(id):
			groups[id].visible_instance_count=0
			nodes[id].queue_free()
			nodes.erase(id)
			groups.erase(id)
			near_mesh.erase(id)
			counts.erase(id)
		else:
			groups[id].visible_instance_count=counts[id]
	heading.text="Шаг  %05d"%model.tick
	label.text=("Покрытие крон    %.1f %%\nДеревья    %d\nПодрост    %d\nКустарники    %d\nТри яруса    %d точек\n\nКусты    свет / тень\nСухие    %d / %d\nУмеренные    %d / %d\nВлажные    %d / %d\n\nМасса трав    %d\nТеневая    %d")%[n[10]/655.36,n[3]+n[4],n[2],n[1],n[28],n[18],n[19],n[20],n[21],n[22],n[23],n[0],n[27]]
	status.text=("Засуха" if model.drought else "Сезонные осадки")+(" · срез" if section else (" · травы" if ground_only else (" · подлесок" if not canopy else "")))
	play.text="Пауза" if running else "Пуск"

func caption(box: Control,item: Label,title: String,size: int,tone: String):
	item.text=title
	item.add_theme_font_size_override("font_size",size)
	item.add_theme_color_override("font_color",Color(tone))
	box.add_child(item)

func panel():
	var layer := CanvasLayer.new()
	add_child(layer)
	var bg := ColorRect.new()
	bg.color=Color("0d2028")
	bg.size=Vector2(330,1200)
	layer.add_child(bg)
	var box := VBoxContainer.new()
	box.position=Vector2(22,27)
	box.add_theme_constant_override("separation",11)
	layer.add_child(box)
	caption(box,Label.new(),"ЭКОЛОГИЯ    /    M11",16,"92d3ad")
	caption(box,Label.new(),"Ярусы леса",31,"f6f5df")
	caption(box,Label.new(),"256 × 256 м   ·   6,55 га",19,"bdd1cd")
	caption(box,heading,"",27,"f5d28e")
	caption(box,label,"",16,"e0ece6")
	caption(box,status,"",15,"99d5b6")
	for row in [["Пуск","Шаг","Темп"],["Сверху","Полог","Засуха"],["Травы","Центр","Сначала"],["Запись","Открыть","Срез"]]:
		var line := HBoxContainer.new()
		box.add_child(line)
		for op in row:
			var b := Button.new()
			b.text=op
			b.custom_minimum_size=Vector2(91,36)
			if op=="Пуск":
				play=b
			b.pressed.connect(action.bind(op,b))
			line.add_child(b)
	caption(box,Label.new(),"Колесо — масштаб\nПКМ — поворот   ·   Пробел — пуск\nСтрелки — перемещение",15,"99b5b8")

func action(op: String,b: Button):
	finish()
	match op:
		"Пуск": running=not running
		"Темп":
			rate=rate*2 if rate<8 else 1
			b.text="Темп ×%d"%rate
		"Шаг":
			running=false
			model.step()
		"Сначала":
			running=false
			model=W.new()
		"Срез":
			section=not section
			if section:
				saved_zoom=zoom
				zoom=0.12
				top=false
				canopy=true
				ground_only=false
			else:
				zoom=saved_zoom
			orient()
		"Сверху":
			if section:
				section=false
				zoom=saved_zoom
			top=not top
			orient()
		"Полог":
			ground_only=false
			canopy=not canopy
		"Травы": ground_only=not ground_only
		"Центр":
			focus=Vector3.ZERO
			orient()
		"Засуха": model.drought=not model.drought
		"Запись":
			var f := FileAccess.open(SAVE,FileAccess.WRITE)
			if f and f.store_buffer(model.snapshot()):
				status.text="Сохранено на шаге %d"%model.tick
			else:
				status.text="Ошибка записи"
			return
		"Открыть":
			running=false
			if not FileAccess.file_exists(SAVE) or not model.restore(FileAccess.get_file_as_bytes(SAVE)):
				status.text="Нет совместимого снимка"
				return
	redraw()

# The worker owns the model until the next handoff. Rendering uses the last batch.
func advance(steps: int,close_up: bool,show_trees: bool,center: Vector3,herbs_only: bool) -> Array:
	for i in steps:
		model.step()
	return prepare(close_up,show_trees,center,herbs_only)

func finish():
	if worker.is_started():
		publish(worker.wait_to_finish())

func _exit_tree():
	if worker.is_started():
		worker.wait_to_finish()

func stream():
	var start := Time.get_ticks_usec()
	while not pending.is_empty() and Time.get_ticks_usec()-start<2000:
		var job: Array = pending.pop_back()
		var revision: Vector2i = job[1]
		groups[job[0]].mesh=Geo.new().crown(job[2],job[3],revision.y,revision.x)
		near_mesh[job[0]]=revision

func _process(delta: float):
	stream()
	if worker.is_started() and not worker.is_alive():
		finish()
	if running:
		elapsed+=delta
		if elapsed>=0.125 and not worker.is_started():
			elapsed=0.0
			if worker.start(advance.bind(rate,detail,canopy,focus,ground_only))!=OK:
				publish(advance(rate,detail,canopy,focus,ground_only))

func _unhandled_input(event: InputEvent):
	if event is InputEventKey and event.pressed and not event.echo and event.keycode==KEY_SPACE:
		action("Пуск",play)
	elif event is InputEventKey and event.pressed and event.keycode in [KEY_UP,KEY_DOWN,KEY_LEFT,KEY_RIGHT]:
		finish()
		var shift := Vector3(int(event.keycode==KEY_RIGHT)-int(event.keycode==KEY_LEFT),0,int(event.keycode==KEY_DOWN)-int(event.keycode==KEY_UP))
		focus=(focus+shift.rotated(Vector3.UP,0.0 if top or section else angle)*12).clamp(Vector3(-119,0,-119),Vector3(119,0,119))
		orient()
		if detail:
			redraw()
	elif not section and event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		zoom=clampf(zoom*(0.87 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.15),0.12,1.5)
		orient()
	elif not section and event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		angle-=event.relative.x*0.006
		orient()
