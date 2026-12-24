extends SceneTree

const Frame = preload("res://scripts/network/transports/v2/protocol_frame_v2.gd")
const Logging = preload("res://scripts/world/earth/earth_logging.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const CELL := Vector2i(11,-10)


func _initialize() -> void:
	call_deferred("run")


func roundtrip(boxes: Array) -> bool:
	var wire := []
	for box in boxes:
		wire.append(Soil.encode_timber(box))
	var frame := Frame.create("frame/test/1","transport-session/test/1",1,Frame.ChannelPolicyScript.CONTROL,
		"RELIABLE_ORDERED","planet_simulator.kart",{"type":"EARTH_SWING","timber_boxes_um":wire})
	var encoded := Frame.encode(frame)
	if not encoded.success:
		return false
	var decoded := Frame.decode(encoded.details.packet)
	if not decoded.success:
		return false
	var rows: Array = decoded.details.frame.payload.timber_boxes_um
	if rows.size()!=boxes.size():
		return false
	for i in rows.size():
		var actual := Soil.decode_timber(rows[i])
		if actual.position.distance_to(boxes[i].position) > .000001 or actual.size.distance_to(boxes[i].size) > .000001:
			return false
	return true


func run() -> void:
	var trees := Logging.new()
	root.add_child(trees)
	trees.set_surface(Soil.Relief.new("drain 20260726"))
	var chart = trees.builder._map
	# A coasting car loads the sixteenth tree just past x=87.5. Its root
	# y=5.264837454888038e-10 used to break the second JSON pass in V2.
	var sample := AABB(Vector3(100.76082332313912,5.264837454888038e-10,-154.0021844874445),
		Vector3(.8600798845291138,9.987991333007813,.8600798845291138))
	var ok := roundtrip([sample]) and roundtrip([])
	for x in [76.,78.,80.,82.,84.,86.,87.5,88.]:
		trees.update_players([chart.point(66.,0.,-135.72),chart.point(x,0.,-133.8707002)])
		ok = ok and roundtrip(trees.obstacles(chart))
	var tree := trees.tree_at(CELL)
	var wood := Logging.Timber.new(tree)
	wood.cut = .42
	trees.timber[CELL] = wood
	trees._remove(CELL)
	trees._spawn(CELL,tree.pose)
	var stump := false
	for box: AABB in trees.obstacles(chart):
		if is_equal_approx(box.size.y,.42) and absf(box.get_center().x-89.734)<.1:
			stump = true
	ok = ok and stump and roundtrip(trees.obstacles(chart))
	trees.free()
	print("EARTH_TIMBER_WIRE ok=",ok," stump=",stump)
	quit(0 if ok else 1)
