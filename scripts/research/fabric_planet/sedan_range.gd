extends "ev_range.gd"
const Sedan = preload("sedan_car.gd")
const Session = preload("sedan_session.gd")
@export var lyra := false
@export var b2 := false
const B2_FILE := "user://fabric_b2_v1.bin"
const LYRA_FILE := "user://fabric_lyra_v1.bin"
var rig: Sedan
var session: Session
var selected := 3
var count := 10000
var heavy := false
var last_delta := {}
var info: Label
var last_crash := 0


func _ready() -> void:
	super._ready()
	DisplayServer.window_set_title("FABRIC    /    Blender    /    Лира GT" if lyra else "FABRIC    /    S7–S10    /    Большой седан")


func _hud() -> void:
	for i in 4:
		var x := 24+390*i
		_box(x,20,382,103)
		_label(x+20,34,["B2   /   ЛИРА GT" if b2 else "ЛИРА   /   GT" if lyra else "S10   /   СЕДАН","БАТАРЕЯ   /   СЕТЬ","ДВЕРЬ   /   ПЕТЛИ","FABRIC   /   СБОРКА"][i],17,GOLD if i==0 else MINT)
		gauges.append(_label(x+20,66,"",21,Color.WHITE))
	_box(24,737,1552,149)
	for i in 5:
		buttons.append(_button(40+i*143,748,136,str(i+1)+"   "+ROUNDS[i][2],_select.bind(i)))
	_button(760,748,150,"E   Дверь",_action.bind("door"))
	_button(920,748,150,"L   Замок",_action.bind("lock"))
	_button(1080,748,150,"B   Кабель",_action.bind("wire"))
	_button(1240,748,150,"F   Показ",_start)
	_button(1400,748,155,"H   Сброс",reset)
	message = _label(45,806,"",18,GOLD)
	info = _label(45,832,"",17,DIM)
	_label(45,856,"WASD   Ехать     Пробел   Тормоз     C   Камера     ЛКМ   Огонь     ПКМ   Обзор     R   Урон     N   Ячейки     V   Усиление     F5 / F9   Сохранить / Загрузить",17,DIM)


func _replace(vehicle: Sedan,room: Session) -> void:
	if car:
		car.free()
	rig = vehicle
	car = vehicle
	session = room
	last_crash = 0
	count = rig.spec.pack.recipe.n
	heavy = rig.spec.reinforced
	flights.clear()
	held.clear()
	firing = false
	orbiting = false
	demo = 0
	chase = false
	hits = 0
	selected = 3
	yaw = 0.68
	pitch = 0.195 if lyra else 0.255
	distance = 8.35 if lyra else 8.6
	_select(0)
	message.text = "B2    •    1 — вмятина, 2–5 — пробитие. Стреляйте в капот, крышу и крылья." if b2 else "Tab выбирает дверь. Клавиша E открывает её. Для столкновения разгонитесь до ограждения."
	_follow()
	_readout()


func reset() -> void:
	var v := Sedan.new(count,heavy,lyra,b2)
	add_child(v)
	_replace(v,Session.new(v))


func _start() -> void:
	reset()
	demo = 1


func _action(key: String) -> void:
	demo = 0
	session.command("observer",key,rig.spec.doors[selected])
	message.text = rig.last_hit
	_readout()


func shoot(pixel: Vector2) -> void:
	timer = 0.15
	var ray := camera.project_ray_normal(pixel)
	var hit := car.pick(camera.position,ray)
	if not hit:
		message.text = "Снаряд пройдёт мимо кузова"
		return
	session.fire("observer",flights,hit.world,ray,ROUNDS[ammo],ammo==4)


func _drive() -> void:
	session.drive(int(held.has(KEY_W))-int(held.has(KEY_S)),int(held.has(KEY_A))-int(held.has(KEY_D)),held.has(KEY_SPACE))


func _readout() -> void:
	var m := rig.spec
	if rig.crash.count>last_crash and not rig.crash.pending:
		message.text = "Удар %.1f км/ч    /    Потеря %.1f кДж    /    Разрывов %d    /    Пик обработки %.2f мс"%[rig.crash.normal_speed*3.6,rig.crash.joules*0.001,m.graph.broken,rig.crash.worst_us*0.001]
		last_crash = rig.crash.count
	var door: Sedan.Door = rig.gates[m.doors[selected]]
	var wire := "Обрыв" if not m.wire_ok else ("Отказ" if m.pack_failed else "%.2f кВт"%(m.watts/1000))
	gauges[0].text = "%.1f км/ч    •    %d кол."%[car.speed()*3.6,m.wheels_live.size()]
	gauges[1].text = "%.1f %%     %s"%[m.reserve(m.battery)*100/m.PACK_J,wire]
	gauges[2].text = "%d    %s   %d/2"%[selected+1,door.door_state(),door.hinges()]
	gauges[3].text = "%d ячеек    •    тел %d"%[count,rig.bodies.size()+rig.scrap.size()]
	info.text = "Tab   Выбор двери     G   Фары     U   Выгрузить ящик     X   Разрез     K J I O   Удар     •     %s     •     %.0f кг     •     Последний удар %.2f мс"%["Усиленная балка" if heavy else "Штатная балка",rig.main.mass,rig.last_us/1000.0]
	if rig.delta_ids:
		last_delta = session.delta()
	if b2:
		info.text = "B2   •   Капот, крыша, крылья     /     Удалено граней  %d     /     Обновлено участков  %d     /     Последний удар  %.2f мс"%[rig.hit_faces,rig.local_bakes,rig.last_us/1000.0]
	status = JSON.stringify({"lost_faces":rig.hit_faces,"tiles":rig.local_bakes,"cells":count,"parts":m.parts.size(),"door":selected,"angle":door.joint.angle,
		"pins":door.hinges(),"holes":door.outer.sheet.lost,"wire":m.wire_ok,"watts":m.watts,"lights":m.lights,
		"bodies":rig.bodies.size(),"parked":rig.parked,"visits":rig.visits,"speed":rig.speed(),"heat":rig.heat,
		"hits":hits,"demo":demo,"x":rig.main.position.x,"impacts":rig.impact_count,"revision":session.revision,"crashes":rig.crash.count,"pending":rig.crash.pending.size(),"broken":m.graph.broken})


func _input(event: InputEvent) -> void:
	super._input(event)
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: int = event.physical_keycode if event.physical_keycode else event.keycode
	match key:
		KEY_O: launch_crash(16,true)
		KEY_K: launch_crash(7)
		KEY_J: launch_crash(16)
		KEY_I: launch_crash(26)
		KEY_E: _action("door")
		KEY_L: _action("lock")
		KEY_B: _action("wire")
		KEY_G: _action("lights")
		KEY_U: _action("unload")
		KEY_TAB:
			selected = (selected+1)%4
			_readout()
		KEY_X:
			var d: Sedan.Door = rig.gates[rig.spec.doors[selected]]
			d.show_inside(not d.cutaway)
		KEY_N:
			count = 1000 if count==100000 else count*10
			reset()
		KEY_V:
			heavy = not heavy
			reset()
		KEY_F5:
			message.text = "Состояние записано" if session.save_file(B2_FILE if b2 else (LYRA_FILE if lyra else Session.FILE)) else "Ошибка записи"
		KEY_F9:
			var data := Session.read_file(B2_FILE if b2 else (LYRA_FILE if lyra else Session.FILE))
			if data:
				var v := Sedan.new(data.count,data.heavy,lyra,b2)
				add_child(v)
				var room := Session.new(v)
				if room.restore(data):
					_replace(v,room)
					message.text = "Состояние восстановлено"
					return
				v.free()
			message.text = "Нет подходящего сохранения"


func _show() -> void:
	var door: Sedan.Door = rig.gates[rig.spec.doors[selected]]
	match demo:
		1:
			session.command("observer","lights")
			rig.operate(rig.spec.doors[selected])
			message.text = "Дверь поворачивается на двух петлях. Кузов остаётся одним телом."
		125:
			rig.operate(rig.spec.doors[selected])
		250:
			_select(0)
			shoot(camera.unproject_position(door.leaf.to_global(Vector3(0.71,0.68,0.15))))
		320:
			_select(4)
			shoot(camera.unproject_position(door.leaf.to_global(Vector3(1.08,0.48,0.14))))
		380:
			held = {KEY_W:true}
			message.text = "Разгон на четырёх электромоторах"
		520:
			held.clear()
			session.command("observer","wire")
			message.text = "Обрыв кабеля. Машина движется по инерции."
		600:
			session.command("observer","wire")
			held = {KEY_W:true}
			message.text = "Питание восстановлено"
		690:
			held.clear()
			launch_crash(16)
		930:
			held.clear()
			demo = 0
			return
	demo += 1

func launch_crash(speed_mps: float,side := false) -> void:
	if rig.crash.pending:
		return
	held.clear()
	chase = false
	firing = false
	flights.clear()
	var b := rig.main
	rig._wake()
	var direction := Vector3.BACK if side else Vector3.RIGHT
	var target := Vector3(0,0,49.5) if side else Vector3(71.5,0,0)
	var gap := (1.3 if side else 3.1)+speed_mps*(0.32 if side else 0.62)
	b.transform = Transform3D(Basis.IDENTITY,target-direction*gap+rig.spec.groups[0].center)
	b.angular_velocity = Vector3.ZERO
	b.linear_velocity = direction*speed_mps
	b.reset_physics_interpolation()
	rig.crash.cooldown = 0
	rig.crash.pre_ccd = Vector3.ZERO
	rig.crash.previous = b.linear_velocity
	yaw = 0.33 if side else -2.97
	pitch = 0.58
	distance = 10.2
	message.text = "Удар о барьер    /    %.1f км/ч"%(speed_mps*3.6)
