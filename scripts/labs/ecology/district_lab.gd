extends Node3D
const W = preload("res://scripts/research/ecology/v2/living_patch/district.gd")
const Geo = preload("district_mesh.gd")
const SAVE := "user://eco-district-m14.bin"
const Wrap = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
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
var visible_tiles := 0
var overlay := false
var lod := 3
var blend := 0.0
var turf := ImageTexture.new()
var turf_material := ShaderMaterial.new()
var triangles := {}
var view_radius := 500.0
var reference_view := false
const LABELS := ["ближний","средний","дальний","группы"]
const GRASSES := [Color("c0a449"),Color("96ab48"),Color("708a38"),Color("427454")]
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
	get_viewport().size_changed.connect(orient)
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
	sun.directional_shadow_max_distance=2200
	add_child(sun)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.far=2600
	add_child(camera)
	orient()
	material.vertex_color_use_as_albedo=true
	material.cull_mode=BaseMaterial3D.CULL_DISABLED
	var land := MeshInstance3D.new()
	land.mesh=Geo.new().relief()
	land.position.y=-0.045
	var shader := Shader.new()
	shader.code="""shader_type spatial;
	render_mode cull_disabled;
	uniform sampler2D meadow : source_color, filter_linear, repeat_disable;
	varying vec3 pos;
	void vertex(){ pos=VERTEX; }
	void fragment(){
		vec3 c=texture(meadow,pos.xz/1000.0+0.5).rgb;
		float fleck=fract(sin(dot(floor(pos.xz*3.0),vec2(41.2,73.1)))*1732.7);
		ALBEDO=pos.y< -2.6 ? COLOR.rgb : c*(0.44+0.17*fleck);
	}"""
	turf_material.shader=shader
	turf.set_image(Image.create(125,125,false,Image.FORMAT_RGB8))
	turf_material.set_shader_parameter("meadow",turf)
	land.material_override=turf_material
	add_child(land)
	for i in W.COUNT:
		grid.append(Geo.surface(i%125*8-496,i/125*8-496))
	for j in 4:
		group(-10-j,Geo.new().herb(j))
		group(-20-j,Geo.new().flowers(j))
	for j in 6:
		group(60+j,Geo.new().cluster(Color(TONES[j]),j in [0,3]))
		group(40+j,Geo.new().distant(Color(TONES[j]),j in [0,3],false))
		group(50+j,Geo.new().distant(Color(["a49b49","758944","b4b441","5f893a","779a56","408363"][j]),false,true))
	group(-2,Geo.new().fallen())
	for i in 18:
		group(i,proxy(i/3,i%3))
		group(18+i,Geo.new().shrub(i/3,i%3))
	panel()
	redraw()

func orient():
	var pitch := 0.115 if section else (1.5706 if top else 0.76)
	var yaw := 0.0 if top or section else angle
	camera.near=1229.0 if section else 0.05
	camera.far=1255.0 if section else 2600.0
	camera.size=27.0 if section else (1096.0 if top else 1051.0)*zoom
	var target := focus+Vector3(-cos(yaw),0,sin(yaw))*camera.size*0.166+Vector3.UP*(8.7 if section else 4.0)
	camera.position=target+Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*1240
	camera.look_at(target)
	# Orthographic projection: pixels per metre, not camera distance.
	var extent := get_viewport().get_visible_rect().size
	var ppm := minf(extent.y,1080.0)/camera.size
	var mix_level := smoothstep(1.12,2.1,ppm) if not reference_view else 1.0
	var next := 3 if mix_level<1 else (2 if ppm<5.4 else (1 if ppm<12 else 0))
	if reference_view:
		next=0
	var reach := ceilf((camera.size*(0.85+extent.x/maxf(1,extent.y)*0.5)+20)/16)*16
	if blend!=mix_level or next!=lod or view_radius!=reach:
		finish()
		blend=mix_level
		lod=next
		view_radius=reach
		detail=lod==0
		if not groups.is_empty():
			redraw()

func group(id: int,mesh: Mesh):
	var node := MultiMeshInstance3D.new()
	# Instances are repacked each step, so indices do not track physical objects.
	node.physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
	var mm := MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.use_colors=true
	mm.mesh=mesh
	triangles[id]=mesh.surface_get_array_len(0)/3
	mm.instance_count=1 if id>=100 else (4096 if id>=60 else 256)
	mm.visible_instance_count=0
	node.multimesh=mm
	node.material_override=material
	if id<=-10 or id>=50 and id<56:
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
	if model.data.is_empty():
		return []
	var patches := {}
	var phase := model.tick%384
	var ground := Image.create(125,125,false,Image.FORMAT_RGB8)
	visible_tiles=0
	for b in 625:
		var d: PackedInt32Array = model.tiles[b]
		var origin := Vector3(b%25*40-480,0,b/25*40-480)
		if origin.distance_to(center)>view_radius+30:
			continue
		visible_tiles+=1
		for j0 in 25:
			var x := b%25*5+j0%5
			var z := b/25*5+j0/5
			var i := x+z*125
			var site := grid[i]
			var g := j0*W.GROUND
			var grass := 0
			var color := Color(0,0,0,0)
			var guild := 0
			for j in 4:
				var m := d[g+W.DRY+j]
				grass+=m
				color+=GRASSES[j]*m
				if m>d[g+W.DRY+guild]:
					guild=j
			var tint := Color("886b43").lerp(color/maxi(1,grass),minf(1,grass/26.0))
			tint=tint.lerp(Color("719353") if d[g+W.WET]>520 else Color("c29248"),0.44).darkened(0.07*sin(0.831*i+cos(3.79*i)))
			if lod==3 and not herbs_only:
				tint=tint.lerp(Color("496635"),minf(0.8,d[g+W.BUSH_MASS]*0.025)*(1-blend))
			if overlay and (x%5==0 or z%5==0):
				tint=tint.lightened(0.45)
			ground.set_pixel(x,z,tint.darkened(d[g+W.SHADOW]/4200.0))
			var dist := site.distance_to(center)
			if dist<view_radius and (not section or (site.z-center.z<=6 and site.z-center.z>=-9)):
				if close_up and (reference_view or dist<35) and grass:
					var sy := float(HERB_SCALE[guild])*clampf(grass/110.0,0.48,1.4)
					if d[g+W.FLOWERS]&(1<<guild):
						put(batch,-20-guild,site,i,Vector3(1.9,sy,1.9),Color.WHITE)
					put(batch,-10-guild,site,(i%4)*PI/2,Vector3(1.9,sy,1.9),Color.WHITE)
				if not herbs_only:
					if lod<2 and d[g+W.LOG]>4:
						put(batch,-2,site+Vector3.UP*0.11,i*2.4,Vector3(minf(6.0,0.04*d[g+W.LOG]),3,3),Color.WHITE.darkened(0.25))
		if herbs_only:
			continue
		for a in range(W.BASE,d.size(),W.STEM):
			var i: int = b*1024+(a-W.BASE)/W.STEM
			if d[a]>6:
				if blend==0 and show_trees:
					continue
				var pos := Vector3(d[a+W.X]*0.01-500,0,d[a+W.Z]*0.01-500)
				var dist := pos.distance_to(center)
				if dist>view_radius or (section and (pos.z-center.z>6 or pos.z-center.z< -9)):
					continue
				var k := d[a]-7
				var r := d[a+W.MASS]*0.045*(sqrt(blend) if show_trees else 1.0)
				var id := 50+k if lod>=2 or (not reference_view and dist>60) else 18+k*3+posmod(d[a+W.FAMILY],3)
				put(batch,id,Geo.surface(pos.x,pos.z),d[a+W.BIRTHS]*2.4,Vector3(r,r*float(BUSH_SCALE[k]),r),Color("d6ed9c")*season_color(2,phase))
				continue
			if herbs_only or not d[a] or (not show_trees and d[a+W.MASS]>=16):
				continue
			var pos := Geo.surface(d[a+W.X]*0.01-500,d[a+W.Z]*0.01-500)
			if section and (pos.z-center.z>6 or pos.z-center.z< -9):
				continue
			var distance := pos.distance_to(center)
			if distance>view_radius:
				continue
			var r := d[a+W.RADIUS]*0.01
			var height := d[a+W.HEIGHT]*0.01
			if lod>=2 and height<1.6:
				continue
			var kind := d[a]-1
			if lod==3:
				# Warp the grouping grid in world space so its edges do not track soil cells.
				var x := pos.x+7*sin(pos.z*0.11)+3*cos(pos.x*0.13)
				var z := pos.z+6*cos(pos.x*0.12)+3*sin(pos.z*0.1)
				var patch := floori(x/16)+80*floori(z/16)
				if not patches.has(patch):
					patches[patch]=[0,Vector3.ZERO,0.0,kind,0.0]
				var entry: Array = patches[patch]
				entry[0]+=1
				entry[1]+=pos
				entry[2]=maxf(height,entry[2])
				if posmod(hash([patch,d[a+W.BIRTHS]]),entry[0])==0:
					entry[3]=kind
				entry[4]+=r*r
				if blend==0:
					continue
				r*=sqrt(blend)
			var id := 40+kind if lod>=2 or (not reference_view and distance>80) or height<1.6 else kind*3+posmod(d[a+W.BIRTHS]+d[a+W.GENE],3)
			var yaw := d[a+W.BIRTHS]*2.39996
			if close_up and not reference_view and distance<23 and height>3:
				id=100+i
				yaw=0
			else:
				pos+=Vector3(d[a+W.DX],0,d[a+W.DZ])*0.01
			var leaf := Color("b8dcee").lerp(Color("ffdc8c"),0.5+0.46*sin(d[a+W.BIRTHS]*43.33))
			put(batch,id,pos,yaw,Vector3(r,height,r),leaf*season_color(kind,phase))
	for patch in patches:
		var entry: Array = patches[patch]
		var pos: Vector3 = entry[1]/float(entry[0])
		var r := minf(13.0,1.12*sqrt(entry[4]))*sqrt(1-blend)
		put(batch,60+int(entry[3]),pos,patch*2.4,Vector3(r,entry[2],r),season_color(entry[3],phase))
	return [model.stats(),batch,ground]

static func season_color(kind: int,phase: int) -> Color:
	if kind in [0,3]:
		return Color.WHITE
	if phase>=288:
		return Color("997962")
	return Color.WHITE.lerp(Color("ff8637"),smoothstep(224,288,phase))

func triangle_count() -> int:
	var total := 0
	for id in groups:
		total+=int(counts[id])*int(triangles[id])
	return total

func redraw():
	publish(prepare(detail,canopy,focus,ground_only))

func publish(packet: Array):
	if packet.is_empty() or model.error!="":
		running=false
		status.text=model.error
		return
	turf.update(packet[2])
	var n: Array = packet[0]
	var batch: Array = packet[1]
	pending.clear()
	var active := {}
	for id in groups:
		counts[id]=0
	if not batch.is_empty():
		var needed := {}
		for j in range(0,batch.size(),3):
			var id: int = batch[j]
			if id<100:
				needed[id]=needed.get(id,0)+1
		for id in needed:
			if groups[id].instance_count<needed[id]:
				groups[id].instance_count=nearest_po2(needed[id])
	for j in range(0,batch.size(),3):
		var id: int = batch[j]
		if id>=100:
			var i := id-100
			var d: PackedInt32Array = model.tiles[i/1024]
			var a := W.BASE+i%1024*W.STEM
			var kind := d[a]-1
			active[id]=true
			var ripe := d[a+W.MASS]>=60 and d[a+W.AGE]>=34
			var key := hash([model.seed_value,d[a+W.BIRTHS],kind,d[a+W.GENE]])%2147483647
			var limbs := d.slice(a+W.LIMBS,a+W.STEM)
			var lean := Vector3(d[a+W.DX],0,d[a+W.DZ])/maxi(1,d[a+W.RADIUS])
			var revision := hash([ripe,model.tick%384/32,key,limbs,d[a+W.DX]/15,d[a+W.DZ]/15])
			if not groups.has(id):
				group(id,groups[kind*3+i%3].mesh)
			if near_mesh.get(id)!=revision:
				pending.append([id,revision,kind,d[a+W.GENE],limbs,key,lean,model.tick%384,ripe])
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
			triangles.erase(id)
		else:
			groups[id].visible_instance_count=counts[id]
	heading.text="Шаг  %05d"%model.tick
	label.text=("Покрытие крон    %.1f %%\nДеревья    %d\nПодрост    %d\nКустарники    %d\nТри яруса    %d точек\n\nКусты    свет / тень\nСухие    %d / %d\nУмеренные    %d / %d\nВлажные    %d / %d\n\nМасса трав    %d\nТеневая    %d")%[n[10]/10000.0,n[3]+n[4],n[2],n[1],n[28],n[18],n[19],n[20],n[21],n[22],n[23],n[0],n[27]]
	status.text="LOD · "+LABELS[lod]+"    "+("Засуха" if model.drought else ["Весна","Весна","Лето","Лето","Осень","Зима"][model.tick%384/64])+(" · срез" if section else (" · травы" if ground_only else (" · подлесок" if not canopy else "")))
	status.text+=" · %d уч."%visible_tiles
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
	caption(box,Label.new(),"ЭКОЛОГИЯ    /    M14",16,"92d3ad")
	caption(box,Label.new(),"Динамика леса",31,"f6f5df")
	caption(box,Label.new(),"1 × 1 км   ·   100 га",19,"bdd1cd")
	caption(box,heading,"",27,"f5d28e")
	caption(box,label,"",16,"e0ece6")
	caption(box,status,"",15,"99d5b6")
	for row in [["Пуск","Шаг","Темп"],["Сверху","Полог","Засуха"],["Травы","Центр","Сначала"],["Запись","Открыть","Срез"],["Участки"]]:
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
			rate=rate*4 if rate<64 else 1
			b.text="Темп ×%d"%rate
		"Шаг":
			running=false
			model.step()
		"Сначала":
			running=false
			model.shutdown()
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
		"Участки": overlay=not overlay
		"Засуха": model.drought=not model.drought
		"Запись":
			var f := FileAccess.open(SAVE,FileAccess.WRITE)
			if f and f.store_buffer(Wrap.encode({"state":model.snapshot()})):
				status.text="Сохранено на шаге %d"%model.tick
			else:
				status.text="Ошибка записи"
			return
		"Открыть":
			running=false
			var bytes := FileAccess.get_file_as_bytes(SAVE) if FileAccess.file_exists(SAVE) else PackedByteArray()
			var stored = null
			if bytes.size()>=33 and bytes.size()<W.BYTES+1024 and Wrap.checksum(bytes.slice(32))==bytes.slice(0,32):
				stored=bytes_to_var(bytes.slice(32))
			if not stored is Dictionary or not stored.get("state") is PackedByteArray or not model.restore(stored.state):
				status.text="Нет совместимого снимка"
				return
	redraw()

# The worker owns the model until the next handoff. Rendering uses the last batch.
func advance(steps: int,close_up: bool,show_trees: bool,center: Vector3,herbs_only: bool) -> Array:
	model.step(steps)
	return prepare(close_up,show_trees,center,herbs_only)

func finish():
	if worker.is_started():
		publish(worker.wait_to_finish())

func _exit_tree():
	if worker.is_started():
		worker.wait_to_finish()
	model.shutdown()

func stream():
	var start := Time.get_ticks_usec()
	while not pending.is_empty() and Time.get_ticks_usec()-start<2000:
		var job: Array = pending.pop_back()
		var mesh := Geo.new().individual(job[2],job[3],job[4],job[5],job[6],job[7],job[8])
		groups[job[0]].mesh=mesh
		triangles[job[0]]=mesh.surface_get_array_len(0)/3
		near_mesh[job[0]]=job[1]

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
		focus=(focus+shift.rotated(Vector3.UP,0.0 if top or section else angle)*12).clamp(Vector3(-486,0,-486),Vector3(486,0,486))
		orient()
		redraw()
	elif not section and event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		zoom=clampf(zoom*(0.87 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.15),0.025,1.5)
		orient()
	elif not section and event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		angle-=event.relative.x*0.006
		orient()
