extends "breach_world.gd"
const Wall = preload("masonry_slab.gd")
var compile_us := 0
var recompiles := 0
var park_us := 0
var last_park_us := 0
var cuts := 0


func _ready() -> void:
	var start := Time.get_ticks_usec()
	super._ready()
	compile_us = Time.get_ticks_usec()-start


func _new_slab() -> Plate:
	var slab := Wall.new()
	slab.assemble()
	return slab


func _static_collider(item: Dictionary) -> CollisionShape3D:
	if item.slab.depth.is_empty():
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(6,3,Plate.D)
		col.shape = shape
		return col
	return super._static_collider(item)


func _fixed_base() -> bool:
	return true


func _finish() -> ShaderMaterial:
	var paint := ShaderMaterial.new()
	paint.shader = preload("masonry_finish.gdshader")
	return paint


func _replace(item: Dictionary,children: Array,axis: Vector3) -> void:
	recompiles += 1
	super._replace(item,children,axis)


func park(g: Dictionary) -> void:
	var start := Time.get_ticks_usec()
	super.park(g)
	last_park_us = Time.get_ticks_usec()-start
	park_us += last_park_us


func chisel(uid: int,at: Vector2,double: bool,work: float) -> Dictionary:
	if not sections.has(uid) or not at.is_finite():
		return {}
	var start := Time.get_ticks_usec()
	var item: Dictionary = sections[uid]
	var slab: Wall = item.slab
	var id := slab.block_at(at)
	if id<0:
		return {}
	var ids := Wall.layout.group(id,double)
	if double and slab.available(Vector2i(mini(id,ids[1]),maxi(id,ids[1])))<=0.0:
		return {}
	var result := slab.chisel(ids,at,work)
	if not result:
		return {}
	cuts += 1
	last_spent = result.spent
	last_breaks = result.severed
	last_groups = 1
	if result.sections.size()>1:
		_replace(item,result.sections,Vector3.BACK)
	else:
		_lines(item)
	elapsed = Time.get_ticks_usec()-start
	return result
