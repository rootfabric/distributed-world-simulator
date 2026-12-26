extends Camera3D
## Compile visible GLES variants in the main viewport while loading. Only
## this temporary camera moves. The explorer and player heading stay intact.


func start(player: Camera3D, towers: Node3D) -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var panel := CanvasLayer.new()
	panel.layer = 110
	add_child(panel)
	var shade := ColorRect.new()
	shade.color = Color("0e1c23")
	panel.add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var label := Label.new()
	label.text = "Подготовка полигона…"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	shade.add_child(label)
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await RenderingServer.frame_post_draw
	if get_viewport().get_camera_3d() != player:
		queue_free()
		return
	fov = 95.0
	position = Vector3(10, 6, 35)
	rotation.x = -0.15
	make_current()
	# Compile the shadowed cone on actual terrain and building materials
	# behind the loading curtain, before the first interactive switch.
	var lamp := preload("res://scripts/characters/providers/hand_lamp.gd").new()
	lamp.position = Vector3(0, -0.25, -0.65)
	lamp.rotation.y = PI
	add_child(lamp)
	lamp.set_lit(true)
	await RenderingServer.frame_post_draw
	position = Vector3(5, 2, -25)
	rotation = Vector3(0, PI, 0)
	await RenderingServer.frame_post_draw
	if current and is_instance_valid(player):
		player.make_current()
		# Include the near terrain, hands and avatar in the shadow pass.
		lamp.reparent(player, false)
		lamp.rotation = Vector3(-0.7, PI, 0)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
	if is_instance_valid(lamp):
		lamp.queue_free()
	# First-person rebinding and staged tower meshes may still be pending.
	# Bound the wait even if construction continues while joining.
	for frame in 24:
		await RenderingServer.frame_post_draw
		if frame >= 1 and (not is_instance_valid(towers) or towers.pending_count() == 0):
			break
	var folder := OS.get_environment("DWS_PLAYTEST_DATA_ROOT")
	if not folder.is_empty():
		var ready := FileAccess.open(folder.path_join("range-ready"), FileAccess.WRITE)
		if ready != null:
			ready.close()
	queue_free()
