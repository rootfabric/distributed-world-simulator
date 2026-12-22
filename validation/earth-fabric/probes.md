# Независимые проверки опоры

Для воспроизведения на проверенном коде использовались Godot 4.7.1 double, режим без графики и фиксированный шаг 60 Гц. Итоговые высоты приведены в [отчёте](ef-stack-review.md).

## ef-review-probe.gd

```gdscript
extends SceneTree
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var server := Buildings.new()
	root.add_child(server)
	var soil := Soil.new()
	server.setup(true)
	server.bind_terrain(soil)
	server.enable_objects()
	var space = server.objects
	var crate := {"at":Transform3D(Basis.IDENTITY,Vector3(-5,0.16,-1.8)), "key":"crate","launch":0}
	var lamp := {"at":Transform3D(Basis.IDENTITY,Vector3(-5,0.45,-1.8)), "key":"lamp","launch":0}
	space.reconcile({"crate":crate,"lamp":lamp})
	for frame in 350:
		await physics_frame
	print("stack ",space.snapshot())
	space.reconcile({"lamp":lamp})
	for frame in 350:
		await physics_frame
	print("after ",space.snapshot())
	server.free()
	quit()
```

## ef-stack-shape.gd

```gdscript
extends SceneTree
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var server := Buildings.new()
	root.add_child(server)
	var soil := Soil.new()
	server.setup(true)
	server.bind_terrain(soil)
	server.enable_objects()
	var space = server.objects
	var pile: StaticBody3D = server.houses[0].pile
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(1,0.32,1)
	shape.position = pile.to_local(Vector3(-5,0.16,-1.8))
	pile.add_child(shape)
	var spare := CollisionShape3D.new()
	spare.shape = BoxShape3D.new()
	spare.position = pile.to_local(Vector3(-8,0.5,-1.8))
	pile.add_child(spare)
	var lamp := {"at":Transform3D(Basis.IDENTITY,Vector3(-5,0.45,-1.8)), "key":"lamp","launch":0}
	space.reconcile({"lamp":lamp})
	for frame in 350:
		await physics_frame
	var before = space.snapshot().objects.lamp
	print("before ",before)
	shape.free()
	for frame in 350:
		await physics_frame
	var after = space.snapshot().objects.lamp
	print("after ",after)
	server.free()
	quit(int(not (before.rest and before.debris>0 and before.mm[1]>310 and after.rest and after.ground>0 and after.mm[1]<60)))
```

## ef-stack-sill.gd

```gdscript
extends SceneTree
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var server := Buildings.new()
	root.add_child(server)
	var soil := Soil.new()
	server.setup(true)
	server.bind_terrain(soil)
	server.enable_objects()
	var space = server.objects
	var lamp := {"at":Transform3D(Basis.IDENTITY,Vector3(9.22,1.06,-9.15)), "key":"lamp","launch":0}
	space.reconcile({"lamp":lamp})
	for frame in 350:
		await physics_frame
	var before = space.snapshot().objects.lamp
	print("before ",before)
	var player := {"position":{"x":9.22,"y":0,"z":-7.0},"orientation_yaw":0.0,"transport_session_id":"a"}
	print(server.strike("a",player,-0.43,1))
	for frame in 900:
		await physics_frame
	var after = space.snapshot().objects.lamp
	print("after ",after)
	print("house ",server.reports[1])
	server.free()
	quit(int(not (before.rest and before.wall>0 and before.mm[1]>900 and after.rest and after.mm[1]<800)))
```
