extends SceneTree

const Plan = preload("res://scripts/world/earth/earth_building_plan.gd")
const House = preload("res://scripts/research/fabric_planet/house.gd")
var failed := false


func _initialize() -> void:
	_test.call_deferred()


func check(valid: bool, label: String) -> void:
	if not valid and not failed:
		push_error(label)
		failed = true


func _check_geometry(plan: Plan, style: int) -> void:
	var bounds := AABB()
	var boxes: Array[AABB] = []
	for i in plan.count:
		var box := plan.pose[i] * AABB(-plan.size[i] * 0.5, plan.size[i])
		bounds = bounds.merge(box)
		if style > 0:
			check(plan.color_for(i).a == 1.0, "opaque colors")
			check(box.position.y < 0.01 or not plan.seats[i].is_empty(), "ground contact")
			for seat in plan.seats[i]:
				for id in seat:
					check(id < i and is_equal_approx(boxes[id].end.y, box.position.y)
						and boxes[id].intersects(box.grow(0.001)), "support order and contact")
			for other in boxes:
				check(not other.intersects(box.grow(-0.001)), "overlapping blocks")
			boxes.append(box)
	print("bounds=", bounds)
	check(bounds.size.x <= 9 and bounds.size.z <= 8 and plan.count < 1000, "geometry budget")


func _test() -> void:
	for style in 3:
		var plan := Plan.new(style)
		var house := House.new()
		house.position = Vector3(style * 512.0, 0, 0)
		root.add_child(house)
		house.setup(plan)
		print("style=", style, " parts=", plan.count, " mass=", plan.total,
			" weak=", house.weak.size())
		check(house.weak.is_empty() and house.balanced() and house.moving.is_empty(), "initial support")
		_check_geometry(plan, style)
		var eye := Vector3(-1.6, 1.4, 5.0)
		var target := int(plan.intersect(eye, eye + Vector3.FORWARD * 3.3, house.hp, 0.035).x)
		check(target >= 0 and plan.kind[target] == plan.BRICK, "pickaxe aim")
		eye.x = 0.0
		check(plan.intersect(eye, eye + Vector3.FORWARD * 5, house.hp).x == -1, "doorway")
		if style > 0:
			for level in (2 if style == 1 else 5):
				var window := Vector3(-2.5, 1.65 + level * Plan.LEVEL, 5.0)
				check(plan.intersect(window, window + Vector3.FORWARD * 4, house.hp).x == -1, "window")
		house.velocity = Vector3.FORWARD * (12.0 if style == 0 else 10.5)
		house.preset = 2
		house.shots += 1
		house._impact(target)
		house.phase = house.BREAK
		print("lost=", house.lost, " moving=", house.moving.size())
		check(house.balanced() and house.lost > 0 and house.moving.size() > 1, "collapse")
		if style > 0:
			check(house.decks > 0 and house.roofs > 0, "upper storey loses bearing")
		for tick in 540:
			await physics_frame
			await physics_frame
			if not house.tick():
				break
		print("packed=", house.compactions, " phase=", house.phase, " lost=", house.lost,
			" direct=", house.direct, " moving=", house.moving.size(), " bakes=", house.bakes)
		check(house.phase == house.SLEEP and house.rest.has(target) and house.balanced(), "rubble settled")
		check(house.snapshot().poses.size() == 2 * (house.lost + house.direct + house.crushed), "debris snapshot")
		house.reset()
		check(house.hp.count(100) == plan.count and house.moving.is_empty()
			and house.rest.is_empty() and house.balanced() and house.weak.is_empty(), "rebuild")
		house.free()
	print("EARTH_BUILDING_PLAN ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
