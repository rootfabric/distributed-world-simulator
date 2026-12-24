extends SceneTree
const Timber = preload("res://tools/treegen/trunk_wood.gd")
const Cut = preload("res://tools/treegen/trunk_cut.gd")
func _initialize():
	var checked := 0
	var errors := 0
	for kind in 4:
		for count in range(9,21):
			var h := clampf(count * Timber.BAND / 0.78, 6, 13)
			var w := h * (0.38 if kind<2 else 0.52)
			for i in range(1,count):
				var wood := Timber.new({"group":kind, "pose":Transform3D(Basis.from_scale(Vector3(w,h,w)),Vector3.ZERO)})
				var result := wood.strike(i*wood.step,1.0e6)
				var y := wood.cut / h
				var pieces := Cut.split(Timber.Grove.TEMPLATES[kind],y)
				var ok:bool = wood.ids.size()==count and result.damage==1 and wood.graph.broken==1 and is_equal_approx(wood.cut,i*wood.step)
				ok = ok and wood.log_center>wood.cut and wood.log_center<Timber.length_m(Transform3D(Basis.from_scale(Vector3(w,h,w)),Vector3.ZERO))
				ok = ok and is_equal_approx(wood.total_kg,wood.stump_kg+wood.detached_kg)
				ok = ok and absf(pieces[0].get_aabb().end.y-y)<0.00002 and absf(pieces[1].get_aabb().position.y-y)<0.00002
				ok = ok and pieces[0].get_surface_count()>=2 and pieces[1].get_surface_count()>=2
				if not ok:
					errors+=1
					print("failed ",kind," ",count," ",i)
				checked+=1
		print("checked through species ",kind," seams=",checked," errors=",errors)
	print("TIMBER_SWEEP ",checked," errors ",errors)
	quit(int(errors>0))
