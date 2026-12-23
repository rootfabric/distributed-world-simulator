extends SceneTree
const Car = preload("res://scripts/research/fabric_planet/sedan_car.gd")

func _initialize():
	call_deferred("probe")

func probe():
	var car := Car.new(10000,false,true)
	root.add_child(car)
	var id: int = car.spec.ids.front_glass
	var skin = car.skins[id]
	var ray := Vector3(-1,-.65,0).normalized()
	var target: Vector3 = skin.to_global(Vector3(0,.06,.27))
	var hit := car.pick(target-ray*2,ray)
	car.impact(hit,ray,216,.2)
	var state := Car.Lyra.refit(skin,car.spec.cells[id])
	var best := INF
	var index := 0
	for i in range(0,state.rest.size(),3):
		var d: float = state.rest[i].distance_to(Vector3(0,.03,.12))
		if d<best:
			best = d
			index = i
	var j := index
	var before: Vector3 = (state.rest[j]+state.rest[j+1]+state.rest[j+2])/3
	var now: Vector3 = (state.faces[j]+state.faces[j+1]+state.faces[j+2])/3
	hit = car.pick(skin.to_global(now)-ray*2,ray)
	if hit.get("id")!=id:
		quit(1)
		return
	car.impact(hit,ray,216,.2)
	var marks = skin.paints[0].get_meta("centers")
	var m: Vector4 = marks[-1]
	var error := before.distance_to(Vector3(m.x,m.y,m.z))
	print("deformation_mm=",before.distance_to(now)*1000," markers=",marks.size()," anchor_error_mm=",error*1000)
	car.free()
	quit(int(marks.size()!=2 or error>1e-5))
