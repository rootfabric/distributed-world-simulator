extends RefCounted
## One physical body per spatial batch. Members keep their own local
## reference frame, visual, mass, rest intervals and deformation history.
const CELL := 6.0
const LIMIT := 12
var batches := {}
var members := {}
var above := {}
var lost := {}
var wakes := 0
var checked := 0
var anchored_by := {}
var rest := preload("rubble_rest.gd").new()
var compact_shapes := 0


static func member(body: Object,index: int) -> Dictionary:
	if not is_instance_valid(body):
		return {}
	if not body.has_meta("pile"):
		return body.get_meta("fragment") if body.has_meta("fragment") else {}
	if index<0 or index>=PhysicsServer3D.body_get_shape_count(body.get_rid()):
		return {}
	var owner: Object = body.shape_owner_get_owner(body.shape_find_owner(index))
	return owner.get_meta("fragment") if is_instance_valid(owner) else {}


func _edge(g: Dictionary,other: Object,shape: int,normal: Vector3,point: Vector3) -> void:
	if normal.y<0.35 or not is_instance_valid(other):
		return
	var lower := member(other,shape)
	if not lower.is_empty():
		var id: int = lower.tag
		if id!=g.tag:
			g.supports[id] = true
	elif other is StaticBody3D and not other.has_meta("pile"):
		var id := other.get_instance_id()
		if other.has_meta("ground"):
			g.anchors[id] = true
		else:
			if not g.anchors.has(id):
				g.anchors[id] = []
			g.anchors[id].append(other.to_local(point))


# When the manifold has already been retired by the solver, sweeping a
# whole compound against the dense static soup scales poorly. Probe the
# underside of each collision run, preserving distinct supporting owners.
func _probe(g: Dictionary,body: RigidBody3D) -> void:
	var state := body.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.new()
	query.exclude = [body.get_rid()]
	query.collision_mask = body.collision_mask
	var pose := body.global_transform
	var down := pose.basis.inverse()*Vector3.DOWN
	var axis := down.abs().max_axis_index()
	var face := Vector3.ZERO
	face[axis] = signf(down[axis])
	var u := (axis+1)%3
	var v := (axis+2)%3
	for box: AABB in g.panel.shapes:
		var half := box.size*0.4925
		var center := box.get_center()+face*half
		for k in 5:
			var point := center
			if k!=0:
				point[u] += half[u]*(0.97 if k&1 else -0.97)
				point[v] += half[v]*(0.97 if k>2 else -0.97)
			var at := pose*point
			query.from = at+Vector3.UP*0.025
			query.to = at+Vector3.DOWN*0.035
			var hit := state.intersect_ray(query)
			if not hit.is_empty():
				_edge(g,hit.collider,hit.shape,hit.normal,hit.position)


func _supports(g: Dictionary,sweep := true) -> void:
	var body: RigidBody3D = g.body
	g.supports = {}
	g.anchors = {}
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state!=null:
		for i in state.get_contact_count():
			_edge(g,state.get_contact_collider_object(i),state.get_contact_collider_shape(i),
				state.get_contact_local_normal(i),state.get_contact_collider_position(i))
	# Early members of the same settling batch may have retired already.
	# A short shape sweep recovers those contacts and small solver gaps.
	if sweep and g.supports.is_empty() and g.anchors.is_empty():
		if g.has("panel") and g.panel.shapes.size()>4:
			_probe(g,body)
			return
		var query := PhysicsTestMotionParameters3D.new()
		query.from = body.global_transform
		query.motion = Vector3.DOWN*0.035
		query.recovery_as_collision = true
		query.max_collisions = 16
		var result := PhysicsTestMotionResult3D.new()
		if PhysicsServer3D.body_test_motion(body.get_rid(),query,result):
			for i in result.get_collision_count():
				_edge(g,result.get_collider(i),result.get_collider_shape(i),result.get_collision_normal(i),result.get_collision_point(i))


func _batch(parent: Node3D,pos: Vector3,shapes: int) -> StaticBody3D:
	var cell := Vector3i((pos/CELL+Vector3.ONE*0.5).floor())
	if not batches.has(cell):
		batches[cell] = []
	for body in batches[cell]:
		# Shape owner removal reindexes subsequent shapes. Bound that work
		# even when individual panels have hundreds of surface intervals.
		if body.get_meta("count")<LIMIT and PhysicsServer3D.body_get_shape_count(body.get_rid())+shapes<=48:
			return body
	var batch := StaticBody3D.new()
	batch.set_meta("pile",cell)
	batch.set_meta("count",0)
	parent.add_child(batch)
	batches[cell].append(batch)
	return batch


# A removed wall tile or deck invalidates only its direct dependents.
# The signal only records loss. Structural mutations run at a safe step.
func _anchor_lost(id: int) -> void:
	for tag in anchored_by.get(id,{}):
		if members.has(tag):
			members[tag].anchors.erase(id)
			lost[tag] = true
	anchored_by.erase(id)


# A local deck/end hit can replace shapes without removing the anchor.
# Invalidate only members whose actual contact points all lost material.
func recheck(body: StaticBody3D,boxes: Array) -> void:
	var id := body.get_instance_id()
	if not anchored_by.has(id):
		return
	for tag in anchored_by[id].keys():
		var g: Dictionary = members[tag]
		var points = g.anchors[id]
		var retained := []
		if points is Array:
			for point in points:
				for box: AABB in boxes:
					if box.grow(0.012).has_point(point):
						retained.append(point)
						break
		if retained.is_empty():
			g.anchors.erase(id)
			anchored_by[id].erase(tag)
			lost[tag] = true
		else:
			g.anchors[id] = retained
	if anchored_by[id].is_empty():
		anchored_by.erase(id)


func register_links(g: Dictionary) -> void:
	for id in g.supports:
		if not above.has(id):
			above[id] = {}
		above[id][g.tag] = true
	for id in g.anchors:
		if not anchored_by.has(id):
			anchored_by[id] = {}
			var node := instance_from_id(id) as Node
			var callback := _anchor_lost.bind(id)
			if not node.tree_exiting.is_connected(callback):
				node.tree_exiting.connect(callback,CONNECT_ONE_SHOT)
		anchored_by[id][g.tag] = true


func park(parent: Node3D,g: Dictionary) -> void:
	if not g.erase("prepared"):
		_supports(g)
	register_links(g)
	var old: RigidBody3D = g.body
	# A parked complex member needs only one owner. Concave collision is
	# static-only. Keep the original convex runs cached for waking.
	var compact: bool = g.has("panel") and g.panel.shapes.size()>4
	var batch := _batch(parent,old.position,1 if compact else old.get_shape_owners().size())
	var node := Node3D.new()
	node.transform = old.transform
	parent.add_child(node)
	g.body = node
	if g.has("job"):
		g.job.body = node
	g.batch = batch
	g.owners = []
	node.set_meta("fragment",g)
	if compact:
		var owner := batch.create_shape_owner(node)
		batch.shape_owner_set_transform(owner,node.transform)
		batch.shape_owner_add_shape(owner,g.panel.static_shape())
		g.owners.append(owner)
		compact_shapes += 1
	for child in old.get_children():
		if child is CollisionShape3D:
			if compact:
				continue
			var owner := batch.create_shape_owner(node)
			batch.shape_owner_set_transform(owner,node.transform*child.transform)
			batch.shape_owner_add_shape(owner,child.shape)
			g.owners.append(owner)
		else:
			child.reparent(node,false)
	batch.set_meta("count",int(batch.get_meta("count"))+1)
	members[g.tag] = g
	old.free()


func remove(g: Dictionary) -> void:
	var tag: int = g.tag
	if above.has(tag):
		for upper in above[tag]:
			if members.has(upper):
				members[upper].supports.erase(tag)
				lost[upper] = true
		above.erase(tag)
	if not members.has(tag):
		return
	members.erase(tag)
	for id in g.anchors:
		if anchored_by.has(id):
			anchored_by[id].erase(tag)
			if anchored_by[id].is_empty():
				anchored_by.erase(id)
	lost.erase(tag)
	for id in g.supports:
		if above.has(id):
			above[id].erase(tag)
			if above[id].is_empty():
				above.erase(id)
	var batch: StaticBody3D = g.batch
	var count: int = batch.get_meta("count")-1
	if count==0:
		var cell: Vector3i = batch.get_meta("pile")
		batches[cell].erase(batch)
		if batches[cell].is_empty():
			batches.erase(cell)
		batch.free()
	else:
		for owner in g.owners:
			batch.remove_shape_owner(owner)
		batch.set_meta("count",count)


func _rooted(tag: int) -> bool:
	var seen := {}
	var pending := [tag]
	while not pending.is_empty():
		var id: int = pending.pop_back()
		if seen.has(id) or not members.has(id):
			continue
		seen[id] = true
		var g: Dictionary = members[id]
		for anchor in g.anchors:
			if is_instance_id_valid(anchor):
				return true
		pending.append_array(g.supports.keys())
	return false


func wake(tower: Node3D) -> void:
	while not lost.is_empty():
		var tags := lost.keys()
		lost.clear()
		for tag in tags:
			checked += 1
			if not members.has(tag) or _rooted(tag):
				continue
			var g: Dictionary = members[tag]
			tower._unload(g)
			tower.debris.unpark(tower.debris.parked.find(g))
			tower._monitor(tower.debris.active.back())
			wakes += 1


func body_count() -> int:
	var total := 0
	for group in batches.values():
		total += group.size()
	return total
