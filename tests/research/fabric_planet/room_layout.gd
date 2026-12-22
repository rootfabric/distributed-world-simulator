extends RefCounted


static func layout() -> Array:
	var plans := []
	for y in 4:
		for x in range(-2,3):
			plans.append([Vector3i(x,y,-1),2,"P1"])
		for x in [-2,0,2]:
			plans.append([Vector3i(x,y,1),0,"P2"])
		for x in [-2,2]:
			plans.append([Vector3i(x,y,0),0,"P1"])
	for x in range(-2,3):
		for z in range(-1,2):
			plans.append([Vector3i(x,4,z),1 if z==1 else 2,"P2"])
	return plans
