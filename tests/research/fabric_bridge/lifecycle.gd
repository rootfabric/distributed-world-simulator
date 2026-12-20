extends SceneTree
const Owner = preload("res://scripts/research/fabric_bridge/lab_owner.gd")
const F = preload("res://scripts/research/fabric_bridge/structures.gd")


func _initialize() -> void:
	quit(1)
	var owner = Owner.new()
	var init := owner.setup(F.bridge())
	if not init.success:
		printerr(init)
		return
	var before: String = owner.data.snapshot.checksum
	var old = owner.truss
	var cut := owner.edit("1", before, 1, "break", "bond/down001")
	if not cut.success:
		printerr(cut)
		return
	if old.evaluate(owner.data.snapshot.checksum, {}).error_code != "TRUSS_STALE":
		return
	if not owner.edit("1", before, 1, "break", "bond/down001").details.replay:
		return
	if owner.edit("1", before, 1, "repair", "bond/down001").error_code != "LAB_EVENT_CONFLICT":
		return
	if owner.edit("stale", before, 1, "repair", "bond/down001").error_code != "LAB_STALE":
		return
	var single := [{"kg": 80.0, "x": 8.0}]
	var double := single + single
	var alive := owner.settle(single)
	print("after first cut ", alive.success, " ", alive.details.get("events"))
	if not alive.success or not alive.details.supported:
		return
	var limited := owner.settle(double, 0)
	print("budget ", limited.error_code)
	if limited.error_code != "LAB_OVERLOAD":
		return
	var fall := owner.settle(double)
	print("fall ", fall)
	if not fall.success or fall.details.supported or fall.details.events.size() != 1:
		return
	var record := owner.save()
	var restarted := Owner.restore(bytes_to_var(var_to_bytes(record)))
	if not restarted.success:
		printerr(restarted)
		return
	record.payload.epoch = 8
	if Owner.restore(record).error_code != "LAB_CORRUPT":
		return
	owner = restarted.details.owner
	if owner.settle([]).details.supported or owner.data.snapshot.state_revision != 2:
		return
	if not owner.edit("1", before, 1, "break", "bond/down001").details.replay:
		return
	var repaired: Dictionary = owner.edit("kit", owner.data.snapshot.checksum, 1, "upgrade", "bond/up001")
	if not repaired.success or not owner.settle(double).details.supported:
		printerr(repaired)
		return
	var next: Dictionary = owner.transfer()
	if not next.success or owner.settle([]).success:
		return
	var moved = next.details.owner
	if moved.edit("old", moved.data.snapshot.checksum, 1, "break", "bond/up001").error_code != "LAB_EPOCH":
		return
	var back := moved.transfer() as Dictionary
	owner = back.details.owner
	if owner.epoch != 3 or moved.active or not owner.settle(double).details.supported:
		return
	if not owner.edit("again", owner.data.snapshot.checksum, 3, "break", "bond/up001").success:
		return
	if owner.settle([]).details.supported:
		return
	var heavy = Owner.new()
	if not heavy.setup(F.bridge()).success:
		return
	var cascade := heavy.settle([{"x": 8.0, "kg": 400.0}])
	print("cascade ", cascade)
	if not cascade.success or cascade.details.supported or cascade.details.events.size() < 2:
		return
	var simple = Owner.new()
	if not simple.setup(F.bridge(8, 2.0, false)).success:
		return
	var source: String = simple.data.snapshot.checksum
	if simple.edit("invalid", source, 1, "break", "bond/post000").success:
		return
	if not simple.edit("only", source, 1, "break", "bond/up001").success:
		return
	var reopened := Owner.restore(simple.save())
	if not reopened.success or reopened.details.owner.settle([]).details.supported:
		return
	if not reopened.details.owner.edit("only", source, 1, "break", "bond/up001").details.replay:
		return
	print("TRUSS_LIFECYCLE_PASS")
	quit(0)
