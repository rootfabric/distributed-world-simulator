extends Node3D
const View = preload("earth_kart_client.gd")
const Contact = preload("earth_contact.gd")
var views: Array[View] = []
var net
var mine: bool:
	get:
		for v in views:
			if v.mine:
				return true
		return false


func start(world,client) -> void:
	net = client
	for index in 2:
		var v := View.new()
		v.pool = self
		v.rig.configure(index)
		views.append(v)
		add_child(v)
		v.start(world,client)


func bind(client) -> void:
	net = client
	for v in views:
		v.bind(client)


func has_driver(id: String) -> bool:
	for v in views:
		if v.has_driver(id):
			return true
	return false


func selected() -> View:
	var p: Dictionary = net.get_local_player_record().get("position",{})
	var best := INF
	var closest := views[0]
	for v in views:
		if v.mine:
			return v
		if not p or not v.serial:
			continue
		var d := minf(v.rig.boarding_distance(p,v.shown,false),v.rig.boarding_distance(p,v.shown,true))
		if not is_finite(d):
			d = 100 + Contact.Road.distance(p,v.shown)
		if d<best:
			closest = v
			best = d
	return closest


func _near() -> bool:
	return selected()._near()


func key(event: InputEvent) -> bool:
	return selected().key(event)


# Show a conservative contact stop for the driver until the common result
# arrives. Never mutate motion history or the local material graph here.
func limit_view(owner_view: View,_now: int) -> void:
	var other := views[1] if owner_view==views[0] else views[0]
	if other.confirmed.is_empty() or owner_view.confirmed.is_empty():
		return
	var p: Dictionary = owner_view.confirmed.motion.duplicate()
	var q: Dictionary = other.confirmed.motion.duplicate()
	if Contact.Road.distance(p,q)>30:
		return
	for item in owner_view.history:
		var prev := p
		p = item.motion
		Contact.Road.move(q,Contact.Car.velocity(q)*Contact.Car.DT)
		if Contact.overlap(p,q):
			owner_view.shown = prev.duplicate()
			return


func append_debug(points: PackedVector3Array, bounds: AABB) -> void:
	for view in views:
		view.append_debug(points,bounds)


func report() -> Dictionary:
	var rows := []
	for v in views:
		rows.append(v.report().details)
	var ready := false
	for peer in views[0].app._m3_remote_presenters.values():
		if is_instance_valid(peer) and is_instance_valid(peer._avatar_host):
			ready = true
	var details := {"avatars":ready,"fleet":rows,"selected":selected().rig.vehicle}
	return {"success":true,"output":JSON.stringify(details),"details":details}
