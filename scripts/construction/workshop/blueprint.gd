extends RefCounted

# Coordinates are integer centimetres from the lower left rear of a design.
# [shape, left, bottom, back, width, height, depth, finish, group, optional signed axes, optional stock]
const Stock = preload("stock.gd")
const Geo = preload("design_geometry.gd")
const Catalog = preload("mesh_catalog.gd")
# Technical envelope for a single reliable M3 edit (512 KiB including JSON
# and session metadata). No gameplay limit on primitive count or dimensions.
const EDIT_BYTES := 384*1024
const MAX_TOKEN := 160
const LIBRARY_SIZE := 16
const MAX_COORD := Geo.MAX_COORD
const SHAPES := ["box","beam","panel","cylinder","wedge"]
const TITLES := ["Блок","Балка","Панель","Цилиндр","Клин"]
const COLORS := ["paint","trim","timber","frame","safety","zinc","oak","deck","lens","rubber","charge",
	"white","black","scarlet","orange","lemon","lime","forest","sky","blue","navy","violet","rose","sand"]
const Utils = preload("res://scripts/network/contracts/network_contract_utils.gd")


static func valid_color(value: Variant) -> bool:
	return value is String and (value in COLORS or (value.length()==7 and value.begins_with("#") and value.substr(1).is_valid_hex_number() and value.is_valid_html_color()))


static func name_ok(title: String) -> bool:
	if title.is_empty() or title.length()>24 or title!=title.strip_edges():
		return false
	for c in title:
		if c.unicode_at(0)<32 or c in ["/","\\",",","|","\""]:
			return false
	return true


# Preserve the imported joint marker when limiting a nested group path.
static func subgroup(parent: String,child: String) -> String:
	var path := parent+"_"+child
	if child.contains("earth_") and path.length()>24:
		return path.left(16)+"_"+child.substr(child.find("earth_"),7)
	return path.left(24)


static func encode(p: Array) -> String:
	return ",".join(p.map(func(v):return str(v)))


static func decode(token: String) -> Array:
	var values := Array(token.split(","))
	if values.size()==8:
		values.append("")
	if values.size() not in [9,10,11]:
		return []
	for i in range(1,7):
		if values[i].length()>9 or not values[i].is_valid_int():
			return []
		values[i] = int(values[i])
	return values


static func size_cm(pieces: Array) -> Vector3i:
	var high := Vector3i.ZERO
	for p in pieces:
		high = high.max(Vector3i(p[1]+p[4],p[2]+p[5],p[3]+p[6]))
	return high


static func fits(pieces: Array) -> bool:
	var size := size_cm(pieces)
	return size[size.max_axis_index()]<=MAX_COORD


static func normalize(pieces: Array) -> Array:
	var result := pieces.duplicate(true)
	for i in range(1,4):
		var low: int = result[0][i] if not result.is_empty() else 0
		for p in result:
			low = mini(low,p[i])
		for p in result:
			p[i] -= low
	return result


static func validate(pieces: Array) -> String:
	if pieces.is_empty():
		return "Добавьте хотя бы одну деталь"
	if JSON.stringify(pieces).to_utf8_buffer().size()>EDIT_BYTES:
		return "Чертёж слишком велик для передачи на сервер. Сохраните часть отдельно"
	var boxes := []
	for p in pieces:
		if not p is Array or p.size() not in [9,10,11] or (p[0] not in SHAPES and p[0] not in Catalog.NAMES and p[0] not in Geo.PITCHED) or not valid_color(p[7]) or not p[8] is String:
			return "Неизвестная деталь"
		if p.size()==11 and p[10] not in Stock.IDS:
			return "Неизвестный материал"
		if p.size()>=10 and (not p[9] is String or not Geo.valid(p[9])):
			return "Некорректный поворот"
		if p[8].length()>24 or not p[8].is_valid_ascii_identifier() and p[8]!="":
			return "Некорректная группа"
		for i in range(1,7):
			if not p[i] is int or p[i]<(1 if i>3 else 0) or p[i]>MAX_COORD:
				return "Размер вне диапазона"
		if p[0]=="cylinder":
			var axis := Geo.radial_axis(p)
			if p[4+(axis+1)%3]!=p[4+(axis+2)%3]:
				return "У цилиндра должно быть круглое сечение"
		var box := AABB(Vector3(p[1],p[2],p[3]),Vector3(p[4],p[5],p[6]))
		if box.end[box.end.max_axis_index()]>MAX_COORD:
			return "Координаты за пределами диапазона"
		boxes.append(box)
	# The editor can hold a work in progress. A saved unit needs one connected island.
	var frontier := [0]
	var remaining := range(1,boxes.size())
	while not frontier.is_empty() and not remaining.is_empty():
		var index: int = frontier.pop_back()
		var a: AABB = boxes[index]
		var imported: bool = pieces[index][8].contains("earth_")
		for j in range(remaining.size()-1,-1,-1):
			var i: int = remaining[j]
			var b: AABB = boxes[i]
			var overlap := a.end.min(b.end)-a.position.max(b.position)
			# FABRIC leaves a 2 cm joint at the gables and under the pitched
			# panels. Do not close openings or modify the saved dimensions.
			var seam := 2 if imported and pieces[i][8].contains("earth_") else 0
			if overlap[overlap.min_axis_index()] < -seam:
				continue
			if int(overlap.x>0)+int(overlap.y>0)+int(overlap.z>0)>=2:
				frontier.append(i)
				remaining[j] = remaining.back()
				remaining.pop_back()
	if not remaining.is_empty():
		return "Соедините детали по грани"
	return ""


static func prototype(title: String, pieces: Array) -> Dictionary:
	return {"k":"section","id":1,"parent":0,"x":0,"y":0,"z":0,"t":0,"title":title,"pieces":normalize(pieces)}


static func solids(row: Dictionary) -> Array:
	var size := size_cm(row.pieces)
	var origin := Vector3(-floori(size.x*.5),0,-floori(size.z*.5))
	var result := []
	for p in row.pieces:
		var box := AABB((origin+Vector3(p[1],p[2],p[3]))*.01,Vector3(p[4],p[5],p[6])*.01)
		result.append([box,p[7],p[0],Geo.orientation(p),Stock.of(p)])
	return result


# Centres on the same centimetre grid, with side panels butted to the inside
# of the front and rear runs. A free bay on the front gives access to the room.
static func perimeter(spec: Dictionary, source: Dictionary, start: int, across: int, deep: int, covered := false) -> Array:
	var size := size_cm(source.pieces)
	var w := size.x
	var d := size.z
	if covered and (across!=2 or deep!=2 or w!=200):
		return []
	var result := []
	var run := func(x: int,z: int,t: int):
		var at := Vector3(x+floori(w*.5),0,z+floori(d*.5))
		var local := _rotation(t)*at
		var offset := _rotation(spec.t)*local
		var row := source.duplicate(true)
		row.merge({"x":spec.x+roundi(offset.x),"y":0,"z":spec.z+roundi(offset.z),
			"t":posmod(spec.t+t,4),"parent":0,"id":start+result.size()+1},true)
		result.append(row)
	# Positions are expressed in each wall's own frame, looking outwards.
	var half_w := floori(across*w*.5)
	var half_l := floori(deep*w*.5)
	for i in across:
		run.call(half_w-across*w+i*w,half_l,2)
		if i!=across/2:
			run.call(-half_w+i*w,deep*w-half_l,0)
	for i in deep:
		run.call(half_l-deep*w+i*w,across*w-half_w-d,1)
		run.call(-half_l+i*w,half_w-d,3)
	if covered:
		# Side walls run along the inside of the end walls. Each supports one
		# standard roof tile, with a floor tile directly underneath.
		for wall in result.slice(-4):
			var inward := _rotation(wall.t).z*(100-d+floori(d*.5))
			for kind in ["floor","roof"]:
				var roof: bool = kind=="roof"
				result.append({"id":start+result.size()+1,"k":kind,"t":spec.t,
					"x":wall.x-roundi(inward.x),"z":wall.z-roundi(inward.z),
					"y":size.y if roof else 0,"parent":wall.id if roof else 0})
	return result


static func _rotation(i: int) -> Basis:
	return Basis(Vector3.UP,i*PI*.5)


var directory := ""
var catalog := {}
var broken := {}


func _path(who: String) -> String:
	return directory.path_join(who.sha256_text()+".json")


func list_for(who: String) -> Dictionary:
	if catalog.has(who):
		return catalog[who]
	catalog[who] = {}
	if directory=="" or not FileAccess.file_exists(_path(who)):
		return catalog[who]
	broken[who] = true
	var file := FileAccess.open(_path(who),FileAccess.READ)
	if file==null or file.get_length()>(EDIT_BYTES+256)*LIBRARY_SIZE+1024:
		return {}
	var data = JSON.parse_string(file.get_as_text())
	if not data is Dictionary or data.get("schema")!="workshop.v1" or not data.get("plans") is Dictionary or data.plans.size()>LIBRARY_SIZE:
		return {}
	var parsed := {}
	for title in data.plans:
		if not name_ok(title) or not data.plans[title] is Array:
			return {}
		var normalized := Utils.canonicalize(data.plans[title])
		if not normalized.success or validate(normalized.value)!="":
			return {}
		parsed[title] = normalized.value
	catalog[who] = parsed
	broken.erase(who)
	return parsed


func change(who: String, title: String, pieces: Array, erase := false) -> String:
	var updated := list_for(who).duplicate()
	if broken.has(who):
		return "Файл библиотеки повреждён"
	if not name_ok(title):
		return "Проверьте название"
	if erase:
		if not updated.has(title):
			return "Нет такой заготовки"
		updated.erase(title)
	else:
		if updated.has(title):
			return "Имя занято, выберите другое"
		if updated.size()>=LIBRARY_SIZE:
			return "Библиотека заполнена"
		var reason := validate(pieces)
		if reason!="":
			return reason
		updated[title] = normalize(pieces)
	if directory!="":
		if DirAccess.make_dir_recursive_absolute(directory)!=OK:
			return "Папка библиотеки недоступна"
		var path := _path(who)
		var tmp := path+".tmp"
		var file := FileAccess.open(tmp,FileAccess.WRITE)
		if file==null:
			return "Не удалось открыть библиотеку"
		file.store_string(JSON.stringify({"schema":"workshop.v1","plans":updated}))
		file.flush()
		var ok := file.get_error()==OK
		file.close()
		if not ok or DirAccess.rename_absolute(tmp,path)!=OK:
			return "Не удалось сохранить библиотеку"
	catalog[who] = updated
	return ""
