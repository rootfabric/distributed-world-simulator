extends Control
const Span = preload("beam_span.gd")
const GOLD := Color("ffc269")
const TEXT := Color("e0eaf1")
const MUTED := Color("92acbd")
const COOL := Color("74decd")
const DIM := Color("304252")
const scale_x := 900.0/4.15
const start := 800.0-1.93*scale_x
const step_y := 1.04*scale_x*cos(0.22)
var rig: Node3D


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func to_design(at: Vector2) -> Vector2:
	return (at-size*0.5)*900/size.y+Vector2(800,450)


func _text(x: float,y: float,s: String,px: int,color := TEXT) -> void:
	draw_string(ThemeDB.fallback_font,Vector2(x,y),s,HORIZONTAL_ALIGNMENT_LEFT,-1,px,color)


func _draw() -> void:
	var zoom := size.y/900.0
	draw_set_transform(size*0.5-Vector2(800,450)*zoom,0,Vector2.ONE*zoom)
	_text(58,49,"FABRIC    /    ИСПЫТАНИЕ НА ИЗГИБ",18,COOL)
	_text(58,94,"Три балки",35)
	_text(282,93,"4,8 м    ×    200 × 200 мм      /      два зажатых конца",19,MUTED)
	_text(956,47,"ЭНЕРГИЯ УДАРА    /    кДж",16,MUTED)
	for i in rig.ENERGY.size():
		var x: float = 956.0+i*98
		var selected: bool = i==rig.level
		draw_rect(Rect2(x,62,87,40),GOLD if selected else DIM)
		_text(x+9,89,str(i+1),14,Color("654125") if selected else MUTED)
		_text(x+32,90,("0,3" if i==0 else str(rig.ENERGY[i]/1000)),21,Color("13202b") if selected else TEXT)
	draw_line(Vector2(58,127),Vector2(1540,127),DIM,2)
	for i in 3:
		var y := 450.0+step_y*(i-1)
		var p: Span = rig.bodies[i].span
		var tint := GOLD if p.removed else COOL
		_text(58,y-39,p.profile.label,29)
		_text(58,y-4,p.state()+"   ·   "+str(p.hits)+" уд.",20,tint)
		_text(58,y+35,"Ост. изгиб",17,MUTED)
		_text(205,y+35,"%.1f мм"%(p.residual()*1000),19)
		_text(58,y+65,"Скол" if p.brittle else "Вмятина",18,MUTED)
		_text(205,y+65,"%.1f мм"%(p.max_dent()*1000),19)
		if not p.removed:
			_text(58,y+95,"Упр. прогиб",18,MUTED)
			_text(205,y+95,"%.1f мм"%(p.last_rebound*1000),19)
		else:
			_text(58,y+101,"Отделилось   %.1f кг"%(p.removed*p.kg),17,GOLD)
		for j in 7:
			var z := y+j*0.1*scale_x*cos(rig.PITCH)
			_text(1454,z+5,str(j*100),14,MUTED)
			draw_line(Vector2(1426,z),Vector2(1441,z),MUTED,1)
		draw_dashed_line(Vector2(start+28,y),Vector2(1385,y),Color(0.65,0.84,0.9,0.49),1.5,7)
		if p.last_x>0:
			var x := start+p.last_x*scale_x
			draw_line(Vector2(x-7,y-44),Vector2(x+7,y-44),GOLD,3)
		if i==rig.lane:
			var x: float = start+rig.aim*scale_x
			draw_line(Vector2(x,y-71),Vector2(x,y-40),GOLD,3)
			draw_colored_polygon(PackedVector2Array([Vector2(x-9,y-48),Vector2(x+9,y-48),Vector2(x,y-34)]),GOLD)
			_text(x+14,y-39,"%.2f м"%rig.aim,16,GOLD)
	for trail in rig.trails:
		var x: float = start+trail.x*scale_x
		var y: float = 450.0+(trail.lane-1)*step_y
		var at := Vector2(x,y-trail.to*scale_x*cos(rig.PITCH))
		draw_line(Vector2(x,y-82),at,Color(GOLD,trail.life),2)
		draw_circle(at,5+11*(1-trail.life),Color(GOLD,trail.life),false,2)
	for shot in rig.shots:
		draw_circle(Vector2(start+shot.x*scale_x,450.0+(shot.lane-1)*step_y-shot.y*scale_x*cos(rig.PITCH)),9,GOLD)
	_text(1454,195,"мм",14,MUTED)
	_text(58,866,"ЛКМ   Удар сверху         Пробел   Всем в центр         F   Всем по метке         1–6   Энергия         H   Сброс",21,TEXT)
	_text(1376,866,"Пролёты   %d"%rig.misses,18,MUTED)
