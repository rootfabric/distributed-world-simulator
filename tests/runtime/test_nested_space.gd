extends SceneTree

const Space = preload("res://scripts/runtime/networked_gameplay/planet_duo/nested_space.gd")
const Worker = preload("res://scripts/runtime/networked_gameplay/planet_duo/authority.gd")
const Replica = preload("res://scripts/runtime/networked_gameplay/planet_duo/replica.gd")
var runs := 0
var failed := 0


func check(condition: bool, label: String) -> void:
	runs += 1
	if not condition:
		failed += 1
		printerr("[FAIL] ", label)


func _initialize() -> void:
	var s := Space.new()
	var open := Space.INITIAL
	var closed := Space.update(open, Space.DOOR_OPEN, false)
	check(closed > open and not closed & Space.DOOR_OPEN, "version")
	check(s.owner(Vector2(-6.001, 0), open) == "A", "outside zone")
	check(s.owner(Vector2(-6, 0), open) == "B", "zone boundary")
	check(s.owner(Vector2.ZERO, open) == "C", "room threshold")
	check(s.owner(Vector2.ZERO, Space.DOOR_OPEN) == "B", "room hosted by parent")
	check(s.resolve(Vector3(4, 5, 0)) == "zone", "above roof")
	check(s.resolve(Vector3(4, 15, 0)) == "planet", "above zone")
	check(s.resolve(Vector3(500, 0, 0)) == "", "outside root")
	check(s.visible(Vector2.LEFT, Vector2.RIGHT, open), "door sight")
	check(not s.visible(Vector2.LEFT, Vector2.RIGHT, closed), "closed sight")
	check(s.visible(Vector2(-1,-3), Vector2(1,-3), closed), "window sight")
	check(not s.visible(Vector2(-1,-3), Vector2(1,-3), closed, false), "no gift through glass")
	check(not s.visible(Vector2(-2,0), Vector2(9,0), open), "opaque back")
	for z in [-3.0, -1.5, 0.0, 1.5, 3.0]:
		for layout in [open, closed]:
			var pos := Vector2(-0.6,z)
			for i in range(10):
				pos = s.integrate(pos, Vector2.RIGHT, layout)
			check((pos.x > 0) == (z == 0.0 and layout == open), "no tunneling")
	var pos := Vector2(-0.5, 0)
	pos = s.integrate(pos, Vector2.RIGHT, open)
	check(s.integrate(pos, Vector2.RIGHT, closed) == pos, "closure before threshold")
	var worker := Worker.new("C")
	worker.space = s
	var state := {"id": "P1", "epoch": 3, "seq": 6, "layout": open, "pos": Vector2.ONE}
	state.merge(s.frame(state.pos, open))
	var packet := {"op":"warm", "state":state, "epoch":3, "p":"P1"}
	var bad := packet.duplicate(true)
	bad.state.local_pos.x += 0.02
	check(worker.execute(bad).has("error") and worker.slots.is_empty(), "wrong local coordinate")
	check(worker.execute(packet).has("checksum"), "valid warm")
	var write := {"op":"step","p":"P1","epoch":3,"seq":7,"layout":open,"axis":Vector2.LEFT}
	check(worker.execute(write).has("error"), "shadow cannot write")
	check(worker.execute({"op":"activate","p":"P1","epoch":4}).has("state"), "activate")
	check(worker.execute(write).has("error"), "old writer fenced")
	var client := Replica.new()
	client.space = s
	bad.state.owner = "C"
	check(client.accept({"P1":bad.state}, 0) != "", "invalid local projection")
	test_moving_ship()
	print("Nested space: %d assertions, %d failures" % [runs, failed])
	quit(int(failed > 0))


func test_moving_ship() -> void:
	var s := Space.new()
	var ship := AABB(-Vector3.ONE, 2 * Vector3.ONE)
	var pose := Transform3D(Basis.IDENTITY, Vector3(-7,0,0))
	check(s.add("ship","zone",pose,ship,"D"), "dock")
	check(not s.add("duplicate","zone",pose,ship,"D"), "overlapping siblings")
	check(not s.add("bad","unknown",pose,ship,"Z"), "orphan")
	var parent := "ship"
	# planet, zone, ship, then seven nested cabins.
	for i in range(7):
		var child := "cabin%d" % i
		var half := Vector3.ONE * (0.9 - i * 0.1)
		check(s.add(child,parent,Transform3D.IDENTITY,AABB(-half, 2 * half),"D"), "child")
		parent = child
	var passenger := Vector3(0.12,0,-0.04)
	var before: Vector3 = s.nodes[parent].frame3 * passenger
	check(s.resolve(before) == parent, "deepest of ten")
	check(not s.relocate("ship", parent, pose), "cycle")
	check(not s.relocate("ship", "zone", Transform3D.IDENTITY), "overlap on move")
	check(s.resolve(before) == parent, "rejected move is atomic")
	for i in range(20):
		pose.origin.z -= 0.15
		pose.basis = Basis(Vector3.UP, 0.02 * (i+1))
		check(s.relocate("ship","zone",pose), "move and rotate")
		var absolute: Vector3 = s.nodes[parent].frame3 * passenger
		check(s.resolve(absolute) == parent and (s.nodes[parent].inverse * absolute).is_equal_approx(passenger), "passenger")
	pose.origin = Vector3(-10,0,-3)
	check(s.relocate("ship","planet",pose), "change parent")
	var after: Vector3 = s.nodes[parent].frame3 * passenger
	check(s.resolve(after) == parent and s.resolve(before) == "zone", "no ghost ship")
	check((s.nodes[parent].inverse * after).is_equal_approx(passenger), "interior stable")
