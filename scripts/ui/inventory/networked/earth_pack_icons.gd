extends RefCounted

const Materials = preload("res://scripts/world/earth/earth_item_materials.gd")
const INK := Color("101a21")
const EDGE := Color("bfd3df")
const STEEL := Color("708b9b")
const DARK := Color("344954")
const GOLD := Color("ffbc56")
const COPPER := Color("b66c31")
const LIGHT := Color("adf5eb")

# Local coordinates use a 100 x 100 square around the icon centre.
static func paint(canvas: Control, id: String, point: Vector2, factor: float) -> void:
	if id.is_empty():
		return
	if id.begins_with("item/harvest/wood/"):
		canvas.draw_set_transform(point, -0.52, Vector2.ONE * factor)
		for center: Vector2 in [Vector2(-5,-8), Vector2(4,10)]:
			canvas.draw_rect(Rect2(center + Vector2(-29,-10),Vector2(58,20)),Color("784126"))
			canvas.draw_circle(center + Vector2(-29,0),10,Color("784126"))
			canvas.draw_line(center + Vector2(-31,-5), center + Vector2(27,-5),COPPER,5,true)
			canvas.draw_circle(center + Vector2(29,0),10,GOLD)
			canvas.draw_circle(center + Vector2(29,0),6,COPPER,false,2,true)
		for x in [-18,9]:
			canvas.draw_rect(Rect2(x,-18,5,38),Color("e4d4ad"))
		canvas.draw_set_transform(Vector2.ZERO)
		return
	if id == "item/ore" or id.begins_with("item/harvest/mineral/"):
		var tint: Color = Materials.SIMPLE.get(id,{}).get("color",COPPER)
		tint.a = 1.0
		canvas.draw_set_transform(point,0.0,Vector2.ONE * factor)
		var top := Vector2(4,-7)
		var outline := PackedVector2Array([Vector2(-39,8),Vector2(-25,-20),Vector2(9,-32),
			Vector2(31,-14),Vector2(39,9),Vector2(11,26),Vector2(-19,26),Vector2(-39,8)])
		var shades := [0.36,0.52,0.24,0.08,-0.30,-0.10,0.08]
		for i in shades.size():
			var color := tint.lightened(shades[i]) if shades[i] >= 0 else tint.darkened(-shades[i])
			canvas.draw_colored_polygon(PackedVector2Array([outline[i],outline[i+1],top]), color)
		canvas.draw_set_transform(Vector2.ZERO)
		return
	if id.begins_with("item/earth/buggy-wheel_"):
		id = "wheel"
	elif id.begins_with("item/earth/buggy-motor_"):
		id = "motor"
	elif id == "item/earth/buggy-seat":
		id = "item/earth/passenger-seat"
	elif id.ends_with("_bar"):
		id = "item/earth/hull-beam"
	var tilted := id in ["item/earth/wrench","item/grip/shovel", "item/grip/lamp", "item/tool/mining", "item/tool/axe"]
	canvas.draw_set_transform(point, -0.76 if tilted else 0.0, Vector2.ONE * factor)
	match id:
		"wheel":
			canvas.draw_circle(Vector2.ZERO,39,DARK)
			canvas.draw_circle(Vector2.ZERO,29,EDGE)
			canvas.draw_circle(Vector2.ZERO,23,INK)
			for i in 6:
				canvas.draw_line(Vector2.ZERO,Vector2(26,0).rotated(i*PI/3),STEEL,7,true)
			canvas.draw_circle(Vector2.ZERO,10,GOLD)
		"motor":
			canvas.draw_rect(Rect2(-39,-7,81,14),EDGE)
			canvas.draw_rect(Rect2(-30,-25,57,50),DARK)
			for x in [-23,-12,-1,10]:
				canvas.draw_rect(Rect2(x,-22,6,44),GOLD)
			canvas.draw_rect(Rect2(21,-25,8,50),STEEL)
		"item/earth/buggy-battery":
			canvas.draw_rect(Rect2(-34,-27,68,59),GOLD)
			canvas.draw_rect(Rect2(-30,-23,60,51),DARK)
			for x in [-24,10]:
				canvas.draw_rect(Rect2(x,-36,14,9),EDGE)
			for x in [-24,-11,2,15]:
				canvas.draw_rect(Rect2(x,-14,9,32),LIGHT)
		"item/earth/hull-panel","item/earth/buggy-nose":
			canvas.draw_rect(Rect2(-38,-26,76,52),GOLD)
			for y in [-21,16]:
				canvas.draw_rect(Rect2(-33,y,66,5),DARK)
		"item/earth/hull-beam":
			canvas.draw_rect(Rect2(-38,-9,76,18),DARK)
			for y in [-16,9]:
				canvas.draw_rect(Rect2(-38,y,76,7),EDGE)
		"item/earth/wrench":
			canvas.draw_rect(Rect2(-30,-7,58,14), STEEL)
			canvas.draw_rect(Rect2(-27,-7,49,4), EDGE)
			canvas.draw_rect(Rect2(-18,-3,30,6), GOLD)
			canvas.draw_circle(Vector2(-32,0),12,EDGE,true,-1,true)
			canvas.draw_circle(Vector2(-32,0),6,INK,true,-1,true)
			canvas.draw_colored_polygon(PackedVector2Array([Vector2(10,-6),Vector2(21,-17),Vector2(34,-17),
				Vector2(42,-9),Vector2(26,-9),Vector2(20,0),Vector2(26,9),Vector2(42,9),Vector2(34,17),
				Vector2(21,17),Vector2(10,6)]),EDGE)
			canvas.draw_line(Vector2(13,5),Vector2(23,15),STEEL,3,true)
		"item/earth/passenger-seat":
			canvas.draw_rect(Rect2(-26,23,52,12),STEEL)
			canvas.draw_rect(Rect2(-32,-39,19,59),DARK)
			canvas.draw_rect(Rect2(-29,-37,6,55),GOLD)
			canvas.draw_rect(Rect2(-18,-33,10,32),STEEL)
			canvas.draw_rect(Rect2(-32,6,68,19),DARK)
			canvas.draw_rect(Rect2(-18,4,54,8),EDGE)
			canvas.draw_rect(Rect2(31,12,6,9),GOLD)
			canvas.draw_rect(Rect2(-31,33,62,4),EDGE)
		"item/grip/lamp":
			canvas.draw_rect(Rect2(-43,-12,65,24), INK)
			canvas.draw_rect(Rect2(-40,-10,57,18), DARK)
			for i in 7:
				canvas.draw_rect(Rect2(-37+i*7,-10,3,19), STEEL)
			canvas.draw_rect(Rect2(-41,-12,5,24), GOLD)
			canvas.draw_rect(Rect2(9,-14,15,28), COPPER)
			canvas.draw_rect(Rect2(13,-14,6,28), GOLD)
			canvas.draw_rect(Rect2(21,-18,19,36), STEEL)
			canvas.draw_rect(Rect2(21,-17,18,7), EDGE)
			canvas.draw_rect(Rect2(37,-18,7,36), DARK)
			canvas.draw_rect(Rect2(42,-15,4,30), LIGHT)
		"item/grip/shovel", "item/tool/mining", "item/tool/axe":
			canvas.draw_rect(Rect2(-42,-4,73,8), COPPER)
			canvas.draw_rect(Rect2(-42,-4,73,3), GOLD)
			canvas.draw_rect(Rect2(-43,-5,22,10), STEEL)
			if id == "item/tool/axe":
				canvas.draw_colored_polygon(PackedVector2Array([Vector2(16,-14),Vector2(35,-14),Vector2(46,31),Vector2(7,31)]),STEEL)
				canvas.draw_rect(Rect2(7,26,39,7), EDGE)
			elif id == "item/grip/shovel":
				canvas.draw_polyline(PackedVector2Array([Vector2(-35,0),Vector2(-47,-10),Vector2(-47,10),Vector2(-35,0)]), GOLD, 4, true)
				canvas.draw_colored_polygon(PackedVector2Array([Vector2(16,-16),Vector2(40,-16),Vector2(50,0),Vector2(40,16),Vector2(16,16)]), EDGE)
				canvas.draw_colored_polygon(PackedVector2Array([Vector2(16,0),Vector2(48,0),Vector2(40,16),Vector2(16,16)]), STEEL)
				canvas.draw_line(Vector2(10,0),Vector2(34,0),DARK,5)
			else:
				canvas.draw_colored_polygon(PackedVector2Array([Vector2(16,-37), Vector2(36,-12),Vector2(36,12),Vector2(15,37), Vector2(23,9),Vector2(23,-9)]),EDGE)
				canvas.draw_rect(Rect2(22,-9,15,18), STEEL)
		"item/grip/crate":
			canvas.draw_rect(Rect2(-43,-11,86,12), GOLD)
			canvas.draw_rect(Rect2(-36,-26,72,56), INK)
			canvas.draw_rect(Rect2(-33,-20,66,46), Color("39837f"))
			canvas.draw_rect(Rect2(-36,-28,72,10), Color("7fc1bb"))
			for x in [-25,16]:
				canvas.draw_rect(Rect2(x,-27,9,56), DARK)
				canvas.draw_rect(Rect2(x,-17,9,10), GOLD)
			for y in [1,10,19]:
				canvas.draw_rect(Rect2(-13,y,26,3), Color("22605e"))
		"item/beacon":
			canvas.draw_rect(Rect2(-12,-24,24,47), STEEL)
			canvas.draw_rect(Rect2(-9,-31,18,26), LIGHT)
			canvas.draw_rect(Rect2(-18,14,36,10), GOLD)
			canvas.draw_rect(Rect2(-24,24,48,9), DARK)
			for radius in [19,29]:
				for angle in [0.0,PI]:
					canvas.draw_arc(Vector2(0,-16),radius,angle-0.62,angle+0.62,16,LIGHT,3,true)
		"item/earth/chest":
			canvas.draw_rect(Rect2(-36,-23,72,50), DARK)
			canvas.draw_rect(Rect2(-33,-20,66,14), Color("da9650"))
			canvas.draw_rect(Rect2(-33,-3,66,27), Color("a46032"))
			for x in [-28,22]:
				canvas.draw_rect(Rect2(x,-20,6,44), STEEL)
			canvas.draw_rect(Rect2(-8,-9,16,17), GOLD)
			canvas.draw_circle(Vector2(0,-1),3,INK)
		"item/mount-base":
			canvas.draw_rect(Rect2(-34,-25,68,50), STEEL)
			canvas.draw_rect(Rect2(-34,-25,68,6), EDGE)
			canvas.draw_rect(Rect2(-25,-13,50,28), DARK)
			canvas.draw_rect(Rect2(-25,-3,50,8), GOLD)
			for x in [-29,29]:
				for y in [-18,20]:
					canvas.draw_circle(Vector2(x,y),3,INK)
		_:
			canvas.draw_rect(Rect2(-20,-28,40,60), STEEL)
			canvas.draw_rect(Rect2(-10,-35,20,7), EDGE)
			canvas.draw_rect(Rect2(-20,-28,40,12), GOLD)
			canvas.draw_rect(Rect2(-17,-12,34,40), DARK)
			canvas.draw_colored_polygon(PackedVector2Array([Vector2(7,-10),Vector2(-10,10),Vector2(-2,10),Vector2(-6,23),Vector2(11,4),Vector2(2,4)]),LIGHT)
	canvas.draw_set_transform(Vector2.ZERO)
