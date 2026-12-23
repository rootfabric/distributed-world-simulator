extends Node3D
## A round stores no target or section id. A previous hit may rebuild the wall.
const Sheets = preload("sheet_world.gd")
const MAX_ACTIVE := 32
const DISTANCE := 3.8
var active := []
var fired := 0
var misses := 0
var peak := 0


func clear() -> void:
	for child in get_children():
		child.free()
	active.clear()
	fired = 0
	misses = 0
	peak = 0


func launch(target: Vector3,ray: Vector3,mass: float,speed: float,compact: bool) -> bool:
	if active.size()>=MAX_ACTIVE:
		return false
	var model := MeshInstance3D.new()
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.albedo_color = Color("ffbd4f")
	model.mesh = SphereMesh.new()
	model.material_override = paint
	model.scale = Vector3.ONE*(0.08 if compact else 0.13+sqrt(mass)*0.021)
	model.position = target-ray*DISTANCE
	add_child(model)
	fired += 1
	active.append({"model":model,"ray":ray,"speed":speed,"left":DISTANCE+2.0,
		"energy":mass*speed*speed*0.5,"spread":0.21 if compact else 1.0})
	peak = maxi(peak,active.size())
	return true


func step(world: Node3D,dt: float,on_result: Callable) -> bool:
	var sheets := world as Sheets
	var start := Time.get_ticks_usec()
	var resolved := false
	if sheets:
		sheets.begin_step(active.size()>1)
	# Resolve in launch order within a tick. Re-query after each impact,
	# including when two rounds cross the wall in the same physics frame.
	for shot in active.duplicate():
		var model: MeshInstance3D = shot.model
		var length := minf(shot.left,shot.speed*dt)
		var hit: Dictionary = world.pick(model.position,shot.ray,length)
		shot.left -= length
		if not hit and shot.left>0:
			model.position += shot.ray*length
			continue
		resolved = true
		active.erase(shot)
		if hit:
			hit.momentum = 2.0*shot.energy/shot.speed
		if hit and world.impact(hit,shot.ray,shot.energy,shot.spread):
			if shot.spread<1:
				_flash(hit.world,shot.ray)
		else:
			misses += 1
			hit = {}
		model.free()
		on_result.call(hit)
	if sheets:
		sheets.end_step(start)
		return resolved
	return false


func _flash(at: Vector3,ray: Vector3) -> void:
	# The compact shot may complete in one tick. Leave a short impact flash.
	var flash := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.albedo_color = Color("ffe987")
	sphere.material = paint
	flash.mesh = sphere
	flash.position = at-ray*0.12
	flash.scale = Vector3.ONE*0.24
	add_child(flash)
	var fade := flash.create_tween()
	fade.tween_property(flash,"scale",Vector3.ONE*0.01,0.12)
	fade.tween_callback(flash.queue_free)
