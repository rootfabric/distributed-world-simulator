extends RefCounted
## Attachment tree. Coordinates in metres, masses in kg, fracture work in J.
## +X forward, Y up. Only the stock depends on vehicle type.
const MaterialSpec = preload("crash_material.gd")
const NAMES := ["Тележка", "Машина", "Турболёт"]
var parts := []
var kg := 0.0
var center := Vector3.ZERO
var span := 0.0


func _init(kind: int) -> void:
	match kind:
		0: _cart()
		1: _car()
		2: _lift()
	for p in parts:
		kg += p.kg
		center += p.at*p.kg
	center /= kg


func _add(title: String, style: String, at: Vector3, size: Vector3, mass: float,
		work: float, side := 1, parent := 0) -> int:
	parts.append({"title":title,"style":style,"at":at,"size":size,"kg":mass,
		"material":MaterialSpec.for_style(style),"parent":parent,"work":work,"side":side})
	return parts.size()-1


func _cart() -> void:
	span = 2.5
	_add("Настил","deck",Vector3(0,0.52,0),Vector3(1.65,0.15,0.89),22,INF,1,-1)
	for s in [-1,1]:
		_add("Борт","rail",Vector3(0,0.835,s*0.414),Vector3(1.65,0.47,0.065),5,340,s)
		_add("Щит","end",Vector3(0.788*s,0.835,0),Vector3(0.072,0.47,0.75),3,260,s)
		var axle := _add("Ось","axle",Vector3(0.56*s,0.35,0),Vector3(0.14,0.18,0.98),6,700)
		for z in [-1,1]:
			_add("Колесо","wheel",Vector3(0.56*s,0.32,z*0.567),Vector3(0.64,0.64,0.14),4,345,z,axle)
	for z in [-1,1]:
		_add("Рукоять","grip",Vector3(1.26,0.51,z*0.3),Vector3(0.86,0.078,0.078),2,160,z)


func _car() -> void:
	span = 4.6
	_add("Рама","frame",Vector3(0,0.57,0),Vector3(4.0,0.27,1.56),350,INF,1,-1)
	for s in [-1,1]:
		var cap := _add("Капот" if s>0 else "Багажник","hood",Vector3(1.56*s,0.95,0),
			Vector3(0.87,0.32,1.87),76,6800,s)
		_add("Бампер","bumper",Vector3(2.137*s,0.63,0),Vector3(0.26,0.45,1.86),46,3900,s,cap)
		for z in [-1,1]:
			_add("Колесо","wheel",Vector3(1.39*s,0.39,z*0.935),Vector3(0.78,0.78,0.29),38,5600,z)
		_add("Дверь","door",Vector3(0,0.948,s*0.879),Vector3(2.20,0.47,0.18),59,5600,s)
		_add("Стекло","window",Vector3(0,1.424,s*0.819),Vector3(1.67,0.47,0.10),19,2600,s)
		_add("Лобовое" if s>0 else "Заднее стекло","screen",Vector3(s*0.978,1.424,0),
			Vector3(0.25,0.47,1.7),28,3200,s)
	_add("Крыша","roof",Vector3(0,1.733,0),Vector3(1.98,0.14,1.79),60,5900)


func _lift() -> void:
	span = 8.2
	_add("Киль","keel",Vector3(0,1.05,0),Vector3(4.0,0.8,1.78),630,INF,1,-1)
	_add("Фонарь","glass",Vector3(0.63,1.91,0),Vector3(2.38,0.89,1.68),180,12500)
	_add("Нос","bow",Vector3(2.565,1.21,0),Vector3(1.11,0.74,1.6),165,13000)
	_add("Хвост","aft",Vector3(-2.65,1.25,0),Vector3(1.28,0.85,1.58),205,14800)
	_add("Гребень","spine",Vector3(-1.39,1.805,0),Vector3(1.61,0.69,1.6),110,8500)
	for z in [-1,1]:
		_add("Обшивка","flank",Vector3(0,1.18,z*1.045),Vector3(3.96,0.53,0.29),95,8400,z)
		_add("Стабилизатор","fin",Vector3(-2.75,2.1,z*0.67),Vector3(1.02,0.82,0.15),42,5100,z,3)
		for s in [-1,1]:
			var foot := _add("Опора","leg",Vector3(s*1.46,0.4,z*0.715),Vector3(0.33,0.48,0.29),52,8500,z)
			_add("Башмак","pad",Vector3(s*1.46,0.075,z*0.715),Vector3(1.02,0.15,0.42),34,4900,z,foot)
			var arm := _add("Пилон","pylon",Vector3(s*1.63,1.34,z*1.56),Vector3(0.78,0.36,0.72),82,10400,z)
			_add("Турбина","fan",Vector3(s*1.63,1.35,z*2.98),Vector3(2.1,0.81,2.1),229,18000,z,arm)
