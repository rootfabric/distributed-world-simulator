extends RefCounted
## Definitions shared by inventory, the wrench and the vehicle projection.
const PREFIX := "item/earth/buggy-"
const PANEL := "item/earth/hull-panel"
const BEAM := "item/earth/hull-beam"
const NAMES := {
	"battery":"Аккумулятор багги","seat":"Водительское кресло",
	"nose":"Капот","front_bar":"Передний бампер","rear_bar":"Задний бампер",
	"wheel_front_l":"Переднее левое колесо","wheel_front_r":"Переднее правое колесо",
	"wheel_rear_l":"Заднее левое колесо","wheel_rear_r":"Заднее правое колесо",
	"motor_front_l":"Передний левый двигатель","motor_front_r":"Передний правый двигатель",
	"motor_rear_l":"Задний левый двигатель","motor_rear_r":"Задний правый двигатель"}
const HULL := {PANEL:"Панель корпуса",BEAM:"Балка корпуса"}


static func key(part: String) -> String:
	if part == "back":
		return "seat"
	return part if NAMES.has(part) else ""


static func definition(part: String) -> String:
	var name := key(part)
	return PREFIX+name if name else ""


static func part_for(id: String) -> String:
	var part := id.trim_prefix(PREFIX)
	return part if id.begins_with(PREFIX) and NAMES.has(part) else ""


static func label(id: String) -> String:
	return HULL.get(id,NAMES.get(part_for(id),""))


static func _box(size: Vector3, kg: float, color: Color) -> Dictionary:
	return {"shape":"box","size":size,"kg":kg,"material":"steel","color":color}


static func recipes() -> Dictionary:
	var orange := Color("ef8c29")
	var dark := Color("384d62")
	var rows := {PANEL:_box(Vector3(.8,.08,.55),3.2,orange),
		BEAM:_box(Vector3(1.2,.14,.14),4.5,dark)}
	for part: String in NAMES:
		var id := definition(part)
		match part.get_slice("_",0):
			"wheel": rows[id] = _box(Vector3(.87,.87,.36),18,dark)
			"motor": rows[id] = _box(Vector3(.32,.31,.2),15,orange)
			"battery": rows[id] = _box(Vector3(.66,.32,.92),85,orange)
			"seat": rows[id] = _box(Vector3(.64,.74,.62),21,dark)
			"nose": rows[id] = _box(Vector3(.6,.24,.91),5.2,orange)
			_: rows[id] = _box(Vector3(.12,.14,1.24),9,dark)
	return rows
