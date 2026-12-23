extends "res://scripts/research/fabric_planet/m9_tower.gd"
## Compact settled debris in small batches, including on surviving decks.
const HEIGHTS := [10,20,30,40]
const GROUND := Vector3(800,256,800)
var compacted := 0


func step(dt: float) -> void:
	debris.rest_distance = 0.085 if deck_losses>0 else 0.024
	super.step(dt)
	if deck_losses>0 and debris.frames>(60 if decks.is_empty() else 150) and not debris.active.is_empty():
		_compact()


func _trapped(_g: Dictionary) -> bool:
	return false


func _compact(early := false) -> void:
	var count := 0
	for i in range(debris.active.size()-1,-1,-1):
		var g: Dictionary = debris.active[i]
		var b: RigidBody3D = g.body
		if early and (frames-g.born_at<18 or g.touch==0 or b.linear_velocity.length_squared()>0.16):
			g.still = 0
			continue
		# A trapped shard can alternate between equal and opposite solver
		# velocities without going anywhere. Require two seconds in a
		# bounded pose, in persistent contact, before relying on pose alone.
		if not g.get("bounded",0):
			g.reference = b.transform
			g.support_ticks = 0
			g.bounded = 0
		if b.position.distance_to(g.reference.origin)>0.14 or b.quaternion.angle_to(g.reference.basis.get_rotation_quaternion())>0.32:
			g.bounded = 0
		else:
			g.bounded += 1
			g.support_ticks += int(g.touch>0)
		var settled: bool = g.bounded>=120 and g.support_ticks*5>=4*g.bounded and g.touch>0
		var trapped := _trapped(g)
		if g.touch==0 or (not settled and b.linear_velocity.length_squared()>9.0):
			g.still = 0
			continue
		var seat := false
		for other in b.get_colliding_bodies():
			if other is StaticBody3D:
				seat = true
				break
		if early and not seat:
			continue
		if not seat:
			# Dissipate low-speed jitter in the dense contact pile and
			# require twice the stability interval for indirect contacts.
			if b.position.y<5*HEIGHT and b.linear_velocity.length_squared()<0.36:
				b.linear_damp = 28.0
				b.angular_damp = 32.0
		else:
			b.linear_damp = 48.0
			b.angular_damp = 48.0
		if not g.get("still",0):
			g.origin = b.position
			g.rotation = b.quaternion
			g.still = 0
		if not settled and not trapped and (b.position.distance_to(g.origin)>0.085 or b.quaternion.angle_to(g.rotation)>0.19):
			g.still = 0
			continue
		g.still += 1
		var quiet: bool = g.still>=(24 if seat else 48) and b.linear_velocity.length_squared()<0.16 and b.angular_velocity.length_squared()<0.5
		if quiet or settled or trapped:
			# Preserve the direct reaction computed by _transfer before
			# removing a body from the active contact monitors. _fail clears
			# this ledger and wakes the load if the supporting deck is lost.
			if decks.has(g.seat):
				if g.age<12:
					continue
				_parked[g.seat] = _parked.get(g.seat,Vector2.ZERO)+_shares(b.position.z)*g.kg
			debris.active.remove_at(i)
			_watch.remove_at(i)
			debris.park(g)
			compacted += 1
			count += 1
			if debris.active.is_empty():
				debris.baked += 1
			if count==12:
				break
