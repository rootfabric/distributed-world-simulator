extends SceneTree
## Lockstep input batches with two independent Godot clients over real localhost TCP.
const Wire = preload("res://scripts/research/fabric_bridge/wire.gd")
const World = preload("res://scripts/research/fabric_bridge/world.gd")
const Owner = preload("res://scripts/research/fabric_bridge/lab_owner.gd")
const SAVE := "res://artifacts/bridge/restart.bin"
var net = Wire.new()
var deadline := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	deadline = Time.get_ticks_msec() + 30000
	var role := int(args[0])
	var port := int(args[1])
	var restart := args[2] == "restart"
	var passed := _host(port, restart) if role == 2 else _client(port, role, restart)
	if passed:
		print("TRUSS_NET_PASS ", args)
	quit(0 if passed else 1)


func _wait(peer: PacketPeerStream) -> Dictionary:
	while Time.get_ticks_msec() < deadline:
		if not Wire.poll(peer):
			return {}
		var message := Wire.read(peer)
		if not message.is_empty():
			return message
		OS.delay_msec(1)
	return {}


func _host(port: int, restart: bool) -> bool:
	var game = World.new()
	var saved := {}
	if restart:
		var file := FileAccess.open(SAVE, FileAccess.READ)
		if not file:
			return false
		saved = file.get_var(false)
		file.close()
	if not game.start(saved).success or net.listen(port) != OK:
		return false
	print("LISTENING")
	for i in 2:
		while not net.accept(i):
			if Time.get_ticks_msec() > deadline:
				return false
			OS.delay_msec(2)
		if net.peers[i].put_var({"slot": i}) != OK:
			return false
	var batches := [0, 1, 1, 180, 1, 1, 180] if restart else [0, 180, 1, 240]
	for phase in batches.size():
		var view := game.view()
		var digest := Owner._digest(view)
		for i in 2:
			if net.peers[i].put_var({"view": view, "digest": digest}) != OK:
				return false
		var direction := [0, 0]
		for i in 2:
			var input := _wait(net.peers[i])
			if input.get("ack") != digest or not Wire.apply_input(game, input, i, direction):
				return false
		if restart and phase in [4, 5] and not game.command("transfer", 0).success:
			return false
		for tick in batches[phase]:
			if not game.step(direction).success:
				return false
	var final := game.view()
	if not restart:
		var file := FileAccess.open(SAVE, FileAccess.WRITE)
		if not file:
			return false
		file.store_var(game.save())
		file.close()
	for i in 2:
		if net.peers[i].put_var({"final": final}) != OK:
			return false
	for i in 2:
		if _wait(net.peers[i]).get("ack") != Owner._digest(final):
			return false
	print("FINAL ", final.checksum, " revision=", final.revision, " epoch=", final.epoch)
	return true


func _client(port: int, role: int, restart: bool) -> bool:
	if net.connect_local(port) != OK:
		return false
	var peer: PacketPeerStream = net.connection
	if _wait(peer).get("slot") != role:
		return false
	print("JOINED ", role)
	var phase := 0
	while Time.get_ticks_msec() < deadline:
		var packet := _wait(peer)
		if packet.has("final"):
			var last: Dictionary = packet.final
			if restart:
				if not last.supported or last.revision != 3 or last.epoch != 3:
					return false
				if last.players[0].x < 16 or last.players[1].x > 0:
					return false
			elif last.supported or last.revision != 2 or last.players[0].y >= 0 or last.players[1].y >= 0:
				return false
			print("OBSERVED ", last.checksum, " revision=", last.revision, " epoch=", last.epoch)
			return peer.put_var({"ack": Owner._digest(last)}) == OK
		if not packet.has("view") or packet.digest != Owner._digest(packet.view):
			return false
		var state: Dictionary = packet.view
		var action := ""
		var direction := 0
		if restart:
			if phase == 0:
				if state.supported or state.revision != 2 or state.players[role].y >= 0:
					return false
				print("RESTORED ", state.checksum)
			if phase == 1:
				action = "bank"
			if phase == 2 and role == 1:
				action = "upgrade"
			if phase in [3, 6]:
				direction = 1 if role == 0 else -1
		else:
			if phase == 1 and role == 0:
				direction = 1
			if phase == 2 and role == 1:
				action = "cut"
			if phase == 3:
				if not state.supported or state.revision != 1:
					return false
				if role == 1:
					direction = -1
		if peer.put_var({"ack": packet.digest, "direction": direction, "command": action,
				"revision": state.revision, "epoch": state.epoch}) != OK:
			return false
		phase += 1
	return false
