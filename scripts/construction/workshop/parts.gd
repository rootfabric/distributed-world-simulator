extends RefCounted

const Blueprint = preload("blueprint.gd")

# A part's origin is the centre of its footprint. Geometry is authored in cm.
# Every solid is used for picking, placement, physical contacts and drawing.
const LABELS := {
	"floor":"Пол", "wall":"Стена", "door":"Дверной проём", "window":"Оконный проём",
	"roof":"Крыша", "half":"Перегородка", "pillar":"Колонна", "beam":"Балка",
	"cube":"Куб 50 см", "block":"Блок 1 м", "plate":"Плита", "steps":"Ступени",
	"table":"Верстак", "chair":"Табурет", "shelf":"Полка", "rack":"Стеллаж",
	"crate":"Ящик", "board":"Стенд", "bracket":"Кронштейн", "battery":"Батарея",
	"switch":"Выключатель", "lamp":"Фонарь", "light":"Световой модуль"
}
const PANELS := ["wall","door","window","half"]
const PALETTE := {
	"frame":"244456", "zinc":"8198a2", "paint":"dde4dd", "timber":"ba7946",
	"oak":"e6ac68", "deck":"75848a", "trim":"3da49c", "safety":"ffac36",
	"lens":"fff0ae", "rubber":"25313c", "charge":"9ce98f",
	"white":"fafcff", "black":"10131b", "scarlet":"d64143", "orange":"fa7634",
	"lemon":"f6d95a", "lime":"a8ce44", "forest":"257443", "sky":"46c7ed",
	"blue":"3977d5", "navy":"243971", "violet":"9356be", "rose":"e4679a", "sand":"d3c1a0"
}
static var cache := {}


static func _part(rows: Array, color: String, x: int, y: int, z: int, w: int, h: int, d: int) -> void:
	var size := Vector3(w,h,d)*0.01
	rows.append([AABB(Vector3(x,y,z)*0.01-Vector3(size.x,0,size.z)*0.5,size),color])


static func recipe(kind: String) -> Array:
	if cache.has(kind):
		return cache[kind]
	var r := []
	match kind:
		"floor","roof":
			_part(r,"deck" if kind=="floor" else "frame",0,-8 if kind=="floor" else 0,0,200,8,200)
		"door","window","wall","half":
			var high := 120 if kind=="half" else 250
			for side in [-1,1]:
				_part(r,"frame",side*94,0,0,12,high,12)
			_part(r,"trim",0,high-10,0,176,10,12)
			if kind in ["wall","half"]:
				_part(r,"paint",0,0,0,176,high-10,10)
			else:
				var w := 28 if kind=="door" else 18
				for side in [-1,1]:
					_part(r,"paint",side*(88-w/2),0,0,w,214,10)
				_part(r,"paint",0,214,0,176,26,10)
				if kind=="window":
					_part(r,"paint",0,0,0,140,94,10)
					_part(r,"oak",0,94,0,140,6,14)
		"pillar": _part(r,"frame",0,0,0,20,250,20)
		"beam": _part(r,"timber",0,0,0,200,20,20)
		"cube","block":
			var a := 50 if kind=="cube" else 100
			_part(r,"trim",0,0,0,a,a,a)
		"plate": _part(r,"zinc",0,0,0,100,10,100)
		"steps":
			for i in 4:
				_part(r,"timber",0,0,45-30*i,100,15*(i+1),30)
		"table","chair":
			var desk := kind=="table"
			var y := 84 if desk else 40
			for x in [-1,1]:
				for z in [-1,1]:
					_part(r,"frame",x*(72 if desk else 17),0,z*(32 if desk else 17),8,y,8)
			if desk:
				_part(r,"trim",0,14,-32,136,14,6)
			_part(r,"oak",0,y,0,160 if desk else 48,6,80 if desk else 48)
		"shelf","bracket":
			for x in [-1,1]:
				_part(r,"frame",x*(44 if kind=="shelf" else 10),0,-15,5,24,4)
			_part(r,"oak",0,24,0,110 if kind=="shelf" else 30,4,34)
		"rack":
			for x in [-57,57]:
				for z in [-22,22]:
					_part(r,"frame",x,0,z,6,180,6)
			for y in [6,62,118,174]:
				_part(r,"oak",0,y,0,108,6,50)
		"crate":
			_part(r,"timber",0,0,0,60,43,50)
			_part(r,"oak",0,43,0,60,5,50)
			for x in [-20,20]:
				_part(r,"frame",x,0,25,5,48,2)
		"board":
			_part(r,"frame",0,0,0,108,124,8)
			_part(r,"trim",0,0,0,108,6,46)
		"battery":
			_part(r,"rubber",0,0,0,40,28,18)
			_part(r,"safety",0,28,0,40,5,18)
			for x in [-13,13]:
				_part(r,"zinc",x,33,0,5,4,5)
			for x in [-10,-3,4]:
				_part(r,"charge",x,10,9,4,8,1)
		"switch":
			_part(r,"zinc",0,0,0,16,22,6)
			_part(r,"safety",0,5,4,8,13,4)
		"lamp":
			_part(r,"frame",0,0,0,72,22,14)
			_part(r,"lens",0,4,8,62,14,2)
			for x in [-18,0,18]:
				_part(r,"frame",x,4,10,1,14,2)
	cache[kind] = r
	return r


const Geo = Blueprint.Geo


static func rotation(turn: int) -> Basis:
	return Geo.axes(Geo.POSES[turn])


static func pose_id(basis: Basis) -> int:
	return Geo.POSES.find(Geo.encode(basis))


static func turn_token(turn: int) -> String:
	return str(turn) if turn<4 else Geo.POSES[turn]


static func parse_turn(token: String) -> int:
	if token in ["0","1","2","3"]:
		return int(token)
	return Geo.POSES.find(token)


static func pose(row: Dictionary) -> Transform3D:
	return Transform3D(rotation(row.t),Vector3(row.x,row.y,row.z)*0.01)


static func boxes(row: Dictionary) -> Array:
	var result := []
	var tr := pose(row)
	for item in solids(row):
		result.append(tr * item[0])
	return result


static func original(row: Dictionary) -> Array:
	return Blueprint.solids(row) if row.k=="section" else recipe(row.k)


static func solids(row: Dictionary) -> Array:
	var source := original(row)
	if not row.has("damage"):
		return source
	var result := []
	for i in source.size():
		var state: Dictionary = row.damage.get(str(i),{})
		if state.get("stage")=="broken":
			continue
		var item: Array = source[i].duplicate()
		item[0] = Blueprint.Stock.compressed(item,state)
		result.append(item)
	return result


# Map a visible shape back to its stable source index after a fracture.
static func source_index(row: Dictionary,index: int) -> int:
	if row.has("damage"):
		var count: int = row.pieces.size() if row.k=="section" else recipe(row.k).size()
		for i in count:
			if row.damage.get(str(i),{}).get("stage")=="broken":
				index += 1
			elif index==i:
				break
	return index


static func envelope(row: Dictionary) -> AABB:
	var all := boxes(row)
	var result: AABB = all[0]
	for i in range(1,all.size()):
		result = result.merge(all[i])
	return result


static func bounds(kind: String) -> AABB:
	var items := recipe("board" if kind=="light" else kind)
	var box: AABB = items[0][0]
	for item in items:
		box = box.merge(item[0])
	return box
