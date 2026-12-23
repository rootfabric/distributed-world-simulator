extends SceneTree
const Session = preload("res://scripts/research/fabric_planet/sedan_session.gd")
const SAVE := "user://fabric_sedan_spring_test.bin"


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var errors := 0
	for inside in [false,true]:
		var car := Session.Car.new()
		root.add_child(car)
		var session := Session.new(car)
		var id: int = car.spec.doors[-1]
		var d: Session.Car.Door = car.gates[id]
		var ray := Vector3.BACK if inside else Vector3.FORWARD
		var point := d.leaf.to_global(Vector3(0.75,0.75,0))
		var h := d.pick(point-ray,ray)
		h.id = id
		car.impact(h,ray,72,1.0)
		var original := d.inner.sheet if inside else d.outer.sheet
		var copy := Session.Car.new()
		root.add_child(copy)
		var other := Session.new(copy)
		if not original.spring or not session.save_file(SAVE) or not other.restore(Session.read_file(SAVE)):
			errors += 1
		var gate: Session.Car.Door = copy.gates[id]
		var sheet := gate.inner.sheet if inside else gate.outer.sheet
		var at_load := sheet.spring.size()
		for i in 45:
			await physics_frame
		print("inner=",inside," active_at_load=",at_load," remaining=",sheet.spring.size()," settled=",not gate.is_physics_processing())
		if at_load==0 or sheet.spring or sheet.pos!=original.pos or gate.is_physics_processing() or not gate.latched:
			errors += 1
		car.free()
		copy.free()
	print("SEDAN_RESUME errors=",errors)
	quit(int(errors>0))
