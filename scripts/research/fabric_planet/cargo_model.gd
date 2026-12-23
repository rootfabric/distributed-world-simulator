extends RefCounted
## Один экземпляр на ящик. Размеры в см, объём в см³, физика в СИ.
const Moments = preload("toolbox.gd")
enum Mode { VOLUME, GRID, HYBRID }
const TITLES := ["А   /   Объём", "Б   /   Сетка 5 см", "В   /   Гибрид"]
const SIZES := [Vector3i(80,50,50), Vector3i(100,50,60), Vector3i(60,40,40)]
const NAMES := ["Доска", "Канистра", "Батарея", "Молоток", "Руда", "Модуль", "Гвозди"]
const DIM := [Vector3i(90,10,5), Vector3i(40,40,25), Vector3i(20,15,10),
	Vector3i(30,10,5), Vector3i(5,5,5), Vector3i(4,4,4), Vector3i(2,2,5)]
const KG := [2.4, 10.0, 2.2, 0.9, 0.24, 0.035, 0.008]
const COLORS := ["ecb167","de7648","59d8bf","b9cadd","8a9bb4","78aaef","f1c772"]
const ORDER := [1,0,2,3,4,5,6]
const BULK := 4
const CELL := 5
const TARE := 4.0
var mode: int
var size_index := 0
var items: Array
var data: Dictionary
var revisions := 0


static func volume(d: Vector3i) -> int:
	return d.x*d.y*d.z


static func inventory(counts: Array, first_id: int) -> Array:
	var groups := []
	for count in counts:
		var ids := PackedInt32Array()
		ids.resize(count)
		for i in count:
			ids[i] = first_id
			first_id += 1
		groups.append(ids)
	return groups


static func samples() -> Array:
	return inventory([3,6,4,6,40,100,1000], 1)


func _init(policy: int, count: int, serial := 1) -> void:
	mode = policy
	var large := mini(count,2)
	var ore := mini(count-large,int(count*0.05))
	var modules := mini(count-large-ore,int(count*0.35))
	items = inventory([0,0,mini(large,1),maxi(large-1,0),ore,modules,count-large-ore-modules], serial*10000)
	data = compile_load(counts(),size_index)
	assert(data.ok)


func counts() -> Array:
	var result := []
	for ids in items:
		result.append(ids.size())
	return result


func transfer(bag: Array, kind: int, amount: int, into: bool) -> Dictionary:
	var src := bag if into else items
	var dst := items if into else bag
	if kind < 0 or kind >= NAMES.size() or amount <= 0 or amount > src[kind].size():
		return {"ok":false,"reason":"Недостаточно предметов"}
	var next := counts()
	next[kind] += amount if into else -amount
	var proposal := compile_load(next,size_index)
	if not proposal.ok:
		return proposal
	var offset: int = src[kind].size()-amount
	var moved: PackedInt32Array = src[kind].slice(offset)
	src[kind].resize(offset)
	dst[kind].append_array(moved)
	data = proposal
	revisions += 1
	return data


func resize(index: int) -> Dictionary:
	var proposal := compile_load(counts(),index)
	if proposal.ok:
		data = proposal
		size_index = index
		revisions += 1
	return proposal


func probe(kind: int) -> Dictionary:
	var next := counts()
	next[kind] += 1
	return compile_load(next,size_index)


static func _orientations(d: Vector3i, bounds: Vector3i) -> Array:
	var variants := []
	for v in [d,Vector3i(d.z,d.y,d.x),Vector3i(d.x,d.z,d.y),Vector3i(d.y,d.z,d.x),
			Vector3i(d.z,d.x,d.y),Vector3i(d.y,d.x,d.z)]:
		if not variants.has(v):
			variants.append(v)
	# Первым пробуем поворот, при котором в пустой ящик войдёт больше копий.
	variants.sort_custom(func(a,b): return volume(bounds/a)>volume(bounds/b))
	return variants


## Плотная опора по всей площади. Отверстия под нависающими деталями не ищем.
static func _place(h: PackedInt32Array, bounds: Vector3i, d: Vector3i, attempt: int) -> AABB:
	var variants := _orientations(d,bounds)
	if attempt == 1:
		variants.reverse()
	if attempt == 2:
		variants.sort_custom(func(a,b): return a.y < b.y)
	if attempt == 3:
		variants.sort_custom(func(a,b): return a.y > b.y)
	for v in variants:
		if v.x > bounds.x or v.z > bounds.z or v.y > bounds.y:
			continue
		for z in bounds.z-v.z+1:
			for x in bounds.x-v.x+1:
				var y := h[z*bounds.x+x]
				if y+v.y > bounds.y:
					continue
				var flat := true
				for j in range(z,z+v.z):
					for i in range(x,x+v.x):
						if h[j*bounds.x+i] != y:
							flat = false
							break
					if not flat:
						break
				if flat:
					for j in range(z,z+v.z):
						for i in range(x,x+v.x):
							h[j*bounds.x+i] += v.y
					return AABB(Vector3(x,y,z),Vector3(v))
	return AABB()


static func _add(sum: Dictionary, kg: float, center: Vector3, extent: Vector3, kind: int) -> void:
	Moments._add(sum,kg,center,extent)
	sum.blocks.append([center,extent,kind])


## Мелкие предметы сетки занимают по ячейке. Гибрид заполняет остаток
## общим объёмом. Объединяем соседние ячейки одного ряда в один брусок.
static func _fill(sum: Dictionary, h: PackedInt32Array, b: Vector3i, cells: int, kg: float, kind: int) -> void:
	var left := cells
	for y in b.y:
		for z in b.z:
			var x := 0
			while x < b.x:
				if h[z*b.x+x] != y:
					x += 1
					continue
				var start := x
				while left and x < b.x and h[z*b.x+x] == y:
					h[z*b.x+x] += 1
					x += 1
					left -= 1
				var extent := Vector3(x-start,1,1)
				var p := Vector3(start,y,z)+(extent-Vector3(b))*0.5
				_add(sum,kg*(x-start)/cells,p*0.05,extent*0.05,kind)
				if not left:
					return
	assert(left == 0)


func compile_load(n: Array, index: int, attempt := 0) -> Dictionary:
	var size: Vector3i = SIZES[index]
	var capacity := volume(size)
	var bounds := size/CELL
	var extent := Vector3(size)*0.01
	var sum := {"ok":true,"kg":0.0,"first":Vector3.ZERO,"inertia":Vector3.ZERO,"count":0,
		"blocks":[],"units":0,"used":0,"actual":0,"capacity":capacity,"extent":extent}
	Moments._add(sum,TARE,Vector3.ZERO,extent)
	var bulk := 0
	var bulk_kg := 0.0
	var cells := 0
	for k in NAMES.size():
		var cm3: int = volume(DIM[k])*n[k]
		sum.actual += cm3
		sum.units += n[k]
		if mode == Mode.VOLUME or (mode == Mode.HYBRID and k >= BULK):
			bulk += cm3
			bulk_kg += KG[k]*n[k]
		else:
			cells += n[k] if k >= BULK else cm3/125
	sum.used = sum.actual if mode == Mode.VOLUME else (cells+ceili(bulk/125.0))*125
	if sum.used > capacity:
		return {"ok":false,"reason":"Нет места в сетке" if sum.actual <= capacity else "Не хватает объёма"}
	if mode == Mode.VOLUME:
		if bulk:
			var height: float = extent.y*bulk/capacity
			_add(sum,bulk_kg,Vector3(0,(height-extent.y)/2,0),Vector3(extent.x,height,extent.z),-1)
	else:
		var h := PackedInt32Array()
		h.resize(bounds.x*bounds.z)
		# При нехватке места меняем порядок поворотов для тесных зазоров.
		for k in ([1,0,3,2,4,5,6] if attempt==2 else ORDER):
			if n[k] == 0:
				continue
			if k >= BULK:
				if mode == Mode.GRID:
					_fill(sum,h,bounds,n[k],KG[k]*n[k],k)
				continue
			for i in n[k]:
				var policy := attempt if k>=2 else 0
				# Смешанный ряд инструментов. Треть ставим торцом, остальные плашмя.
				if attempt==2 and k==3 and i < n[k]/3:
					policy = 3
				var rect := _place(h,bounds,DIM[k]/CELL,policy)
				if not rect.has_volume():
					if attempt < 2 and n[2] and n[3] and k >= 2:
						return compile_load(n,index,attempt+1)
					return {"ok":false,"reason":NAMES[k]+" не помещается по осям или нет опоры"}
				_add(sum,KG[k],(rect.get_center()-Vector3(bounds)*0.5)*0.05,rect.size*0.05,k)
		if bulk:
			_fill(sum,h,bounds,ceili(bulk/125.0),bulk_kg,-1)
	var center: Vector3 = sum.first/sum.kg
	sum.center = center
	sum.inertia -= (Vector3.ONE*center.length_squared()-center*center)*sum.kg
	return sum
