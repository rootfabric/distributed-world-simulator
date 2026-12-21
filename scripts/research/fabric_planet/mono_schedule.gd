extends RefCounted
## A sleeping surface has no callback. Only launch and re-fracture wake it.
var active := []
var visits := 0


func wake(target: Node3D) -> void:
	if target.busy() and not active.has(target):
		active.append(target)


func step(dt: float) -> void:
	for i in range(active.size()-1,-1,-1):
		var target = active[i]
		if target.kind==0 and Engine.get_physics_frames()%2!=0:
			continue
		visits += 1
		target.step(dt*2 if target.kind==0 else dt)
		if not target.busy():
			active.remove_at(i)
