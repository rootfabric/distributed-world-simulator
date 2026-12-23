extends SceneTree
const Lab = preload("res://scripts/research/fabric_planet/blender_workbench.tscn")
const Assembly = preload("res://scripts/research/fabric_planet/blender_assembly.gd")
const Car = preload("res://scripts/research/fabric_planet/sedan_car.gd")
const Session = preload("res://scripts/research/fabric_planet/sedan_session.gd")
const Glass = preload("res://scripts/research/fabric_planet/blender_glass.gd")
var checks := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		print("FAIL ",label)
		errors += 1


func ticks(n: int) -> void:
	for i in n:
		await physics_frame


func run() -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string(Assembly.SAMPLE))
	check(Assembly.validate(data)=="","sample")
	var bad: Dictionary = data.duplicate(true)
	bad.parts[0].grade = "unregistered"
	check(Assembly.validate(bad)!="","bad grade")
	bad = data.duplicate(true)
	bad.joints[0].b = "missing"
	check(Assembly.validate(bad)!="","bad joint")
	bad = data.duplicate(true)
	bad.parts[0].indices[0] = -1
	check(Assembly.validate(bad)!="","bad index")
	var scene := Lab.instantiate()
	var start := Time.get_ticks_usec()
	root.add_child(scene)
	var model: Assembly = scene.model
	print("scene_ms=",(Time.get_ticks_usec()-start)*.001," kg=",model.total)
	check(model.bodies.size()==1 and model.graph.parts.size()==12 and model.graph.bonds.size()==19,"compiled")
	await ticks(180)
	check(not model.is_physics_processing() and model.builds==1,"idle")
	var id: int = model.names.Guard
	var p: Dictionary = model.graph.parts[id]
	check(is_equal_approx(p.kg,data.parts[id].measure*0.006*2490),"area mass")
	var col: CollisionShape3D = model.colliders[id]
	var ray := Vector3.FORWARD
	var hit := model.pick(col.global_position-ray*2,ray)
	check(hit.get("id")==id,"pick curved sheet")
	var old: RigidBody3D = model.body_for[id]
	var shape := col.shape
	model.strike(hit,140)
	check(model.graph.broken==0 and model.body_for[id]==old and col.shape==shape,"local crack only")
	var mat: ShaderMaterial = p.skin.get_child(0).material_override
	check(mat.shader==Glass.Film and mat.get_meta("centers").size()==1,"fracture shader")
	var y := col.global_position.y
	model.strike(hit,3600)
	check(model.graph.broken==4 and model.bodies.size()==2,"released glazing")
	check(model.builds==3 and col.shape==shape,"moved existing collider")
	await ticks(125)
	print("drop_m=",y-col.global_position.y," bonds_broken=",model.graph.broken," groups=",model.bodies.size())
	check(col.global_position.y<y-.3,"gravity")
	check(is_equal_approx(model.total,model.bodies[0].mass+model.bodies[1].mass),"split mass")
	var detached: RigidBody3D = model.body_for[id]
	var apron: int = model.names.Apron
	var metal: Dictionary = model.graph.parts[apron]
	var first := model.colliders[apron] as CollisionShape3D
	var h := model.pick(first.global_position-ray*2,ray)
	check(h.get("id")==apron,"metal")
	model.strike(h,240)
	check(metal.cell.depth>0,"metal deformation")
	check(model.body_for[id]==detached,"independent island")
	scene.free()
	# A second, distinct file with renamed parts, unconnected groups and different gauge.
	var other := Assembly.new()
	root.add_child(other)
	data.parts[id].mm = 12.0
	data.parts[id].id = "other"
	data.joints = []
	var path := "user://assembly_grade_test.fabric.json"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify(data,"",false,true))
	file.close()
	check(other.load_file(path)=="" and other.bodies.size()==12,"arbitrary ids")
	check(is_equal_approx(other.graph.parts[other.names.other].kg,p.kg*2),"double gauge")
	other.free()
	check_glass()
	print("ASSEMBLY checks=",checks," errors=",errors)
	quit(int(errors>0))


func check_glass() -> void:
	var car := Car.new(10000,false,true)
	root.add_child(car)
	var id: int = car.spec.ids.front_glass
	var skin: Node3D = car.skins[id]
	var mat: ShaderMaterial = skin.paints[0]
	var target := skin.to_global(Vector3(0,.06,.27))
	var ray := Vector3(-1,-.65,0).normalized()
	var hit := car.pick(target-ray*2,ray)
	check(hit.get("id")==id,"windscreen ray")
	var local: Vector3 = hit.point-car.spec.parts[id].center
	check(car.impact(hit,ray,216,.2),"windscreen impact")
	check(skin.get_child_count()==1 and mat.shader==Glass.Film,"no floating mesh")
	var mark: Vector4 = mat.get_meta("centers")[0]
	var error := local.distance_to(Vector3(mark.x,mark.y,mark.z))
	print("windscreen_anchor_mm=",error*1000.0)
	check(error<0.00001,"correct anchor")
	var d: Car.Door = car.gates[car.spec.doors[-1]]
	var p := d.leaf.to_global(Vector3(.57,1.34,0))
	hit = car.pick(p+Vector3.BACK*2,Vector3.FORWARD)
	check(hit.get("part")=="glass","side ray")
	car.impact(hit,Vector3.FORWARD,216,.2)
	var g := d.parts.glass
	check(g.visible and g.get_child_count()==0 and g.material_override.get_meta("centers").size()==1,"side crack")
	var save := "user://assembly_pane.bin"
	check(Session.new(car).save_file(save),"save")
	var copy := Car.new(10000,false,true)
	root.add_child(copy)
	check(Session.new(copy).restore(Session.read_file(save)),"restore")
	check(copy.skins[id].paints[0].get_meta("centers")[0]==mark,"replay same center")
	car.impact(hit,Vector3.FORWARD,300,.2)
	check(not g.visible and d.parts.glass_col.disabled,"glass and shader removed")
	copy.free()
	car.free()
